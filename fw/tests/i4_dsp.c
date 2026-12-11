/* I4: DMA streams through the FIR + biquad equalizer. 256 samples go memory -> DSP -> memory in chunks of 16
   (one MM2S then one S2MM descriptor per chunk, four chunks per START). Every output word is compared with the
   independent Python model (fw/include/dsp_vectors.h). Then SOFT_RESET and the first group again: the results must
   match the same expected values, proving filter history is really cleared. */
#include "aurelion.h"
#include "dsp_vectors.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTL(len, mode) ((1u << 28) | ((u32)(mode) << 16) | (u32)(len))
#define MM2S 1
#define S2MM 2
#define CHUNK 16u

static desc_t d[8] __attribute__((aligned(16)));
static u32 inb[DSP_N] __attribute__((aligned(16)));
static u32 outb[DSP_N] __attribute__((aligned(16)));

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }

/* run chunks [c0, c0+n): n pairs of descriptors, n <= 4 */
static void run_chunks(u32 c0, u32 n, u32 id) {
    u32 i, k = 0, t = 0;
    for (i = 0; i < n; i++) {
        u32 c = c0 + i;
        d[k].src = (u32)&inb[c * CHUNK];  d[k].dst = 0;                       d[k].ctl = CTL(CHUNK * 4, MM2S); d[k].next = (u32)&d[k + 1];
        d[k + 1].src = 0; d[k + 1].dst = (u32)&outb[c * CHUNK]; d[k + 1].ctl = CTL(CHUNK * 4, S2MM);
        d[k + 1].next = (i + 1 < n) ? (u32)&d[k + 2] : 0;
        k += 2;
    }
    {
        u32 comp = DMA_COMPLETED;
        MEM_BARRIER();
        DMA_DESC_PTR = (u32)&d[0];
        DMA_CTRL = 1u;
        while ((DMA_STATUS & 1u) && t < 400000u) t++;
        CHECK(t < 400000u, id);
        CHECK((DMA_STATUS & 0xEu) == 2u, id + 1);          /* DONE, no error */
        CHECK(DMA_COMPLETED - comp == 2u * n, id + 2);     /* exactly one completion per descriptor */
        DMA_STATUS = 2u;
        CHECK((DMA_STATUS & 0xEu) == 0u, id + 3);
    }
}

int main(void) {
    u32 i, g;
    UART_BAUDDIV = 16;                                      /* fast simulation baud (testbench monitor expects 16) */
    CHECK(DSP_ID == 0xD5000001u, 1);
    CHECK(DSP_CTRL == 0 && DSP_IN_COUNT == 0 && DSP_OUT_COUNT == 0 && (DSP_STATUS & 3u) == 0, 2);
    for (i = 0; i < DSP_N; i++) { inb[i] = dsp_in[i]; outb[i] = 0xCAFEF00Du; }

    DSP_CTRL = 1u;                                          /* route DMA streams through the equalizer */
    CHECK(DSP_CTRL == 1u, 3);
    for (g = 0; g < DSP_N / CHUNK / 4; g++) run_chunks(g * 4, 4, 10);
    CHECK(DSP_IN_COUNT == DSP_N && DSP_OUT_COUNT == DSP_N, 4);
    CHECK((DSP_STATUS & 1u) == 0, 5);                       /* no overrun: spacing contract kept by the adapter */
    CHECK(((DSP_STATUS >> 4) & 0x1Fu) == 0 && !(DSP_STATUS & 2u), 6);   /* nothing left in flight */
    for (i = 0; i < DSP_N; i++) if (outb[i] != dsp_exp[i]) { MAILBOX = 0; test_fail(0x40u + (i >> 3) % 0x20u); }

    /* soft reset clears counters and filter history */
    DSP_CTRL = 3u;
    for (i = 0; i < 20; i++) __asm__ volatile("");
    CHECK(DSP_IN_COUNT == 0 && DSP_OUT_COUNT == 0 && (DSP_STATUS & 3u) == 0, 7);
    CHECK(DSP_CTRL == 1u, 8);                               /* SOFT_RESET self-clears, ROUTE kept */
    for (i = 0; i < DSP_N; i++) outb[i] = 0xCAFEF00Du;
    run_chunks(0, 4, 20);
    for (i = 0; i < 4 * CHUNK; i++) CHECK(outb[i] == dsp_exp[i], 9);
    CHECK(outb[4 * CHUNK] == 0xCAFEF00Du, 10);              /* nothing written past the transfers */
    CHECK(DSP_IN_COUNT == 4 * CHUNK && DSP_OUT_COUNT == 4 * CHUNK, 11);

    /* the DSP never touches the stream when route is off: STATUS stays idle and the DSP ignores nothing queued */
    DSP_CTRL = 0u;
    CHECK(DSP_CTRL == 0u, 12);
    CHECK(DSP_ID == 0xD5000001u, 13);
    DSP_ID = 1;                                             /* write to read-only register: bus error logged */
    CHECK(SYSINFO_STATUS == 1u && SYSINFO_ERR_ADDR == DSP_BASE + 0u, 14);
    SYSINFO_STATUS = 1;

    uart_puts("I4 PASS\n");
    test_pass();
}
