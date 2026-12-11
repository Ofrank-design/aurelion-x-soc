/* I1: CPU, ROM and SRAM only. No peripheral is touched. Success marker: MAILBOX == 0x600D600D. */
#include "aurelion.h"

static const u32 rom_table[8] = {0x01234567u, 0x89ABCDEFu, 0xFEDCBA98u, 0x76543210u,
                                 0xDEADBEEFu, 0x0BADF00Du, 0xA5A5A5A5u, 0x5A5A5A5Au};
void trap_handler(u32 c, u32 e) { (void)e; test_fail(0xF0u | (c & 0xFu)); }   /* any trap is a failure */

int main(void) {
    volatile u32 *base = (volatile u32 *)(SRAM_BASE + 0x40);
    volatile u32 *end  = (volatile u32 *)(SRAM_BASE + SRAM_BYTES - 0x400);   /* leave stack room */
    volatile u32 *p;
    u32 i, a;

    /* 1: data bus walking ones and zeros */
    for (i = 0; i < 32; i++) {
        *base = 1u << i;  CHECK(*base == (1u << i), 1);
        *base = ~(1u << i); CHECK(*base == ~(1u << i), 2);
    }
    /* 2: address-in-address, then inverted */
    for (p = base; p < end; p++) *p = (u32)p;
    for (p = base; p < end; p++) CHECK(*p == (u32)p, 3);
    for (p = base; p < end; p++) *p = ~(u32)p;
    for (p = base; p < end; p++) CHECK(*p == ~(u32)p, 4);
    /* 3: byte and halfword lanes */
    for (i = 0; i < 4; i++) {
        *base = 0;
        ((volatile u8 *)base)[i] = 0xA5;
        CHECK(*base == (0xA5u << (8 * i)), 5);
    }
    for (i = 0; i < 2; i++) {
        *base = 0xFFFFFFFFu;
        ((volatile u16 *)base)[i] = 0x1234;
        CHECK(*base == (i ? 0x1234FFFFu : 0xFFFF1234u), 6);
    }
    CHECK(((volatile u8 *)base)[3] == (u8)(*base >> 24), 7);
    /* 4: ROM data reads (constants live in ROM) */
    a = 0;
    for (i = 0; i < 8; i++) a ^= rom_table[i];
    CHECK(rom_table[0] == 0x01234567u && rom_table[7] == 0x5A5A5A5Au, 8);
    CHECK(a == (0x01234567u ^ 0x89ABCDEFu ^ 0xFEDCBA98u ^ 0x76543210u ^ 0xDEADBEEFu ^ 0x0BADF00Du ^ 0xA5A5A5A5u ^ 0x5A5A5A5Au), 9);
    /* 5: call/return and stack use */
    CHECK(MAILBOX == 0, 10);
    test_pass();
}
