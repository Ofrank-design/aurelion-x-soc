/* I5: DMA -> NoC ingress adapter -> async-FIFO packet router (egress clock unrelated to clk) -> 4 egress ports.
   Packet format v1 (docs/spec/noc.md): beat 0 = header {tag[31:8], rsvd[7:2]=0, dest[1:0]}, DMA descriptor end = last.
   Six good packets, one packet with reserved header bits (must be dropped whole and counted), then a long packet
   while the testbench holds egress ready low (GPIO out[27]) to prove backpressure reaches the DMA without loss.
   The testbench scoreboard checks every egress beat (order, dest port, sop/eop, data). */
#include "aurelion.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
#define CTL(len) ((1u << 28) | (1u << 16) | (u32)(len))    /* MM2S */
#define NPK 7
static const u8 plen[NPK] = {1, 5, 16, 3, 8, 2, 64};
static const u32 phdr[NPK] = {0x000, 0x101, 0x202, 0x30F, 0x403, 0x501, 0x602};   /* idx<<8 | dest; idx3 has reserved bits */
static u32 pk[NPK][64] __attribute__((aligned(16)));
static desc_t d[NPK] __attribute__((aligned(16)));

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }

static void send(u32 first, u32 n, u32 id) {
    u32 i, t = 0, comp = DMA_COMPLETED;
    for (i = 0; i < n; i++) {
        d[i].src = (u32)pk[first + i]; d[i].dst = 0; d[i].ctl = CTL(plen[first + i] * 4);
        d[i].next = (i + 1 < n) ? (u32)&d[i + 1] : 0;
    }
    MEM_BARRIER();
    DMA_DESC_PTR = (u32)&d[0];
    DMA_CTRL = 1u;
    while ((DMA_STATUS & 1u) && t < 400000u) t++;
    CHECK(t < 400000u, id);
    CHECK((DMA_STATUS & 0xEu) == 2u, id + 1);
    CHECK(DMA_COMPLETED - comp == n, id + 2);
    DMA_STATUS = 2u;
}

int main(void) {
    u32 i, k, t;
    UART_BAUDDIV = 16;
    GPIO_DIR = 1u << 27; GPIO_OUT = 0;
    CHECK(NOC_CTRL == 0 && NOC_PKTS_IN == 0 && NOC_WORDS_IN == 0 && NOC_DROP_HDR == 0, 1);
    for (i = 0; i < NPK; i++) {
        pk[i][0] = phdr[i];
        for (k = 1; k < plen[i]; k++) pk[i][k] = 0xA5000000u | (i << 16) | k;
    }
    NOC_CTRL = 3u;                                          /* enable adapter + route DMA stream to the NoC */
    CHECK(NOC_CTRL == 3u, 2);
    for (t = 0; t < 200; t++) __asm__ volatile("");
    CHECK(NOC_STATUS & 1u, 3);                              /* egress link up seen through the synchronizer */

    send(0, 6, 10);                                         /* packets 0..5, includes the bad-header one */
    for (t = 0; t < 3000; t++) __asm__ volatile("");        /* let the router drain */
    CHECK(NOC_PKTS_IN == 5u, 4);
    CHECK(NOC_WORDS_IN == 1u + 5 + 16 + 8 + 2, 5);
    CHECK(NOC_DROP_HDR == 1u, 6);
    CHECK(NOC_MALFORMED == 0, 7);

    /* backpressure: egress held, a 64-beat packet cannot fit the router buffering */
    GPIO_OUT = 1u << 27;
    d[0].src = (u32)pk[6]; d[0].dst = 0; d[0].ctl = CTL(64 * 4); d[0].next = 0;
    MEM_BARRIER();
    DMA_DESC_PTR = (u32)&d[0];
    DMA_CTRL = 1u;
    for (t = 0; t < 3000; t++) __asm__ volatile("");
    CHECK(DMA_STATUS & 1u, 20);                             /* still busy: stalled by the full router */
    CHECK(NOC_STATUS & 2u, 21);                             /* write side reports full */
    GPIO_OUT = 0;
    for (t = 0; (DMA_STATUS & 1u) && t < 400000u; t++) { }
    CHECK(t < 400000u, 22);
    CHECK((DMA_STATUS & 0xEu) == 2u, 23);
    DMA_STATUS = 2u;
    for (t = 0; t < 3000; t++) __asm__ volatile("");
    CHECK(NOC_PKTS_IN == 6u && NOC_WORDS_IN == 96u && NOC_DROP_HDR == 1u, 24);
    CHECK(NOC_MALFORMED == 0, 25);
    CHECK(SYSINFO_STATUS == 0, 26);

    uart_puts("I5 PASS\n");
    test_pass();
}
