/* I7 system demonstration (docs/spec/demo.md). One image, one run, the blueprint section 44 sequence minus the parts that
   need other runs (boot acceptance: `make boot-sim`; watchdog recovery: `make i7-wdt-sim`). Every step is self-checking and
   prints "OK <name>"; a failed check stops with MAILBOX = 0xBAD000NN and prints nothing more. Data comes from independent
   models (Python filter model, OpenSSL), not from the RTL. Ends with the performance counters (timer clocks). */
#include "aurelion.h"
#include "dsp_demo_vectors.h"
#include "crypto_vectors.h"
#include "aes_drv.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTLM(len, mode) ((1u << 28) | ((u32)(mode) << 16) | (u32)(len))
#define DEMO_SAMPLES 64u
static desc_t d[8] __attribute__((aligned(16)));
static u32 inb[DEMO_SAMPLES] __attribute__((aligned(16)));
static u32 outb[DEMO_SAMPLES] __attribute__((aligned(16)));
static u32 pk[3][8] __attribute__((aligned(16)));
static volatile u32 g_tmr, g_gpio;
static u32 perf[6];

void trap_handler(u32 mcause, u32 mepc) {
    
    if (mcause == 0x80000007u) { g_tmr++; TIMER_CMP_HI = 0xFFFFFFFFu; TIMER_CMP_LO = 0xFFFFFFFFu; }
    else if (mcause == 0x8000000Bu) { if (IRQC_ACTIVE & 2u) { GPIO_IRQ_ST = 2u; g_gpio++; } }
    else { MAILBOX = 0xE0000000u | ((mcause & 0xFFu) << 16) | (mepc & 0xFFFFu); for (;;) { } }
}

static void hex8(u32 v) { int i; for (i = 28; i >= 0; i -= 4) uart_putc("0123456789ABCDEF"[(v >> i) & 15u]); }
static void spin(u32 n) { while (n--) __asm__ volatile(""); }
static u32 now(void) { return TIMER_MTIME_LO; }

static u32 mix(u32 a, u32 b) { return (a << 7 | a >> 25) ^ (b * 0x9E3779B1u); }
static u32 f_add(u32 a, u32 b) { return a + b; }
static u32 f_sub(u32 a, u32 b) { return a - b; }

static void dma_run(u32 id) {
    u32 t = 0;
    MEM_BARRIER();
    DMA_DESC_PTR = (u32)&d[0]; DMA_CTRL = 1u;
    while ((DMA_STATUS & 1u) && t < 400000u) t++;
    CHECK(t < 400000u, id);
    CHECK((DMA_STATUS & 0xEu) == 2u, id + 1);
    DMA_STATUS = 2u;
}
int main(void) {
    u32 i, k, t0, a, b, w0, r0;
#ifdef DEMO_PAYLOAD
    WDT_FEED = 0x5EEDF00Du;
#else
    UART_BAUDDIV = 16;
#endif
    uart_puts("AURELION-X DEMO\n");

    /* 1-2: hardware identity and version */
    CHECK(SYSINFO_ID == 0xA0E10001u, 1);
    CHECK(SYSINFO_VERSION == 0x00000700u, 2);
    CHECK(WDT_VERSION == 0x0DC00001u && DSP_ID == 0xD5000001u && CRYPTO_VERSION == 0xC0DE0001u, 3);
#ifndef DEMO_PAYLOAD
    CHECK(SYSINFO_STATUS == 0, 4);
#endif
    uart_puts("ID "); hex8(SYSINFO_ID); uart_putc(' '); hex8(SYSINFO_VERSION); uart_putc('\n');

    /* 3: CPU self test (arithmetic, shifts, compare, sign extension, indirect calls) */
    t0 = now();
    {
        volatile u32 x = 0x12345678u, y = 0x0000001Fu; volatile int sx = -5; volatile signed char sb = (signed char)0x80; volatile u8 ub = 0x80;
        u32 (*fp[2])(u32, u32) = { f_add, f_sub };
        CHECK((x << 4) == 0x23456780u && (x >> 12) == 0x00012345u, 10);
        CHECK(((int)0x80000000u >> y) == (int)0xFFFFFFFFu, 11);
        CHECK(sx < 3 && (u32)sx > 3u && -sx == 5, 12);
        CHECK((int)sb == -128 && (u32)ub == 128u, 13);
        CHECK(fp[0](x, y) == 0x12345697u && fp[1](x, y) == 0x12345659u, 14);
        a = 1; for (i = 0; i < 100; i++) a = mix(a, i);
        b = 1; for (i = 0; i < 100; i++) b = mix(b, i);
        CHECK(a == b && a == 0x1C9E07E4u, 16);      /* value computed by an independent Python model */
    }
    perf[0] = now() - t0;
    uart_puts("OK cpu\n");

    /* 4: memory test (walking bit on SRAM word, address in address over 1 KiB, byte lanes) */
    t0 = now();
    {
#ifdef DEMO_PAYLOAD
        volatile u32 *base = (volatile u32 *)(SRAM_BASE + 0x3800u);   /* above the image window, below the stack */
#else
        volatile u32 *base = (volatile u32 *)(SRAM_BASE + 0x2000u);
#endif
        volatile u32 *p;
        for (i = 0; i < 32; i++) { *base = 1u << i; CHECK(*base == (1u << i), 20); }
        for (p = base; p < base + 256; p++) *p = (u32)p ^ 0xA5A5A5A5u;
        for (p = base; p < base + 256; p++) CHECK(*p == ((u32)p ^ 0xA5A5A5A5u), 21);
        *base = 0; ((volatile u8 *)base)[2] = 0xC3; CHECK(*base == 0x00C30000u, 22);
    }
    perf[1] = now() - t0;
    uart_puts("OK mem\n");

    /* 5-6: timer compare interrupt and GPIO interrupt through the interrupt controller */
    TIMER_CMP_HI = 0; TIMER_CMP_LO = now() + 200;
    csr_set_mie(MIE_MTIE); csr_set_mstatus(MSTATUS_MIE);
    for (i = 0; i < 20000 && !g_tmr; i++) { }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MTIE);
    CHECK(g_tmr == 1, 30);
