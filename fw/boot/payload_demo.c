/* The system demonstration (fw/tests/i7_demo.c) as a signed boot payload: same checks, started by the boot ROM after the image verified. */
#define DEMO_PAYLOAD 1
#define main demo_main
#include "i7_demo.c"
#undef main

__attribute__((section(".text.entry"), noreturn)) void payload_main(void) {
    demo_main();
    for (;;) { }
}
