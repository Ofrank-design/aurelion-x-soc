/* I3: DMA. Memory to memory, memory to stream, stream to memory, descriptor chains, validation errors,
   backpressure, timeout, abort and interrupt coalescing.
   Testbench wiring (tb/soc/tb_soc.sv): GPIO out[30] = hold sink (long backpressure),
   out[29] = stream source mode (0: loop back what the sink received, 1: counter packets of 8 words). */
#include "aurelion.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTL(len, mode, irq) ((1u << 28) | ((u32)(irq) << 24) | ((u32)(mode) << 16) | (u32)(len))
#define M2M 0
#define MM2S 1
#define S2MM 2
#define E_DESC 1
#define E_VER 2
#define E_MODE 3
#define E_ALIGN 4
#define E_LEN 5
#define E_RANGE 6
#define E_OVERLAP 7
#define E_CHAIN 8
#define E_EARLY 9
#define E_ABORT 10
#define E_TIMEOUT 11
#define CANARY 0xCAFEF00Du

static desc_t d[10] __attribute__((aligned(16)));
static u32 bufA[1024] __attribute__((aligned(16)));
static u32 bufB[1024] __attribute__((aligned(16)));
static volatile u32 g_dma_irq;
static u32 g_irq_en;

void trap_handler(u32 mcause, u32 mepc) {
    (void)mepc;
    if (mcause == 0x8000000Bu && (IRQC_ACTIVE & 4u)) { g_dma_irq++; DMA_STATUS = 2u; }
    else test_fail(0xE0u);
}

static void spin(u32 n) { while (n--) __asm__ volatile(""); }
static void fillA(u32 n, u32 seed) { for (u32 i = 0; i < n; i++) bufA[i] = (i * 0x01010101u) ^ seed ^ 0xA5A50000u; }
static void canB(void) { for (u32 i = 0; i < 1024; i++) bufB[i] = CANARY; }
static void setd(u32 i, u32 src, u32 dst, u32 ctl, u32 next) { d[i].src = src; d[i].dst = dst; d[i].ctl = ctl; d[i].next = next; }

/* start and wait; returns STATUS. id selects the failure code on a hang */
static u32 run(u32 first, u32 id) {
    u32 n = 0;
    MEM_BARRIER();
    DMA_DESC_PTR = first;
    DMA_CTRL = 1u | (g_irq_en << 2);
    while ((DMA_STATUS & 1u) && n < 400000u) n++;
    CHECK(n < 400000u, id);
    return DMA_STATUS;
}
static void clear(u32 id) { DMA_STATUS = 0xEu; CHECK((DMA_STATUS & 0xFFFFu) == 0, id); }   /* CHAIN_POS is informational and stays */

/* expect a validation or runtime error with a given code; STATUS must show ERR and the right code */
static void expect_err(u32 first, u32 code, u32 addr, u32 id) {
    u32 c0 = DMA_COMPLETED, st = run(first, id);
    CHECK(st & 4u, id + 1);
    CHECK(((st >> 8) & 0xFu) == code, id + 2);
    if (addr != 0xFFFFFFFFu) CHECK(DMA_ERR_ADDR == addr, id + 3);
    (void)c0;
    clear(id + 4);
}