#ifndef DEMO_PAYLOAD                                   /* the boot testbench does not loop GPIO outputs back to inputs */
    GPIO_OUT = 0; GPIO_DIR = 1; GPIO_IRQ_ST = 0xFFFFFFFFu; GPIO_IRQ_EN = 2u; IRQC_ENABLE = 2u;
    csr_set_mie(MIE_MEIE); csr_set_mstatus(MSTATUS_MIE);
    GPIO_SET = 1u;
    for (i = 0; i < 20000 && !g_gpio; i++) { }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MEIE);
    CHECK(g_gpio == 1 && GPIO_IRQ_ST == 0, 31);
    IRQC_ENABLE = 0; GPIO_IRQ_EN = 0; GPIO_DIR = 0; GPIO_OUT = 0;
#endif
    w0 = SYSINFO_SCR_WRITES; r0 = SYSINFO_SCR_READS; SYSINFO_SCRATCH = 0x1234ABCDu; CHECK(SYSINFO_SCRATCH == 0x1234ABCDu, 32);
    CHECK(SYSINFO_SCR_WRITES - w0 == 1u && SYSINFO_SCR_READS - r0 == 1u, 33);
    uart_puts("OK irq\n");

    /* 7-12: DMA streams DEMO_SAMPLES samples through the FIR+biquad equalizer; output compared with the Python model */
    t0 = now();
    for (i = 0; i < DEMO_SAMPLES; i++) { inb[i] = dsp_in[i]; outb[i] = 0xCAFEF00Du; }
    DSP_CTRL = 1u;
    for (k = 0, i = 0; i < DEMO_SAMPLES / 16; i++) {
        d[k].src = (u32)&inb[i * 16]; d[k].dst = 0; d[k].ctl = CTLM(64, 1); d[k].next = (u32)&d[k + 1];
        d[k + 1].src = 0; d[k + 1].dst = (u32)&outb[i * 16]; d[k + 1].ctl = CTLM(64, 2); d[k + 1].next = (i + 1 < DEMO_SAMPLES / 16) ? (u32)&d[k + 2] : 0;
        k += 2;
    }
    dma_run(40);
    CHECK(DSP_IN_COUNT == DEMO_SAMPLES && DSP_OUT_COUNT == DEMO_SAMPLES && !(DSP_STATUS & 1u), 42);
    for (i = 0; i < DEMO_SAMPLES; i++) CHECK(outb[i] == dsp_exp[i], 43);
    DSP_CTRL = 0;
    perf[2] = now() - t0;
    uart_puts("OK dsp\n");

    /* 13: three packets through DMA -> NoC adapter -> clock domain crossing router, counters checked */
    t0 = now();
    {
        static const u8 plen[3] = {1, 5, 8};
        for (i = 0; i < 3; i++) { pk[i][0] = (i << 8) | i; for (k = 1; k < plen[i]; k++) pk[i][k] = 0xA5000000u | (i << 16) | k; }
        NOC_CTRL = 3u; spin(200);
        CHECK(NOC_STATUS & 1u, 50);
        for (i = 0; i < 3; i++) { d[i].src = (u32)pk[i]; d[i].dst = 0; d[i].ctl = CTLM(plen[i] * 4, 1); d[i].next = (i < 2) ? (u32)&d[i + 1] : 0; }
        dma_run(51);
        spin(2000);
        CHECK(NOC_PKTS_IN == 3u && NOC_WORDS_IN == 14u && NOC_DROP_HDR == 0 && NOC_MALFORMED == 0, 53);
        NOC_CTRL = 0;
    }
    perf[3] = now() - t0;
    uart_puts("OK noc\n");

    /* 14-15: AES-128-GCM known answers from OpenSSL, then the same data with one flipped tag bit must be refused */
    t0 = now();
    {
        u32 st, n, nb, bad[4];
        CRYPTO_CTRL = 4u; for (i = 0; i < 100000u && (CRYPTO_STATUS & (ST_BUSY | 0x1000u)); i++) { }
        CRYPTO_IV_FIXED = cv_fixed;
        CRYPTO_KEY0 = cv_key[0]; CRYPTO_KEY1 = cv_key[1]; CRYPTO_KEY2 = cv_key[2]; CRYPTO_KEY3 = cv_key[3];
        CHECK(CRYPTO_STATUS & ST_KEYV, 60);
        for (n = 0; n < CV_N; n++) {                       /* all six OpenSSL vectors, hardware nonce counter 0..5 */
            nb = (cv_len[n][1] + 15) / 16;
            st = aes_op(0, cv_len[n][0], cv_len[n][1], cv_aad[n], cv_pt[n], 0, 0);
            CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE, 61);
            for (i = 0; i < 3; i++) CHECK(ivu[i] == cv_iv[n][i], 62);
            for (i = 0; i < 4 * nb; i++) CHECK(cout[i] == cv_ct[n][i], 63);
            CHECK(CRYPTO_TAG_OUT0 == cv_tag[n][0] && CRYPTO_TAG_OUT3 == cv_tag[n][3], 64);
            CRYPTO_CTRL = 8u;
        }
        CRYPTO_CTRL = 8u;
        n = CV_N - 1; nb = (cv_len[n][1] + 15) / 16;
        st = aes_op(1, cv_len[n][0], cv_len[n][1], cv_aad[n], cv_ct[n], cv_iv[n], cv_tag[n]);
        CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE, 65);
        for (i = 0; i < 4 * nb; i++) CHECK(cout[i] == cv_pt[n][i], 66);
        CRYPTO_CTRL = 8u;
        uart_puts("OK aes\n");
        for (i = 0; i < 4; i++) bad[i] = cv_tag[n][i];
        bad[1] ^= 0x00400000u;
        st = aes_op(1, cv_len[n][0], cv_len[n][1], cv_aad[n], cv_ct[n], cv_iv[n], bad);
        CHECK((st & (ST_DONE | ST_AFAIL)) == (ST_DONE | ST_AFAIL) && !(st & ST_AVAIL), 67);
        CHECK(CRYPTO_DOUT0 == 0 && SYSINFO_STATUS == 1u, 68);   /* no plaintext released; bus error logged */
        SYSINFO_STATUS = 1;
        CRYPTO_CTRL = 8u;
        CRYPTO_CTRL = 4u; for (i = 0; i < 100000u && (CRYPTO_STATUS & (ST_BUSY | 0x1000u)); i++) { }
        CHECK(!(CRYPTO_STATUS & ST_KEYV), 69);
    }
    perf[4] = now() - t0;
    uart_puts("OK tamper\n");

    /* 18: summary and counters */
    CHECK(SYSINFO_STATUS == 0, 80);
#ifdef DEMO_PAYLOAD
    CHECK(WDT_CTRL == 1u && (WDT_STATUS & 1u) == 0, 81);       /* armed by the boot ROM, no reset so far */
    WDT_FEED = 0x5EEDF00Du;
    CHECK(BOOTCTL_LOCK == 1u && BOOTCTL_STATE == 1u, 82);      /* the boot record is locked */
    uart_puts("LOCKED\n");
#else
    CHECK(WDT_CTRL == 0 && (WDT_STATUS & 1u) == 0, 81);        /* watchdog disarmed and no reset cause: normal run */
#endif
    uart_puts("DEMO PASS\n");
#ifndef DEMO_PAYLOAD
    uart_puts("PERF"); for (i = 0; i < 5; i++) { uart_putc(' '); hex8(perf[i]); } uart_putc('\n');
#else
    (void)perf;
#endif
    for (i = 0; i < 4000 && (UART_STATUS & 1u); i++) { }
    test_pass();
}
