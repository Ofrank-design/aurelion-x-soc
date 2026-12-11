/* I7: watchdog. One image, two runs. Run 1 (power-on, CAUSE=0): register behavior, rejected writes, arming, feeding with
   the correct key, a wrong key that must not reload, then the feed stops. The watchdog must reset the SoC (the testbench
   measures the time from the last good feed to the reset). Run 2 (CAUSE=1): the reset cause survived, the reset count is 1,
   EN/LOAD/BADFEED and other peripherals are back to reset values, SRAM kept its contents, CAUSE clears by write 1. */
#include "aurelion.h"

typedef struct { u32 src, dst, ctl, next; } desc_t;
static u32 pkt[8] __attribute__((aligned(16)));
static desc_t dd __attribute__((aligned(16)));
#define SENT   (*(volatile u32 *)(SRAM_BASE + 0x400u))
#define SENT2  (*(volatile u32 *)(SRAM_BASE + 0x404u))
#define KEY    0x5EEDF00Du
#define TMO    2000u

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }
static void spin(u32 n) { while (n--) __asm__ volatile(""); }
static u32 err(void) { u32 s = SYSINFO_STATUS; SYSINFO_STATUS = 1; return s & 1u; }

int main(void) {
    if ((WDT_STATUS & 1u) == 0) {
        u32 a, b, i;
        CHECK(SYSINFO_STATUS == 0, 1);
        CHECK(WDT_VERSION == 0x0DC00001u, 2);
        CHECK(WDT_CTRL == 0 && WDT_LOAD == 0x00100000u && WDT_STATUS == 0 && WDT_BADFEED == 0, 3);
        SENT = 0x5E17E100u; SENT2 = 0;
        SYSINFO_SCRATCH = 0xABCD1234u;
        /* rejected writes while disarmed */
        WDT_LOAD = 8u;                     CHECK(err() == 1 && WDT_LOAD == 0x00100000u, 4);
        WDT_LOAD = 0;                      CHECK(err() == 1 && WDT_LOAD == 0x00100000u, 5);
        *(volatile u8 *)&WDT_LOAD = 100;   CHECK(err() == 1 && WDT_LOAD == 0x00100000u, 6);   /* partial strobe */
        WDT_FEED = 0x1234u;                CHECK(err() == 1 && WDT_BADFEED == 1, 7);
        a = WDT_FEED;                      CHECK(err() == 1 && a == 0, 8);                       /* WO register */
        *(volatile u32 *)(WDT_BASE + 0x40) = 1; CHECK(err() == 1, 9);                            /* undefined offset */
        WDT_FEED = KEY;                    CHECK(err() == 0 && WDT_BADFEED == 1, 10);            /* good key, disarmed: accepted, nothing to reload */
        /* disarmed: counter does not move */
        a = WDT_COUNT; spin(50); b = WDT_COUNT;  CHECK(a == b, 11);
        /* park 8 words in the NoC router: egress is held by the testbench (GPIO out[27]), so they stay buffered.
           A reset that does not reach the router would let them out afterwards; the testbench counts egress beats. */
        {
            u32 t = 0;
            GPIO_DIR = 1u << 27; GPIO_OUT = 1u << 27;
            pkt[0] = 0x00000001u; for (i = 1; i < 8; i++) pkt[i] = 0xD0000000u | i;
            dd.src = (u32)pkt; dd.dst = 0; dd.ctl = (1u << 28) | (1u << 16) | 32u; dd.next = 0;
            NOC_CTRL = 3u;
            MEM_BARRIER();
            DMA_DESC_PTR = (u32)&dd; DMA_CTRL = 1u;
            while ((DMA_STATUS & 1u) && t < 100000u) t++;
            CHECK(t < 100000u && (DMA_STATUS & 0xEu) == 2u, 22);
            spin(300);
            CHECK(NOC_WORDS_IN == 8u && NOC_PKTS_IN == 1u, 23);
        }
        /* arm */
        WDT_LOAD = TMO;                    CHECK(err() == 0 && WDT_LOAD == TMO, 12);
        WDT_CTRL = 1u;                     CHECK(WDT_CTRL == 1u, 13);
        a = WDT_COUNT;                     CHECK(a <= TMO && a > TMO - 40u, 21);                 /* arming loads LOAD */
        WDT_CTRL = 0u;                     CHECK(WDT_CTRL == 1u, 14);                            /* cannot disarm */
        WDT_LOAD = 5000u;                  CHECK(err() == 1 && WDT_LOAD == TMO, 15);             /* cannot retime */
        /* counting, feeding */
        for (i = 0; i < 12; i++) {
            u32 c0, c1, c2;
            c0 = WDT_COUNT; spin(60 + i * 20); c1 = WDT_COUNT;
            CHECK(c1 < c0 && c0 <= TMO, 16);
            WDT_FEED = KEY;
            c2 = WDT_COUNT;
            CHECK(c2 > c1 && c2 > TMO - 40u, 17);                                                /* reloaded */
        }
        /* wrong keys while armed: bus error, counted, NO reload */
        a = WDT_COUNT; WDT_FEED = KEY ^ 1u; b = WDT_COUNT;
        CHECK(err() == 1 && b < a && WDT_BADFEED == 2, 18);
        a = WDT_COUNT; WDT_FEED = 0;        b = WDT_COUNT;
        CHECK(err() == 1 && b < a && WDT_BADFEED == 3, 19);
        a = WDT_COUNT; *(volatile u16 *)&WDT_FEED = (u16)KEY; b = WDT_COUNT;
        CHECK(err() == 1 && b < a && WDT_BADFEED == 4, 20);
        /* last good feed, then stop. The testbench measures feed -> reset. */
        SENT2 = 0x600DFEEDu;
        WDT_FEED = KEY;
        for (;;) { SENT2++; spin(10); }    /* the system must not get here forever: reset arrives */
    } else {
        CHECK(SYSINFO_STATUS == 0, 30);                  /* system reset cleared the sticky bus error flag */
        CHECK(WDT_STATUS == 0x0101u, 31);                /* cause set, one watchdog reset */
        CHECK(WDT_CTRL == 0 && WDT_LOAD == 0x00100000u && WDT_BADFEED == 0, 32);   /* disarmed, defaults */
        CHECK(WDT_COUNT == 0x00100000u, 33);
        CHECK(SYSINFO_SCRATCH == 0, 34);                 /* a peripheral was reset */
        CHECK(SENT == 0x5E17E100u, 35);                  /* SRAM is not cleared by reset */
        CHECK(SENT2 >= 0x600DFEEDu, 36);                 /* run 1 reached its last feed */
        spin(100);
        CHECK(WDT_STATUS == 0x0101u, 37);
        CHECK(NOC_WORDS_IN == 0 && NOC_PKTS_IN == 0 && NOC_CTRL == 0, 39);   /* NoC adapter reset */
        CHECK(GPIO_DIR == 0 && GPIO_OUT == 0, 40);
        WDT_STATUS = 0u;                                 /* writing 0 must not clear the cause */
        CHECK(WDT_STATUS == 0x0101u, 41);                /* disarmed: no second reset */
        WDT_STATUS = 1u;
        CHECK(WDT_STATUS == 0x0100u, 38);                /* cause cleared, count stays */
        UART_BAUDDIV = 16;
        uart_puts("I7W PASS\n");
        test_pass();
    }
    return 0;
}
