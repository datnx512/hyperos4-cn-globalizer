#!/system/bin/sh
# ==============================================================================
# Pure-BusyBox ELF64 ARM64 Dynamic Patcher for libhyper_os_system_public.so
# Locates MiuiOsBuild_is_global_build & MiuiOsBuild_is_international_build
# via ELF64 .dynsym/.dynstr + PT_LOAD vaddr-to-offset mapping and patches them
# with ARM64 PAC/BTI-safe "return 1" stubs.
#
# Usage:
#   sh patch_hyperos_lib.sh <input_so> <output_so> [--inject-needed <libname>]
# Exit codes:
#   0 = patched successfully
#   1 = input missing / not a valid AArch64 ELF64 / symbols not found
# ==============================================================================

SRC="$1"
OUT="$2"
INJECT_LIB=""
if [ "$3" = "--inject-needed" ] && [ -n "$4" ]; then
  INJECT_LIB="$4"
fi

if [ -z "$SRC" ] || [ -z "$OUT" ] || [ ! -f "$SRC" ]; then
  echo "[patcher] ERROR: Input library not found: $SRC" >&2
  exit 1
fi

# Pick BusyBox (KernelSU ships full BusyBox with od/awk/dd/printf)
BB=""
for cand in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox; do
  if [ -x "$cand" ]; then
    BB="$cand"
    break
  fi
done

run_cmd() {
  cmd="$1"
  shift
  if [ -n "$BB" ]; then
    "$BB" "$cmd" "$@"
  else
    "$cmd" "$@"
  fi
}

# Read byte range [offset, offset+count) as space-separated unsigned decimals
read_bytes() {
  _off="$1"
  _cnt="$2"
  run_cmd dd if="$SRC" bs=1 skip="$_off" count="$_cnt" 2>/dev/null | run_cmd od -An -tu1 -v
}

# 1. Parse ELF64 Header (64 bytes)
EHDR_INFO=$(read_bytes 0 64 | run_cmd awk '
{
  for (i = 1; i <= NF; i++) b[n++] = $i + 0
}
function u16(o) { return b[o] + b[o+1]*256 }
function u32(o) { return b[o] + b[o+1]*256 + b[o+2]*65536 + b[o+3]*16777216 }
function u64(o) { return u32(o) + u32(o+4)*4294967296 }
END {
  if (n < 64) { print "ERR short_ehdr"; exit }
  if (b[0] != 127 || b[1] != 69 || b[2] != 76 || b[3] != 70) { print "ERR not_elf"; exit }
  if (b[4] != 2 || b[5] != 1) { print "ERR not_elf64_le"; exit }
  e_machine = u16(18)
  if (e_machine != 183) { print "ERR not_aarch64_" e_machine; exit }
  printf "OK %.0f %.0f %.0f %.0f %.0f %.0f\n", u64(32), u16(54), u16(56), u64(40), u16(58), u16(60)
}')

case "$EHDR_INFO" in
  OK\ *) ;;
  *)
    echo "[patcher] ERROR: Invalid ELF64 AArch64 header ($EHDR_INFO)" >&2
    exit 1
    ;;
esac

set -- $EHDR_INFO
E_PHOFF="$2"
E_PHENTSIZE="$3"
E_PHNUM="$4"
E_SHOFF="$5"
E_SHENTSIZE="$6"
E_SHNUM="$7"

if [ "$E_SHNUM" -eq 0 ] || [ "$E_SHOFF" -eq 0 ]; then
  echo "[patcher] ERROR: Missing ELF section headers" >&2
  exit 1
fi

