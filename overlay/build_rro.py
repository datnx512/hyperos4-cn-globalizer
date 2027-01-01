#!/usr/bin/env python3
"""
Build and v2-sign HyperOSContextualSearchOverlay.apk (pure AOSP RRO).

Zero proprietary assets, zero Java/OpenSSL/apksigner dependencies:
  - Compiles overlay/res + overlay/AndroidManifest.xml using aapt2
  - Repacks ZIP with 4-byte aligned uncompressed resources.arsc
  - Signs with APK Signature Scheme v2 (RSA-2048 + SHA-256, 0x0103) using Python stdlib

Usage:
  python3 overlay/build_rro.py <output_apk_path>
"""

import glob
import hashlib
import os
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OVERLAY_DIR = os.path.dirname(os.path.abspath(__file__))


def _sdk_roots():
    roots = []
    for env in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = os.environ.get(env)
        if val and val not in roots:
            roots.append(val)
    if "/usr/local/lib/android/sdk" not in roots:
        roots.append("/usr/local/lib/android/sdk")
    return roots


def find_aapt2() -> str:
    found = shutil.which("aapt2")
    if found:
        return found
    for sdk in _sdk_roots():
        cands = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "aapt2")), reverse=True)
        for c in cands:
            if os.access(c, os.X_OK):
                return c
    raise RuntimeError("aapt2 not found in PATH or Android SDK build-tools")


def find_framework_jar() -> str:
    for sdk in _sdk_roots():
        cands = sorted(glob.glob(os.path.join(sdk, "platforms", "android-*", "android.jar")), reverse=True)
        for c in cands:
            if os.path.isfile(c):
                return c
    if os.path.isfile("/system/framework/framework-res.apk"):
        return "/system/framework/framework-res.apk"
    raise RuntimeError("Neither android.jar nor /system/framework/framework-res.apk found")


