#!/usr/bin/env bash
# Boot ROM mutation check: every mutant must make at least one scenario (or the LMS KAT) fail. Sources are restored afterwards.
# usage: scripts/boot_mutation.sh   (needs `make boot-sim` built binaries and build/boot scenarios)
set -u
cd "$(dirname "$0")/.."
B=build/boot
run_scn() { local s=$1 v=0; [ "$(cut -d' ' -f1 $B/$s.meta)" = 9 ] && v=9; $B/vobj$v/tb_boot_v +HEX=$B/mut.hex +SCN=$B/$s 2>&1 | grep -q '^PASS'; }
mut() {   # name file pattern replacement scenarios...
    local name=$1 file=$2 pat=$3 rep=$4; shift 4
    if [ -n "${ONLY:-}" ] && ! [[ $name =~ $ONLY ]]; then return; fi
    cp "$file" /tmp/mut.bak
    python3 - "$file" "$pat" "$rep" <<'P' || { echo "PATTERN-MISS: $name"; cp /tmp/mut.bak "$file"; return; }
import sys; f,a,b=sys.argv[1:]; s=open(f).read()
if s.count(a)!=1: sys.exit(1)
open(f,'w').write(s.replace(a,b,1))
P
    ./scripts/build_fw.sh boot/bootrom $B/m >/dev/null 2>&1 && cp $B/m/bootrom.hex $B/mut.hex
    local caught=0
    for s in "$@"; do
        if [ "$s" = LMSKAT ]; then
            ./scripts/build_fw.sh i6b_lms $B/m >/dev/null 2>&1 && cp $B/m/i6b_lms.hex $B/mutk.hex
            $B/vobj0/tb_boot_v +HEX=$B/mutk.hex +SCN=$B/lms 2>&1 | grep -q '^PASS' || caught=1
        else run_scn $s || caught=1; fi
    done
    cp /tmp/mut.bak "$file"
    [ $caught = 1 ] && echo "caught:   $name" || echo "SURVIVED: $name"
}
mkdir -p $B/m
mut digest_check_removed   fw/boot/bootrom.c "if (bad) return R_DIGEST;" "" fail_auth1
mut signature_ignored      fw/boot/bootrom.c "if (r) return R_SIG;" "" fail_auth2
mut sig_format_ignored     fw/boot/bootrom.c "if (r == LMS_E_FORMAT) return R_SIGFMT;" "" fail_auth2
mut rollback_ignored       fw/boot/bootrom.c "if (ver < BOOTCTL_ROLLBACK) return R_ROLLBACK;" "" rollback_init rollback
mut load_range_unchecked   fw/boot/bootrom.c "load < WIN_BASE || load > WIN_END - len" "0" fail_hdr2 fail_hdr3
mut load_end_unchecked     fw/boot/bootrom.c "|| load > WIN_END - len" "" fail_hdr2
mut entry_unchecked        fw/boot/bootrom.c "if ((ent & 3u) || ent < load || ent - load >= len) return R_ENTRY;" "" fail_hdr3
mut size_unchecked         fw/boot/bootrom.c "if (len == 0u || len > WIN_END - WIN_BASE) return R_SIZE;" "" fail_hdr2
mut magic_unchecked        fw/boot/bootrom.c "if (le32(hdr) != IMG_MAGIC) return R_MAGIC;" "" fail_hdr1
mut lock_missing           fw/boot/bootrom.c "BOOTCTL_LOCK = 1u;" "" ok
mut counter_not_updated    fw/boot/bootrom.c "BOOTCTL_ROLLBACK = ver;" "" rollback
mut no_halt_after_tries    fw/boot/bootrom.c "if (++tries >= MAX_TRIES) {" "if (++tries >= 100u) {" halt
mut rx_errors_ignored      fw/boot/bootrom.c "if (st & 0x14u) { UART_STATUS = 0x14u; return R_RXERR; }" "" fail_rx
mut lms_final_compare      fw/include/boot_crypto.h "return diff ? LMS_E_BAD : LMS_OK;" "return LMS_OK;" fail_auth3
mut lms_checksum_wrong     fw/include/boot_crypto.h "sum <<= 4;" "sum <<= 3;" ok
mut lms_chain_off_by_one   fw/include/boot_crypto.h "for (u32 j = a; j < 15u; j++)" "for (u32 j = a; j < 14u; j++)" ok
mut lms_wrong_typecode     fw/include/boot_crypto.h "if (be32(pub) != 6u || be32(pub + 4) != 3u) return LMS_E_FORMAT;" "" LMSKAT
mut naive_overflow_check   fw/boot/bootrom.c "load > WIN_END - len" "load + len > WIN_END" fail_overflow
mut lms_q_range_kat        fw/include/boot_crypto.h "if (q >= (1u << LMS_H)) return LMS_E_FORMAT;" "" LMSKAT
mut lms_q_range            fw/include/boot_crypto.h "if (q >= (1u << LMS_H)) return LMS_E_FORMAT;" "" fail_auth2
mut wdt_not_armed          fw/boot/bootrom.c "    WDT_CTRL = 1u;" "" demo
mut wdt_timeout_too_short  fw/boot/bootrom.c "#define WDT_BOOT_LOAD  0x01000000u" "#define WDT_BOOT_LOAD  0x00010000u" ok
mut halt_not_fed           fw/boot/bootrom.c "for (;;) wdt_feed();" "for (;;) { }" halt_hold
./scripts/build_fw.sh boot/bootrom $B >/dev/null 2>&1
git diff --quiet -- fw/boot fw/include && echo "sources restored" || echo "WARNING: sources differ from HEAD (check git diff)"