# 2. Parse Section Headers to locate SHT_DYNSYM (type 11), its linked .dynstr, and SHT_DYNAMIC (type 6)
SH_TOTAL=$((E_SHNUM * E_SHENTSIZE))
SH_INFO=$(read_bytes "$E_SHOFF" "$SH_TOTAL" | run_cmd awk -v es="$E_SHENTSIZE" -v num="$E_SHNUM" '
{
  for (i = 1; i <= NF; i++) b[n++] = $i + 0
}
function u32(o) { return b[o] + b[o+1]*256 + b[o+2]*65536 + b[o+3]*16777216 }
function u64(o) { return u32(o) + u32(o+4)*4294967296 }
END {
  dynsym_idx = -1
  dyn_off = 0
  dyn_size = 0
  for (s = 0; s < num; s++) {
    base = s * es
    stype = u32(base + 4)
    if (stype == 11 && dynsym_idx < 0) {
      dynsym_idx = s
    } else if (stype == 6 && dyn_size == 0) {
      dyn_off  = u64(base + 24)
      dyn_size = u64(base + 32)
    }
  }
  if (dynsym_idx < 0) { print "ERR no_dynsym"; exit }
  db = dynsym_idx * es
  dynsym_off  = u64(db + 24)
  dynsym_size = u64(db + 32)
  dynsym_link = u32(db + 40)
  dynsym_es   = u64(db + 56)
  if (dynsym_es == 0) dynsym_es = 24
  if (dynsym_link >= num) { print "ERR bad_sh_link"; exit }
  sb = dynsym_link * es
  dynstr_off  = u64(sb + 24)
  dynstr_size = u64(sb + 32)
  printf "OK %.0f %.0f %.0f %.0f %.0f %.0f %.0f\n", dynsym_off, dynsym_size, dynsym_es, dynstr_off, dynstr_size, dyn_off, dyn_size
}')

case "$SH_INFO" in
  OK\ *) ;;
  *)
    echo "[patcher] ERROR: Failed to locate .dynsym/.dynstr ($SH_INFO)" >&2
    exit 1
    ;;
esac

set -- $SH_INFO
DYNSYM_OFF="$2"
DYNSYM_SIZE="$3"
DYNSYM_ES="$4"
DYNSTR_OFF="$5"
DYNSTR_SIZE="$6"
DYNAMIC_OFF="$7"
DYNAMIC_SIZE="$8"