# ==============================================================================
# Minimal Pure-Python ASN.1 DER + RSA-2048 + X.509 v3 + APK Signature Scheme v2
# ==============================================================================
def der_len(n: int) -> bytes:
    if n < 0x80:
        return bytes([n])
    b = n.to_bytes((n.bit_length() + 7) // 8, "big")
    return bytes([0x80 | len(b)]) + b


def der_tlv(tag: int, body: bytes) -> bytes:
    return bytes([tag]) + der_len(len(body)) + body


def der_int(v: int) -> bytes:
    if v == 0:
        return der_tlv(0x02, b"\x00")
    b = v.to_bytes((v.bit_length() + 7) // 8, "big")
    if b[0] & 0x80:
        b = b"\x00" + b
    return der_tlv(0x02, b)


def der_oid(nums) -> bytes:
    out = bytearray([40 * nums[0] + nums[1]])
    for n in nums[2:]:
        if n == 0:
            out.append(0)
        else:
            chunks = []
            while n:
                chunks.append(n & 0x7F)
                n >>= 7
            chunks.reverse()
            for i, c in enumerate(chunks):
                out.append(c | (0x80 if i < len(chunks) - 1 else 0))
    return der_tlv(0x06, bytes(out))


def der_seq(*items: bytes) -> bytes:
    return der_tlv(0x30, b"".join(items))


def der_set(*items: bytes) -> bytes:
    return der_tlv(0x31, b"".join(items))


def der_bit_string(data: bytes) -> bytes:
    return der_tlv(0x03, b"\x00" + data)


def der_utf8(s: str) -> bytes:
    return der_tlv(0x0C, s.encode("utf-8"))


def der_utctime(s: str) -> bytes:
    return der_tlv(0x17, s.encode("ascii"))


def is_probable_prime(n: int, rng: random.Random, rounds: int = 24) -> bool:
    if n < 2:
        return False
    small_primes = (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67, 71, 73, 79, 83, 89, 97)
    for p in small_primes:
        if n == p:
            return True
        if n % p == 0:
            return False
    d = n - 1
    r = 0
    while (d & 1) == 0:
        d >>= 1
        r += 1
    for _ in range(rounds):
        a = rng.randrange(2, n - 1)
        x = pow(a, d, n)
        if x == 1 or x == n - 1:
            continue
        for _ in range(r - 1):
            x = pow(x, 2, n)
            if x == n - 1:
                break
        else:
            return False
    return True


def gen_prime(bits: int, rng: random.Random) -> int:
    while True:
        cand = rng.getrandbits(bits) | (1 << (bits - 1)) | (1 << (bits - 2)) | 1
        if is_probable_prime(cand, rng):
            return cand


def generate_deterministic_rsa2048():
    """Generate a deterministic RSA-2048 keypair for reproducible RRO builds."""
    seed = hashlib.sha256(b"hyperos4-cn-globalizer-contextualsearch-rro-v1").digest()
    rng = random.Random(int.from_bytes(seed, "big"))
    e = 65537
    while True:
        p = gen_prime(1024, rng)
        q = gen_prime(1024, rng)
        if p == q:
            continue
        phi = (p - 1) * (q - 1)
        try:
            d = pow(e, -1, phi)
        except ValueError:
            continue
        n = p * q
        if n.bit_length() == 2048:
            return n, e, d


def rsa_pkcs1_v15_sha256_sign(msg: bytes, n: int, d: int) -> bytes:
    digest = hashlib.sha256(msg).digest()
    # DigestInfo ::= SEQUENCE { AlgorithmIdentifier(sha256), OCTET STRING digest }
    digest_info = bytes.fromhex("3031300d060960864801650304020105000420") + digest
    k = (n.bit_length() + 7) // 8
    ps_len = k - len(digest_info) - 3
    em = b"\x00\x01" + (b"\xff" * ps_len) + b"\x00" + digest_info
    sig_int = pow(int.from_bytes(em, "big"), d, n)
    return sig_int.to_bytes(k, "big")


def build_spki_and_x509(n: int, e: int, d: int):
    # SubjectPublicKeyInfo
    rsa_pub_seq = der_seq(der_int(n), der_int(e))
    rsa_alg_id = der_seq(der_oid([1, 2, 840, 113549, 1, 1, 1]), der_tlv(0x05, b""))
    spki = der_seq(rsa_alg_id, der_bit_string(rsa_pub_seq))

    # sha256WithRSAEncryption
    sig_alg_id = der_seq(der_oid([1, 2, 840, 113549, 1, 1, 11]), der_tlv(0x05, b""))

    # CN=HyperOS4CNGlobalizer
    cn_attr = der_seq(der_oid([2, 5, 4, 3]), der_utf8("HyperOS4CNGlobalizer"))
    name = der_seq(der_set(cn_attr))

    validity = der_seq(der_utctime("250101000000Z"), der_utctime("500101000000Z"))
    version = der_tlv(0xA0, der_int(2))  # v3
    serial = der_int(0x48595045524F5334)

    tbs_cert = der_seq(version, serial, sig_alg_id, name, validity, name, spki)
    cert_sig = rsa_pkcs1_v15_sha256_sign(tbs_cert, n, d)
    cert_der = der_seq(tbs_cert, sig_alg_id, der_bit_string(cert_sig))
    return spki, cert_der


def align_and_repack_apk(src_apk: str, dst_apk: str):
    """Repack APK with deterministic timestamps and 4-byte aligned uncompressed resources.arsc."""
    with zipfile.ZipFile(src_apk, "r") as zin:
        infos = sorted(zin.infolist(), key=lambda x: x.filename)
        items = [(info.filename, zin.read(info.filename), info.compress_type) for info in infos]

    with open(dst_apk, "wb") as out:
        central_dir = bytearray()
        for fname, data, comp_type in items:
            # resources.arsc and *.dex MUST be stored uncompressed and 4-byte aligned on Android 11+
            if fname == "resources.arsc" or fname.endswith(".dex"):
                comp_type = zipfile.ZIP_STORED
            if comp_type == zipfile.ZIP_STORED:
                comp_data = data
            else:
                import zlib
                c = zlib.compressobj(9, zlib.DEFLATED, -zlib.MAX_WBITS)
                comp_data = c.compress(data) + c.flush()

            crc = zipfile.crc32(data) & 0xFFFFFFFF
            fname_bytes = fname.encode("utf-8")

            # Compute 4-byte alignment padding via extra field for stored entries
            local_hdr_offset = out.tell()
            extra = b""
            if comp_type == zipfile.ZIP_STORED:
                data_start = local_hdr_offset + 30 + len(fname_bytes)
                pad = (4 - (data_start % 4)) % 4
                extra = b"\x00" * pad

            # Local file header
            lh = struct.pack(
                "<IHHHHHIIIHH",
                0x04034B50,
                20,  # version needed
                0,   # flags
                comp_type,
                0,   # mod time
                0x5A21,  # mod date (2025-01-01)
                crc,
                len(comp_data),
                len(data),
                len(fname_bytes),
                len(extra),
            )
            out.write(lh)
            out.write(fname_bytes)
            out.write(extra)
            out.write(comp_data)

            # Central directory record
            cd = struct.pack(
                "<IHHHHHHIIIHHHHHII",
                0x02014B50,
                20,  # version made by
                20,  # version needed
                0,   # flags
                comp_type,
                0,
                0x5A21,
                crc,
                len(comp_data),
                len(data),
                len(fname_bytes),
                0,   # extra len in CD
                0,   # comment len
                0,   # disk start
                0,   # internal attrs
                0,   # external attrs
                local_hdr_offset,
            )
            central_dir += cd + fname_bytes

        cd_offset = out.tell()
        out.write(central_dir)
        cd_size = len(central_dir)
        eocd = struct.pack(
            "<IHHHHIIH",
            0x06054B50,
            0,
            0,
            len(items),
            len(items),
            cd_size,
            cd_offset,
            0,
        )
        out.write(eocd)


def len_prefixed(data: bytes) -> bytes:
    return struct.pack("<I", len(data)) + data


def compute_v2_chunk_digests(section: bytes):
    chunk_size = 1024 * 1024
    digests = []
    pos = 0
    total = len(section)
    if total == 0:
        digests.append(hashlib.sha256(b"\xa5" + struct.pack("<I", 0)).digest())
        return digests
    while pos < total:
        chunk = section[pos:pos + chunk_size]
        digests.append(hashlib.sha256(b"\xa5" + struct.pack("<I", len(chunk)) + chunk).digest())
        pos += len(chunk)
    return digests


def sign_apk_v2(apk_path: str):
    """Insert an APK Signature Scheme v2 Signing Block into an aligned APK."""
    raw = open(apk_path, "rb").read()
    eocd_off = raw.rfind(b"\x50\x4b\x05\x06")
    if eocd_off < 0:
        raise RuntimeError("EOCD not found in APK")
    cd_size, cd_off = struct.unpack_from("<II", raw, eocd_off + 12)

    section1 = raw[:cd_off]
    section3 = raw[cd_off:eocd_off]
    eocd = bytearray(raw[eocd_off:])

    # Per APK Sig v2 spec: section 4 is EOCD with CD offset field set to section 1 end (cd_off)
    # Wait: the verifier computes digest over EOCD with its CD offset patched to signing-block start
    # (which equals original cd_off!). So eocd ALREADY has cd_off in bytes 16..20!
    chunk_digests = (
        compute_v2_chunk_digests(section1)
        + compute_v2_chunk_digests(section3)
        + compute_v2_chunk_digests(bytes(eocd))
    )
    top_input = b"\x5a" + struct.pack("<I", len(chunk_digests)) + b"".join(chunk_digests)
    content_digest = hashlib.sha256(top_input).digest()

    n, e, d = generate_deterministic_rsa2048()
    spki, cert_der = build_spki_and_x509(n, e, d)

    ALG_RSA_PKCS1_V15_SHA256 = 0x0103
    digest_entry = len_prefixed(struct.pack("<I", ALG_RSA_PKCS1_V15_SHA256) + len_prefixed(content_digest))
    digests_seq = len_prefixed(digest_entry)
    certs_seq = len_prefixed(len_prefixed(cert_der))
    additional_attrs = len_prefixed(b"")

    signed_data = digests_seq + certs_seq + additional_attrs
    signature = rsa_pkcs1_v15_sha256_sign(signed_data, n, d)
    sig_entry = len_prefixed(struct.pack("<I", ALG_RSA_PKCS1_V15_SHA256) + len_prefixed(signature))
    sigs_seq = len_prefixed(sig_entry)

    signer = len_prefixed(signed_data) + sigs_seq + len_prefixed(spki)
    signers = len_prefixed(len_prefixed(signer))

    # APK Signing Block ID-value pair for v2 (0x7109871a)
    v2_pair = struct.pack("<QI", 4 + len(signers), 0x7109871A) + signers

    # Pad to 4096-byte alignment with verity padding pair (0x42726577) if helpful, or keep minimal valid block
    # Block layout: [uint64 size_of_block] [pairs...] [uint64 size_of_block] [16-byte magic "APK Sig Block 42"]
    size_of_block = len(v2_pair) + 8 + 16
    signing_block = (
        struct.pack("<Q", size_of_block)
        + v2_pair
        + struct.pack("<Q", size_of_block)
        + b"APK Sig Block 42"
    )

    new_cd_off = cd_off + len(signing_block)
    struct.pack_into("<I", eocd, 16, new_cd_off)

    with open(apk_path, "wb") as out:
        out.write(section1)
        out.write(signing_block)
        out.write(section3)
        out.write(eocd)


def build_rro(src_dir: str, out_apk: str):
    src_dir = os.path.abspath(src_dir)
    out_apk = os.path.abspath(out_apk)
    os.makedirs(os.path.dirname(out_apk), exist_ok=True)

    manifest = os.path.join(src_dir, "AndroidManifest.xml")
    res_dir = os.path.join(src_dir, "res")
    if not os.path.isfile(manifest) or not os.path.isdir(res_dir):
        raise RuntimeError(f"Invalid RRO source directory: {src_dir}")

    aapt2 = find_aapt2()
    framework_jar = find_framework_jar()

    with tempfile.TemporaryDirectory(prefix="hyperos_rro_") as tmp:
        res_zip = os.path.join(tmp, "res.zip")
        unaligned = os.path.join(tmp, "unaligned.apk")

        subprocess.run(
            [aapt2, "compile", "--dir", res_dir, "-o", res_zip],
            check=True,
        )
        subprocess.run(
            [
                aapt2,
                "link",
                "-o",
                unaligned,
                "-I",
                framework_jar,
                "--manifest",
                manifest,
                "--min-sdk-version",
                "34",
                "--target-sdk-version",
                "37",
                "-R",
                res_zip,
                "--auto-add-overlay",
            ],
            check=True,
        )

        align_and_repack_apk(unaligned, out_apk)
        sign_apk_v2(out_apk)

    print(f"Built & v2-signed RRO APK -> {out_apk} ({os.path.getsize(out_apk)} bytes)")


def main():
    args = sys.argv[1:]
    src_dir = OVERLAY_DIR
    if len(args) == 3 and args[0] == "--src-dir":
        src_dir = args[1]
        out_apk = args[2]
    elif len(args) == 1:
        out_apk = args[0]
    else:
        print(f"Usage: {sys.argv[0]} [--src-dir <dir>] <output_apk_path>", file=sys.stderr)
        sys.exit(1)

    build_rro(src_dir, out_apk)


if __name__ == "__main__":
    main()