int main(void) {
    u32 i, L, c0, b0, st;
    static const u32 lens[] = {4, 8, 12, 16, 60, 64, 256, 1024, 4096};

    /* 1: reset state */
    CHECK(DMA_WIN_BASE == SRAM_BASE, 1);
    CHECK(DMA_WIN_LIMIT == SRAM_BASE + SRAM_BYTES, 2);
    CHECK(DMA_IRQ_THRESH == 1u && DMA_VERSION == 1u && DMA_COMPLETED == 0u && DMA_BYTES == 0u && DMA_STATUS == 0u, 3);

    /* 2: memory to memory, length sweep, exactly one completion each, nothing written past the end */
    for (u32 k = 0; k < sizeof(lens) / sizeof(lens[0]); k++) {
        L = lens[k];
        fillA(1024, L); canB();
        setd(0, (u32)bufA, (u32)bufB, CTL(L, M2M, 0), 0);
        c0 = DMA_COMPLETED; b0 = DMA_BYTES;
        st = run((u32)&d[0], 10);
        CHECK((st & 0xEu) == 2u, 11);                       /* DONE only */
        CHECK(DMA_COMPLETED == c0 + 1 && DMA_BYTES == b0 + L, 12);
        for (i = 0; i < L / 4; i++) CHECK(bufB[i] == bufA[i], 13);
        for (; i < 1024; i++) CHECK(bufB[i] == CANARY, 14);
        clear(15);
    }
    /* offset (not 16-byte aligned) buffers */
    fillA(64, 0x77); canB();
    setd(0, (u32)&bufA[1], (u32)&bufB[3], CTL(64, M2M, 0), 0);
    run((u32)&d[0], 16); for (i = 0; i < 16; i++) CHECK(bufB[3 + i] == bufA[1 + i], 17);
    CHECK(bufB[2] == CANARY && bufB[19] == CANARY, 18); clear(19);

    /* 3: zero length completes without touching memory */
    canB(); setd(0, (u32)bufA, (u32)bufB, CTL(0, M2M, 0), 0);
    c0 = DMA_COMPLETED; st = run((u32)&d[0], 20);
    CHECK((st & 0xEu) == 2u && DMA_COMPLETED == c0 + 1, 21);
    for (i = 0; i < 1024; i++) CHECK(bufB[i] == CANARY, 22);
    clear(23);

    /* 4: descriptor chain, interrupt coalescing (ISR counts DMA interrupts) */
    fillA(1024, 0x99); canB();
    setd(0, (u32)&bufA[0],   (u32)&bufB[0],   CTL(1024, M2M, 1), (u32)&d[1]);
    setd(1, (u32)&bufA[256], (u32)&bufB[256], CTL(1024, M2M, 1), (u32)&d[2]);
    setd(2, (u32)&bufA[512], (u32)&bufB[512], CTL(1024, M2M, 1), 0);
    IRQC_ENABLE = 4u; g_irq_en = 1; csr_set_mie(MIE_MEIE); csr_set_mstatus(MSTATUS_MIE);
    DMA_IRQ_THRESH = 2; g_dma_irq = 0; c0 = DMA_COMPLETED;
    run((u32)&d[0], 24); spin(3000);
    CHECK(DMA_COMPLETED == c0 + 3, 25);
    CHECK(g_dma_irq == 2u, 26);                              /* after descriptor 2, and at chain end */
    CHECK((DMA_STATUS & 0xFFFFu) == 0u, 27);                 /* ISR cleared DONE */
    DMA_IRQ_THRESH = 1; g_dma_irq = 0; canB();
    run((u32)&d[0], 28); spin(3000);
    CHECK(g_dma_irq == 3u, 29);
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MEIE); IRQC_ENABLE = 0; g_irq_en = 0; DMA_IRQ_THRESH = 1;
    for (i = 0; i < 768; i++) CHECK(bufB[i] == bufA[i], 30);
    CHECK(bufB[768] == CANARY, 31);
    clear(32);

    /* 5: validation errors. Every one must leave memory alone and leave the engine usable. */
    fillA(1024, 0x55); canB();
    c0 = DMA_COMPLETED;
    setd(0, (u32)bufA + 2, (u32)bufB, CTL(16, M2M, 0), 0);       expect_err((u32)&d[0], E_ALIGN, (u32)bufA + 2, 40);
    setd(0, (u32)bufA, (u32)bufB + 1, CTL(16, M2M, 0), 0);       expect_err((u32)&d[0], E_ALIGN, (u32)bufB + 1, 45);
    setd(0, (u32)bufA, (u32)bufB, CTL(6, M2M, 0), 0);            expect_err((u32)&d[0], E_ALIGN, 6, 50);
    setd(0, (u32)bufA, (u32)bufB, CTL(4100, M2M, 0), 0);         expect_err((u32)&d[0], E_LEN, 4100, 55);
    setd(0, (u32)bufA, (u32)bufB, CTL(16, M2M, 0) ^ (3u << 28), 0); expect_err((u32)&d[0], E_VER, (u32)&d[0], 60);
    setd(0, (u32)bufA, (u32)bufB, CTL(16, 3, 0), 0);             expect_err((u32)&d[0], E_MODE, (u32)&d[0], 65);
    setd(0, 0xFFFFFFF0u, (u32)bufB, CTL(32, M2M, 0), 0);         expect_err((u32)&d[0], E_RANGE, 0xFFFFFFF0u, 70);
    setd(0, SRAM_BASE + SRAM_BYTES - 16, (u32)bufB, CTL(32, M2M, 0), 0); expect_err((u32)&d[0], E_RANGE, SRAM_BASE + SRAM_BYTES - 16, 75);
    {
        u32 rom0 = *(volatile u32 *)0x100u;
        setd(0, (u32)bufA, 0x100u, CTL(16, M2M, 0), 0);          expect_err((u32)&d[0], E_RANGE, 0x100u, 80);
        CHECK(*(volatile u32 *)0x100u == rom0, 85);
        SYSINFO_SCRATCH = 0x1234u;
        setd(0, (u32)bufA, SYSINFO_BASE + 8, CTL(4, M2M, 0), 0); expect_err((u32)&d[0], E_RANGE, SYSINFO_BASE + 8, 86);
        CHECK(SYSINFO_SCRATCH == 0x1234u, 91);
    }
    setd(0, (u32)bufA, (u32)&bufA[8], CTL(64, M2M, 0), 0);       expect_err((u32)&d[0], E_OVERLAP, (u32)&bufA[8], 92);
    setd(0, (u32)bufA, (u32)bufB, CTL(16, M2M, 0), (u32)&d[1] + 4); expect_err((u32)&d[0], E_ALIGN, (u32)&d[1] + 4, 97);
    expect_err((u32)&d[0] + 4, E_DESC, (u32)&d[0] + 4, 102);     /* unaligned descriptor pointer */
    expect_err(0x20000000u, E_DESC, 0x20000000u, 107);           /* descriptor outside the window */
    for (i = 0; i < 1024; i++) CHECK(bufB[i] == CANARY, 112);    /* none of the above wrote anything */
    CHECK(DMA_COMPLETED == c0, 113);
    /* chain loop: bounded at 8 */
    setd(0, (u32)bufA, (u32)bufB, CTL(4, M2M, 0), (u32)&d[0]);
    st = run((u32)&d[0], 114);
    CHECK((st & 4u) && ((st >> 8) & 0xFu) == E_CHAIN && ((st >> 16) & 0xFFu) == 8u, 115);
    CHECK(DMA_COMPLETED == c0 + 8, 116);
    clear(117);
    /* good first descriptor, bad second: first completes, second is quarantined */
    canB(); c0 = DMA_COMPLETED;
    setd(0, (u32)bufA, (u32)bufB, CTL(16, M2M, 0), (u32)&d[1]);
    setd(1, (u32)bufA, (u32)&bufB[16], CTL(16, 3, 0), 0);
    st = run((u32)&d[0], 118);
    CHECK((st & 4u) && ((st >> 8) & 0xFu) == E_MODE, 119);
    CHECK(DMA_COMPLETED == c0 + 1 && bufB[3] == bufA[3] && bufB[16] == CANARY, 120);
    clear(121);
    /* window restriction: only the descriptor area is allowed, so the data copy must be refused */
    DMA_WIN_BASE = (u32)&d[0]; DMA_WIN_LIMIT = (u32)&d[0] + sizeof(d);
    setd(0, (u32)bufA, (u32)bufB, CTL(16, M2M, 0), 0);
    expect_err((u32)&d[0], E_RANGE, (u32)bufA, 122);
    DMA_WIN_BASE = 0; DMA_WIN_LIMIT = 0xFFFFFFFFu;               /* wider than SRAM: clamped to SRAM */
    setd(0, (u32)bufA, (u32)bufB, CTL(16, M2M, 0), 0);
    st = run((u32)&d[0], 127); CHECK((st & 0xEu) == 2u, 128); clear(129);
    DMA_WIN_BASE = SRAM_BASE; DMA_WIN_LIMIT = SRAM_BASE + SRAM_BYTES;
    /* configuration is locked while busy; a second START is ignored and the transfer completes once */
    SYSINFO_STATUS = 1;
    fillA(1024, 0x31); canB(); c0 = DMA_COMPLETED;
    setd(0, (u32)bufA, (u32)bufB, CTL(4096, M2M, 0), 0);
    MEM_BARRIER(); DMA_DESC_PTR = (u32)&d[0]; DMA_CTRL = 1u;
    CHECK(DMA_STATUS & 1u, 130);
    DMA_DESC_PTR = 0; DMA_CTRL = 1u;
    { u32 n = 0; while ((DMA_STATUS & 1u) && n < 400000u) n++; CHECK(n < 400000u, 131); }
    CHECK(DMA_DESC_PTR == (u32)&d[0], 132);
    CHECK(SYSINFO_STATUS == 1u, 133); SYSINFO_STATUS = 1;
    st = DMA_STATUS;
    CHECK((st & 0xEu) == 0xAu, 134);                            /* DONE and START_IGNORED */
    CHECK(DMA_COMPLETED == c0 + 1, 135);
    for (i = 0; i < 1024; i++) CHECK(bufB[i] == bufA[i], 136);
    clear(137);

    /* 6: memory to stream, then stream to memory, through the testbench loopback FIFO with random backpressure */
    GPIO_DIR = 7u << 28; GPIO_OUT = 0;
    {
        static const u32 sl[] = {4, 64, 1024};
        for (u32 k = 0; k < 3; k++) {
            L = sl[k]; fillA(1024, 0x1000 + L); canB();
            setd(0, (u32)bufA, 0, CTL(L, MM2S, 0), (u32)&d[1]);
            setd(1, 0, (u32)bufB, CTL(L, S2MM, 0), 0);
            c0 = DMA_COMPLETED;
            st = run((u32)&d[0], 140);
            CHECK((st & 0xEu) == 2u && DMA_COMPLETED == c0 + 2, 141);
            for (i = 0; i < L / 4; i++) CHECK(bufB[i] == bufA[i], 142);
            CHECK(bufB[L / 4] == CANARY, 143);
            clear(144);
        }
    }
    /* long backpressure: sink held for thousands of cycles, nothing lost or duplicated after release */
    fillA(16, 0x2222); canB();
    GPIO_OUT = 1u << 30;
    setd(0, (u32)bufA, 0, CTL(64, MM2S, 0), 0);
    MEM_BARRIER(); DMA_DESC_PTR = (u32)&d[0]; DMA_CTRL = 1u;
    spin(4000);
    CHECK(DMA_STATUS & 1u, 150);                                 /* still waiting for the sink */
    GPIO_OUT = 0;
    { u32 n = 0; while ((DMA_STATUS & 1u) && n < 400000u) n++; CHECK(n < 400000u, 151); }
    clear(152);
    setd(0, 0, (u32)bufB, CTL(64, S2MM, 0), 0);
    run((u32)&d[0], 153);
    for (i = 0; i < 16; i++) CHECK(bufB[i] == bufA[i], 154);
    clear(155);

    /* 7: stream to memory from the counter source (packets of 8 words) */
    GPIO_OUT = 1u << 29; canB();
    setd(0, 0, (u32)bufB, CTL(32, S2MM, 0), (u32)&d[1]);
    setd(1, 0, (u32)&bufB[8], CTL(32, S2MM, 0), 0);
    st = run((u32)&d[0], 160);
    CHECK((st & 0xEu) == 2u, 161);
    CHECK((bufB[0] & 7u) == 0u, 162);
    for (i = 1; i < 16; i++) CHECK(bufB[i] == bufB[0] + i, 163);
    CHECK(bufB[16] == CANARY, 164);
    clear(165);
    /* stream ends early: the packet has 8 words but LEN asks for 16 */
    canB(); c0 = DMA_COMPLETED;
    setd(0, 0, (u32)bufB, CTL(64, S2MM, 0), 0);
    expect_err((u32)&d[0], E_EARLY, (u32)&bufB[7], 170);
    CHECK(DMA_COMPLETED == c0, 175);
    for (i = 1; i < 8; i++) CHECK(bufB[i] == bufB[0] + i, 176);
    CHECK(bufB[8] == CANARY, 177);

    /* 8: stall timeout, abort, recovery */
    GPIO_OUT = 1u << 30;                                         /* sink held, loopback mode */
    setd(0, (u32)bufA, 0, CTL(64, MM2S, 0), 0);
    DMA_TIMEOUT = 300;
    expect_err((u32)&d[0], E_TIMEOUT, (u32)bufA, 180);
    DMA_TIMEOUT = 0;
    MEM_BARRIER(); DMA_DESC_PTR = (u32)&d[0]; DMA_CTRL = 1u;
    spin(3000);
    CHECK(DMA_STATUS & 1u, 190);
    DMA_CTRL = 2u;                                               /* abort */
    { u32 n = 0; while ((DMA_STATUS & 1u) && n < 400000u) n++; CHECK(n < 400000u, 191); }
    CHECK(((DMA_STATUS >> 8) & 0xFu) == E_ABORT && (DMA_STATUS & 4u), 192);
    clear(193);
    GPIO_OUT = 0;
    /* the engine still works and the stalled attempts left no stray words in the stream */
    fillA(16, 0x4444); canB();
    setd(0, (u32)bufA, 0, CTL(64, MM2S, 0), (u32)&d[1]);
    setd(1, 0, (u32)bufB, CTL(64, S2MM, 0), 0);
    st = run((u32)&d[0], 194);
    CHECK((st & 0xEu) == 2u, 195);
    for (i = 0; i < 16; i++) CHECK(bufB[i] == bufA[i], 196);
    clear(197);
    CHECK(SYSINFO_STATUS == 0u, 198);                            /* no bus error anywhere along the way */
    test_pass();
}
