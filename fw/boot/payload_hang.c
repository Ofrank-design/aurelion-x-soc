/* Boot test payload that never feeds the watchdog: the watchdog armed by the boot ROM must reset the SoC and the ROM must start again. */
#include "aurelion.h"

void trap_handler(u32 c, u32 e) { (void)c; (void)e; MAILBOX = MB_FAIL(0xE0); for (;;) { } }

__attribute__((section(".text.entry"), noreturn)) void payload_main(void) {
    if (WDT_CTRL != 1u) test_fail(1);      /* armed by the ROM */
    uart_puts("HANG\n");
    for (;;) { }
}
