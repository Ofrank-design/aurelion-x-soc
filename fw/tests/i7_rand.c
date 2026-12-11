/* I7 constrained-random system regression. The seed is chosen at build time (rand_vectors.h, scripts/gen_rand_vectors.py).
   Per seed: random samples through DMA -> equalizer -> DMA against the Python model, a random list of packets through DMA -> NoC adapter ->
   clock domain crossing router (the testbench checks egress order, port, sop/eop and data), random AES-128-GCM cases against OpenSSL with a
   matching decrypt round trip, and one tampered copy of each case that must be refused with no plaintext released. */
#include "aurelion.h"
#include "rand_vectors.h"
#include "aes_drv.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTLM(len, mode) ((1u << 28) | ((u32)(mode) << 16) | (u32)(len))
#define NPK_MAX 20
#define NSM 96
static desc_t d[NPK_MAX + 2 * (NSM / 16)] __attribute__((aligned(16)));
static u32 inb[NSM] __attribute__((aligned(16)));
static u32 outb[NSM] __attribute__((aligned(16)));
static u32 pkw[NPK_MAX * 24] __attribute__((aligned(16)));

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }
static void spin(u32 n) { while (n--) __asm__ volatile(""); }
/* One START runs at most 8 descriptors (DMA-REQ-003), so longer lists are run in batches. */
#define DMA_BATCH 8u
static void dma_run(u32 id, const desc_t *first) {
    u32 t = 0;
    MEM_BARRIER();
    DMA_DESC_PTR = (u32)first; DMA_CTRL = 1u;
    while ((DMA_STATUS & 1u) && t < 2000000u) t++;
    CHECK(t < 2000000u, id);
    CHECK((DMA_STATUS & 0xEu) == 2u, id + 1);
    DMA_STATUS = 2u;
}

int main(void) {
    u32 i, k, n, nb, st, woff = 0;
    UART_BAUDDIV = 16;
    CHECK(SYSINFO_STATUS == 0, 1);
    /* equalizer */
    for (i = 0; i < RV_NS; i++) { inb[i] = rv_x[i]; outb[i] = 0xCAFEF00Du; }
    DSP_CTRL = 1u;
    for (k = 0, i = 0; i < RV_NS / 16; i++) {         /* an input burst and an output burst per 16 samples, 4 pairs per START */
        d[k].src = (u32)&inb[i * 16]; d[k].dst = 0; d[k].ctl = CTLM(64, 1); d[k].next = (u32)&d[k + 1];
        d[k + 1].src = 0; d[k + 1].dst = (u32)&outb[i * 16]; d[k + 1].ctl = CTLM(64, 2);
        d[k + 1].next = (i + 1 < RV_NS / 16 && (i % 4) != 3) ? (u32)&d[k + 2] : 0;
        k += 2;
        if ((i % 4) == 3 || i + 1 == RV_NS / 16) { dma_run(10, &d[(i / 4) * 8]); }
    }
    CHECK(DSP_IN_COUNT == RV_NS && DSP_OUT_COUNT == RV_NS && !(DSP_STATUS & 1u), 12);
    for (i = 0; i < RV_NS; i++) CHECK(outb[i] == rv_y[i], 13);
    DSP_CTRL = 0;
    /* packets */
    NOC_CTRL = 3u; spin(200);
    for (i = 0; i < RV_NPK; i++) {
        pkw[woff] = (i << 8) | rv_pdst[i];
        for (k = 1; k < rv_plen[i]; k++) pkw[woff + k] = 0xA5000000u | (i << 16) | k;
        d[i].src = (u32)&pkw[woff]; d[i].dst = 0; d[i].ctl = CTLM(rv_plen[i] * 4, 1);
        d[i].next = (i + 1 < RV_NPK && (i % DMA_BATCH) != DMA_BATCH - 1) ? (u32)&d[i + 1] : 0;
        woff += rv_plen[i];
    }
    for (i = 0; i < RV_NPK; i += DMA_BATCH) dma_run(20, &d[i]);
    spin(4000);
    CHECK(NOC_PKTS_IN == RV_NPK && NOC_WORDS_IN == woff && NOC_DROP_HDR == 0 && NOC_MALFORMED == 0, 22);
    NOC_CTRL = 0;
    /* AES-GCM */
    CRYPTO_IV_FIXED = rv_fixed;
    CRYPTO_KEY0 = rv_key[0]; CRYPTO_KEY1 = rv_key[1]; CRYPTO_KEY2 = rv_key[2]; CRYPTO_KEY3 = rv_key[3];
    CHECK(CRYPTO_STATUS & ST_KEYV, 30);
    for (n = 0; n < RV_N; n++) {
        nb = (rv_len[n][1] + 15) / 16;
        st = aes_op(0, rv_len[n][0], rv_len[n][1], rv_aad[n], rv_pt[n], 0, 0);
        CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE, 31);
        for (i = 0; i < 3; i++) CHECK(ivu[i] == rv_iv[n][i], 32);
        for (i = 0; i < 4 * nb; i++) CHECK(cout[i] == rv_ct[n][i], 33);                 /* blocks are zero padded, as in the vectors */
        CHECK(CRYPTO_TAG_OUT0 == rv_tag[n][0] && CRYPTO_TAG_OUT1 == rv_tag[n][1] && CRYPTO_TAG_OUT2 == rv_tag[n][2] && CRYPTO_TAG_OUT3 == rv_tag[n][3], 35);
        CRYPTO_CTRL = 8u;
        st = aes_op(1, rv_len[n][0], rv_len[n][1], rv_aad[n], rv_ct[n], rv_iv[n], rv_tag[n]);
        CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE, 36);
        for (i = 0; i < 4 * nb; i++) CHECK(cout[i] == rv_pt[n][i], 37);
        CRYPTO_CTRL = 8u;
        st = aes_op(1, rv_len[n][0], rv_len[n][1], rv_baad[n], rv_bct[n], rv_iv[n], rv_btag[n]);
        CHECK((st & (ST_DONE | ST_AFAIL)) == (ST_DONE | ST_AFAIL) && !(st & ST_AVAIL), 38);
        SYSINFO_STATUS = 1;
        CRYPTO_CTRL = 8u;
    }
    CRYPTO_CTRL = 4u; for (i = 0; i < 100000u && (CRYPTO_STATUS & (ST_BUSY | 0x1000u)); i++) { }
    CHECK(!(CRYPTO_STATUS & ST_KEYV), 40);
    uart_puts("RAND PASS\n");
    for (i = 0; i < 4000 && (UART_STATUS & 1u); i++) { }
    test_pass();
}
