/* I3: reset in the middle of a DMA copy. The testbench resets the SoC when it sees GPIO out[28].
   Defined semantics (DMA-REQ-008): words already written stay written, no completion is reported,
   all DMA registers return to reset values, and a new transfer works. */
#include "aurelion.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTL(len, mode, irq) ((1u << 28) | ((u32)(irq) << 24) | ((u32)(mode) << 16) | (u32)(len))
#define MAGIC 0x1234ABCDu

static desc_t d[2] __attribute__((aligned(16)));
/* .noinit: crt0 must not zero these after the reset, they are the evidence of the partial transfer */
static u32 bufA[1024] __attribute__((aligned(16), section(".noinit")));
static u32 bufB[1024] __attribute__((aligned(16), section(".noinit")));
static volatile u32 phase __attribute__((section(".noinit")));
static volatile u32 ptrs[2] __attribute__((section(".noinit")));
void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }

int main(void) {
    u32 i, n, k;
    if (phase != MAGIC) {
        phase = MAGIC;
        for (i = 0; i < 1024; i++) { bufA[i] = 0x10000000u + i; bufB[i] = 0; }
        d[0].src = (u32)bufA; d[0].dst = (u32)bufB; d[0].ctl = CTL(4096, 0, 1); d[0].next = 0;
        GPIO_DIR = 1u << 28;
        MEM_BARRIER();
        DMA_DESC_PTR = (u32)&d[0];
        DMA_CTRL = 1u | 4u;
        GPIO_OUT = 1u << 28;                       /* tell the testbench to reset us now */
        for (;;) { }                               /* never reached past the reset */
    }
    /* after the reset */
    CHECK(DMA_STATUS == 0u, 1);                    /* not busy, no DONE, no ERR */
    CHECK(DMA_COMPLETED == 0u && DMA_BYTES == 0u, 2);
    CHECK(DMA_DESC_PTR == 0u && DMA_CTRL == 0u, 3);
    CHECK(DMA_WIN_BASE == SRAM_BASE && DMA_IRQ_THRESH == 1u, 4);
    /* partial transfer: a contiguous prefix was copied, the rest was never touched */
    for (n = 0; n < 1024 && bufB[n] == 0x10000000u + n; n++) { }
    CHECK(n > 0, 11);                              /* something was copied */
    CHECK(n < 1024, 12);                           /* but not everything */
    for (k = n; k < 1024; k++) CHECK(bufB[k] == 0u, 6);
    /* a fresh transfer works and completes exactly once */
    for (i = 0; i < 1024; i++) bufB[i] = 0;
    d[0].src = (u32)bufA; d[0].dst = (u32)bufB; d[0].ctl = CTL(256, 0, 0); d[0].next = 0;
    MEM_BARRIER();
    DMA_DESC_PTR = (u32)&d[0]; DMA_CTRL = 1u;
    for (i = 0; i < 400000u && (DMA_STATUS & 1u); i++) { }
    CHECK(i < 400000u, 7);
    CHECK((DMA_STATUS & 0xEu) == 2u && DMA_COMPLETED == 1u && DMA_BYTES == 256u, 8);
    for (i = 0; i < 64; i++) CHECK(bufB[i] == bufA[i], 9);
    CHECK(bufB[64] == 0u, 10);
    test_pass();
}
