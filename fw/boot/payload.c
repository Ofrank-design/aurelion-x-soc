/* Boot test payload. Linked at the start of the image window (0x10001800), started by the boot ROM only after the image verified.
   It proves it runs, then tries to change the boot record and the anti-rollback counter after LOCK: both must be refused. */
#include "aurelion.h"

void trap_handler(u32 c, u32 e) { (void)c; (void)e; MAILBOX = MB_FAIL(0xE0); for (;;) { } }

__attribute__((section(".text.entry"), noreturn)) void payload_main(void) {
    u32 roll = BOOTCTL_ROLLBACK, reason = BOOTCTL_REASON;
    uart_puts("PAYLOAD\n");
    if (!BOOTCTL_LOCK) test_fail(1);
    if (BOOTCTL_STATE != 1u) test_fail(2);
    BOOTCTL_ROLLBACK = roll + 100u;        /* must be refused: boot lock */
    BOOTCTL_REASON = 0x77u;                /* must be refused */
    BOOTCTL_ROLLBACK = 0u;
    if (BOOTCTL_ROLLBACK != roll || BOOTCTL_REASON != reason) test_fail(3);
    uart_puts("LOCKED\n");
    test_pass();
}