# 3. Parse Program Headers to collect PT_LOAD segments (vaddr -> file offset)
PH_TOTAL=$((E_PHNUM * E_PHENTSIZE))
PT_LOADS=$(read_bytes "$E_PHOFF" "$PH_TOTAL" | run_cmd awk -v es="$E_PHENTSIZE" -v num="$E_PHNUM" '
{
  for (i = 1; i <= NF; i++) b[n++] = $i + 0
}
function u32(o) { return b[o] + b[o+1]*256 + b[o+2]*65536 + b[o+3]*16777216 }
function u64(o) { return u32(o) + u32(o+4)*4294967296 }
END {
  out = ""
  for (p = 0; p < num; p++) {
    base = p * es
    if (u32(base) == 1) {
      p_off    = u64(base + 8)
      p_vaddr  = u64(base + 16)
      p_filesz = u64(base + 32)
      out = out sprintf("%.0f:%.0f:%.0f,", p_vaddr, p_filesz, p_off)
    }
  }
  print out
}')

# 4. Scan .dynstr for exact NUL-terminated target symbol string offsets
STR_OFFS=$(read_bytes "$DYNSTR_OFF" "$DYNSTR_SIZE" | run_cmd awk '
BEGIN {
  for (i = 32; i < 127; i++) chr[i] = sprintf("%c", i)
  target["MiuiOsBuild_is_global_build"] = 1
  target["MiuiOsBuild_is_international_build"] = 1
  pos = 0
  cur = ""
  start = 0
}
{
  for (i = 1; i <= NF; i++) {
    v = $i + 0
    if (v == 0) {
      if (cur in target) {
        found[cur] = start
      }
      cur = ""
      start = pos + 1
    } else if (v >= 32 && v < 127) {
      cur = cur chr[v]
    } else {
      cur = cur "?"
    }
    pos++
  }
}
END {
  for (sym in found) {
    printf "%s %.0f\n", sym, found[sym]
  }
}')

if [ -z "$STR_OFFS" ]; then
  echo "[patcher] ERROR: Target MiuiOsBuild symbols not found in .dynstr" >&2
  exit 1
fi

# Convert "sym off" lines into comma-separated "off:sym" map for awk
SYM_MAP=$(printf '%s\n' "$STR_OFFS" | run_cmd awk '{ printf "%.0f:%s,", $2, $1 }')

# 5. Scan .dynsym for matching defined STT_FUNC entries and resolve file offsets
TARGETS=$(read_bytes "$DYNSYM_OFF" "$DYNSYM_SIZE" | run_cmd awk -v es="$DYNSYM_ES" -v symmap="$SYM_MAP" -v loads="$PT_LOADS" '
BEGIN {
  ns = split(symmap, sarr, ",")
  for (i = 1; i <= ns; i++) {
    if (sarr[i] == "") continue
    split(sarr[i], kv, ":")
    want[kv[1] + 0] = kv[2]
  }
  nl = split(loads, larr, ",")
  lcnt = 0
  for (i = 1; i <= nl; i++) {
    if (larr[i] == "") continue
    split(larr[i], lv, ":")
    lcnt++
    lv_vaddr[lcnt]  = lv[1] + 0
    lv_filesz[lcnt] = lv[2] + 0
    lv_off[lcnt]    = lv[3] + 0
  }
}
{
  for (i = 1; i <= NF; i++) b[n++] = $i + 0
}
function u16(o) { return b[o] + b[o+1]*256 }
function u32(o) { return b[o] + b[o+1]*256 + b[o+2]*65536 + b[o+3]*16777216 }
function u64(o) { return u32(o) + u32(o+4)*4294967296 }
function vaddr_to_off(va,   j) {
  for (j = 1; j <= lcnt; j++) {
    if (va >= lv_vaddr[j] && va < lv_vaddr[j] + lv_filesz[j]) {
      return va - lv_vaddr[j] + lv_off[j]
    }
  }
  return -1
}
END {
  count = int(n / es)
  for (i = 0; i < count; i++) {
    base = i * es
    st_name = u32(base)
    if (!(st_name in want)) continue
    st_info  = b[base + 4]
    st_shndx = u16(base + 6)
    st_value = u64(base + 8)
    st_size  = u64(base + 16)
    sym_type = st_info % 16
    if (st_shndx == 0 || sym_type != 2 || st_value == 0) continue
    foff = vaddr_to_off(st_value)
    if (foff >= 0) {
      printf "%s %.0f %.0f\n", want[st_name], foff, st_size
    }
  }
}')

if [ -z "$TARGETS" ]; then
  echo "[patcher] ERROR: Failed to resolve symbol file offsets in .dynsym" >&2
  exit 1
fi

# 6. Copy original binary to destination and patch each resolved symbol
run_cmd cp -f "$SRC" "$OUT" || exit 1
PATCHED=0

# Parse resolved targets line by line
OLD_IFS="$IFS"
IFS='
'
for line in $TARGETS; do
  IFS="$OLD_IFS"
  set -- $line
  SYM_NAME="$1"
  FILE_OFF="$2"
  SYM_SIZE="$3"

  if [ -z "$FILE_OFF" ] || [ -z "$SYM_SIZE" ] || [ "$SYM_SIZE" -lt 8 ]; then
    echo "[patcher] WARN: Skipping $SYM_NAME (invalid size: $SYM_SIZE)" >&2
    continue
  fi

  # Inspect first 4 bytes to preserve ARM64 PAC (paciasp) or BTI (bti c) safety
  PROLOGUE=$(run_cmd dd if="$OUT" bs=1 skip="$FILE_OFF" count=4 2>/dev/null | run_cmd od -An -tx1 -v | run_cmd tr -d ' \n\r\t')

  if [ "$PROLOGUE" = "3f2303d5" ] && [ "$SYM_SIZE" -ge 24 ]; then
    # paciasp; mov w0, #1; autiasp; ret; nop; nop (24 bytes)
    PATCH_ESC='\x3f\x23\x03\xd5\x20\x00\x80\x52\xbf\x23\x03\xd5\xc0\x03\x5f\xd6\x1f\x20\x03\xd5\x1f\x20\x03\xd5'
    PATCH_MODE="PAC-24B"
  elif [ "$PROLOGUE" = "3f2303d5" ] && [ "$SYM_SIZE" -ge 16 ]; then
    # paciasp; mov w0, #1; autiasp; ret (16 bytes)
    PATCH_ESC='\x3f\x23\x03\xd5\x20\x00\x80\x52\xbf\x23\x03\xd5\xc0\x03\x5f\xd6'
    PATCH_MODE="PAC-16B"
  elif [ "$PROLOGUE" = "5f2403d5" ] && [ "$SYM_SIZE" -ge 12 ]; then
    # bti c; mov w0, #1; ret (12 bytes)
    PATCH_ESC='\x5f\x24\x03\xd5\x20\x00\x80\x52\xc0\x03\x5f\xd6'
    PATCH_MODE="BTI-12B"
  else
    # mov w0, #1; ret (8 bytes)
    PATCH_ESC='\x20\x00\x80\x52\xc0\x03\x5f\xd6'
    PATCH_MODE="ARM64-8B"
  fi

  run_cmd printf "$PATCH_ESC" | run_cmd dd of="$OUT" bs=1 seek="$FILE_OFF" conv=notrunc 2>/dev/null || {
    echo "[patcher] ERROR: dd write failed for $SYM_NAME at offset $FILE_OFF" >&2
    exit 1
  }

  echo "[patcher] Patched $SYM_NAME @ offset=$FILE_OFF (size=${SYM_SIZE}B, mode=$PATCH_MODE)"
  PATCHED=$((PATCHED + 1))
done
IFS="$OLD_IFS"

if [ "$PATCHED" -lt 2 ]; then
  echo "[patcher] ERROR: Expected 2 patched symbols, got $PATCHED" >&2
  rm -f "$OUT"
  exit 1
fi

# 7. [OPTIONAL] Convert DT_SONAME -> DT_NEEDED to auto-load companion hook library
if [ -n "$INJECT_LIB" ]; then
  if [ "$DYNAMIC_OFF" -eq 0 ] || [ "$DYNAMIC_SIZE" -eq 0 ]; then
    echo "[patcher] ERROR: Missing SHT_DYNAMIC for --inject-needed" >&2
    rm -f "$OUT"
    exit 1
  fi

  SONAME_INFO=$(read_bytes "$DYNAMIC_OFF" "$DYNAMIC_SIZE" | run_cmd awk -v doff="$DYNAMIC_OFF" '
  {
    for (i = 1; i <= NF; i++) b[n++] = $i + 0
  }
  function u32(o) { return b[o] + b[o+1]*256 + b[o+2]*65536 + b[o+3]*16777216 }
  function u64(o) { return u32(o) + u32(o+4)*4294967296 }
  END {
    cnt = int(n / 16)
    for (i = 0; i < cnt; i++) {
      base = i * 16
      tag = u64(base)
      val = u64(base + 8)
      if (tag == 14) {
        printf "OK %.0f %.0f\n", doff + base, val
        exit
      }
    }
    print "ERR no_soname"
  }')

  case "$SONAME_INFO" in
    OK\ *) ;;
    *)
      echo "[patcher] ERROR: DT_SONAME not found in .dynamic ($SONAME_INFO)" >&2
      rm -f "$OUT"
      exit 1
      ;;
  esac

  set -- $SONAME_INFO
  SONAME_DYN_OFF="$2"
  SONAME_STR_IDX="$3"
  SONAME_FILE_OFF=$((DYNSTR_OFF + SONAME_STR_IDX))

  # Measure existing SONAME string length in .dynstr (up to NUL)
  ORIG_LEN=$(read_bytes "$SONAME_FILE_OFF" 128 | run_cmd awk '
  {
    for (i = 1; i <= NF; i++) {
      if (($i + 0) == 0) {
        print len
        exit
      }
      len++
    }
  }
  END { print len + 0 }' | run_cmd head -n 1)

  NEW_LEN=$(printf '%s' "$INJECT_LIB" | run_cmd wc -c | run_cmd tr -d ' \n\r\t')
  if [ "$NEW_LEN" -gt "$ORIG_LEN" ] || [ "$ORIG_LEN" -eq 0 ]; then
    echo "[patcher] ERROR: Inject lib name '$INJECT_LIB' (${NEW_LEN}B) exceeds DT_SONAME slot (${ORIG_LEN}B)" >&2
    rm -f "$OUT"
    exit 1
  fi

  # Rewrite DT_SONAME (14) -> DT_NEEDED (1) in .dynamic (8-byte little-endian)
  run_cmd printf '\x01\x00\x00\x00\x00\x00\x00\x00' | run_cmd dd of="$OUT" bs=1 seek="$SONAME_DYN_OFF" conv=notrunc 2>/dev/null || {
    echo "[patcher] ERROR: Failed writing DT_NEEDED tag at $SONAME_DYN_OFF" >&2
    rm -f "$OUT"
    exit 1
  }

  # Write new library name + zero-pad remaining bytes of old SONAME slot
  PAD_COUNT=$((ORIG_LEN - NEW_LEN + 1))
  {
    run_cmd printf '%s' "$INJECT_LIB"
    run_cmd dd if=/dev/zero bs=1 count="$PAD_COUNT" 2>/dev/null
  } | run_cmd dd of="$OUT" bs=1 seek="$SONAME_FILE_OFF" conv=notrunc 2>/dev/null || {
    echo "[patcher] ERROR: Failed writing DT_NEEDED name at $SONAME_FILE_OFF" >&2
    rm -f "$OUT"
    exit 1
  }

  echo "[patcher] Injected DT_NEEDED=$INJECT_LIB @ dyn=$SONAME_DYN_OFF str=$SONAME_FILE_OFF (slot=${ORIG_LEN}B)"
fi

chmod 0644 "$OUT"
echo "[patcher] SUCCESS: Dynamically patched $PATCHED symbols -> $OUT"
exit 0
