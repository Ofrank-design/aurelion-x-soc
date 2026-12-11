/* I6b: boot control registers. The counter only goes up, a refused write is a bus error (sticky SYSINFO flag, no trap) and changes
   nothing, LOCK is sticky and freezes every boot register, the cycle counter runs. Persistence across reset is tested by the
   rollback scenarios in tb/boot (the counter is not cleared by reset). */
#include "aurelion.h"

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }
static int refused(void) { u32 f = SYSINFO_STATUS; SYSINFO_STATUS = 1u; return (f & 1u) != 0; }

int main(void) {
    u32 c0, c1;
    UART_BAUDDIV = 16;
    CHECK(BOOTCTL_VERSION == 0xB0070001u, 1);
    CHECK(BOOTCTL_LOCK == 0 && BOOTCTL_ROLLBACK == 0, 2);
    SYSINFO_STATUS = 1u;
    BOOTCTL_ROLLBACK = 5u;                     CHECK(!refused() && BOOTCTL_ROLLBACK == 5u, 3);
    BOOTCTL_ROLLBACK = 3u;                     CHECK(refused() && BOOTCTL_ROLLBACK == 5u, 4);       /* lower: refused */
    BOOTCTL_ROLLBACK = 0u;                     CHECK(refused() && BOOTCTL_ROLLBACK == 5u, 5);
    BOOTCTL_ROLLBACK = 5u;                     CHECK(!refused() && BOOTCTL_ROLLBACK == 5u, 6);      /* equal: allowed */
    BOOTCTL_ROLLBACK = 0xFFFFFFFFu;            CHECK(!refused() && BOOTCTL_ROLLBACK == 0xFFFFFFFFu, 7);
    BOOTCTL_ROLLBACK = 0xFFFFFFFEu;            CHECK(refused() && BOOTCTL_ROLLBACK == 0xFFFFFFFFu, 8);
    BOOTCTL_REASON = 9u; BOOTCTL_STATE = 1u; BOOTCTL_IMG_VERSION = 7u; BOOTCTL_BOOT_CYCLES = 1234u;
    CHECK(!refused() && BOOTCTL_REASON == 9u && BOOTCTL_STATE == 1u && BOOTCTL_IMG_VERSION == 7u && BOOTCTL_BOOT_CYCLES == 1234u, 9);
    c0 = BOOTCTL_CYCLES; c1 = BOOTCTL_CYCLES;
    CHECK(c1 > c0, 10);
    BOOTCTL_CYCLES = 0;                        CHECK(refused(), 11);                                 /* read only */
    BOOTCTL_LOCK = 1u;                         CHECK(!refused() && BOOTCTL_LOCK == 1u, 12);
    BOOTCTL_LOCK = 0u;                         CHECK(BOOTCTL_LOCK == 1u, 13);                        /* sticky */
    BOOTCTL_REASON = 0u;                       CHECK(refused() && BOOTCTL_REASON == 9u, 14);
    BOOTCTL_STATE = 0u;                        CHECK(refused() && BOOTCTL_STATE == 1u, 15);
    BOOTCTL_IMG_VERSION = 0u;                  CHECK(refused() && BOOTCTL_IMG_VERSION == 7u, 16);
    BOOTCTL_BOOT_CYCLES = 0u;                  CHECK(refused() && BOOTCTL_BOOT_CYCLES == 1234u, 17);
    BOOTCTL_ROLLBACK = 0xFFFFFFFFu;            CHECK(refused() && BOOTCTL_ROLLBACK == 0xFFFFFFFFu, 18);
    uart_puts("BCTL PASS\n");
    test_pass();
}
