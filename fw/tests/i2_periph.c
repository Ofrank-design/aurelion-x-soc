/* I2: every implemented register through the AXI4-Lite fabric, error behavior, and interrupts.
   Testbench wiring: uart_txd -> uart_rxd, gpio_in[7:4] = 0xA, gpio_in[1] = gpio_out[0]. */
#include "aurelion.h"

static volatile u32 g_tmr, g_uart, g_gpio, g_uart_byte, g_cause_t, g_cause_e, g_rearm;

void trap_handler(u32 mcause, u32 mepc) {
    (void)mepc;
    if (mcause == 0x80000007u) {
        g_tmr++;
        g_cause_t = mcause;
        if (g_rearm) { u32 t = TIMER_MTIME_LO; TIMER_CMP_HI = 0; TIMER_CMP_LO = t + 120; }
        else         { TIMER_CMP_HI = 0xFFFFFFFFu; TIMER_CMP_LO = 0xFFFFFFFFu; }
    } else if (mcause == 0x8000000Bu) {
        u32 act = IRQC_ACTIVE;
        g_cause_e = mcause;
        if (act & 1u) { g_uart_byte = UART_RXDATA & 0xFFu; g_uart++; UART_IRQ_EN = 0; }
        if (act & 2u) { GPIO_IRQ_ST = 2u; g_gpio++; }
    } else {
        test_fail(0xE0u);   /* unexpected trap */
    }
}

static void spin(u32 n) { while (n--) __asm__ volatile(""); }

int main(void) {
    u32 i, a, b;
    UART_BAUDDIV = 16;   /* fast simulation baud */

    /* 1: sysinfo */
    CHECK(SYSINFO_ID == 0xA0E10001u, 1);
    CHECK(SYSINFO_VERSION == 0x00000700u, 2);

    /* 2: scratch with byte strobes */
    SYSINFO_SCRATCH = 0xA5A5A5A5u;  CHECK(SYSINFO_SCRATCH == 0xA5A5A5A5u, 3);
    *(volatile u8 *)(SYSINFO_BASE + 0x08) = 0x11;   CHECK(SYSINFO_SCRATCH == 0xA5A5A511u, 4);
    *(volatile u16 *)(SYSINFO_BASE + 0x0A) = 0x2233; CHECK(SYSINFO_SCRATCH == 0x2233A511u, 5);
    SYSINFO_SCRATCH = 0;

    /* 3: GPIO */
    GPIO_DIR = 0x0Fu;  CHECK(GPIO_DIR == 0x0Fu, 6);
    GPIO_OUT = 0x5u;   CHECK(GPIO_OUT == 0x5u, 7);
    GPIO_SET = 0x2u;   CHECK(GPIO_OUT == 0x7u, 8);
    GPIO_CLR = 0x1u;   CHECK(GPIO_OUT == 0x6u, 9);
    spin(10);
    CHECK((GPIO_IN & 0xF0u) == 0xA0u, 10);
    CHECK(((GPIO_IN >> 1) & 1u) == ((GPIO_OUT >> 0) & 1u), 11);   /* pin1 follows OUT0 via tb loopback */
    GPIO_DIR = 0; GPIO_OUT = 0;

    /* 4: timer */
    a = TIMER_MTIME_LO; spin(20); b = TIMER_MTIME_LO;  CHECK(b > a, 12);
    TIMER_CTRL = 0; a = TIMER_MTIME_LO; spin(20); b = TIMER_MTIME_LO; CHECK(a == b, 13);
    TIMER_CTRL = 1;
    TIMER_MTIME_HI = 0x12u; CHECK(TIMER_MTIME_HI == 0x12u, 14); TIMER_MTIME_HI = 0;
    CHECK(TIMER_CMP_HI == 0xFFFFFFFFu && TIMER_CMP_LO == 0xFFFFFFFFu, 15);
    CHECK(IRQC_RAW == 0, 16);

    /* 5: error behavior */
    SYSINFO_STATUS = 1;  CHECK(SYSINFO_STATUS == 0, 17);
    CHECK(*(volatile u32 *)(PROBE_BASE_RESERVED) == 0, 18);                    /* unmapped read returns 0 */
    CHECK(SYSINFO_STATUS == 1 && SYSINFO_ERR_ADDR == PROBE_BASE_RESERVED, 19);
    *(volatile u32 *)(PROBE_BASE_RESERVED + 4) = 0x1234;                      /* second error: first address is kept */
    CHECK(SYSINFO_ERR_ADDR == PROBE_BASE_RESERVED, 20);
    SYSINFO_STATUS = 1;  CHECK(SYSINFO_STATUS == 0, 21);
    GPIO_IN = 0xFFFFFFFFu;                                                  /* write to read-only reg: SLVERR */
    CHECK(SYSINFO_STATUS == 1 && SYSINFO_ERR_ADDR == (GPIO_BASE + 8), 22);
    SYSINFO_STATUS = 1;
    CHECK(*(volatile u32 *)0x20000000u == 0, 23);                           /* local unmapped read */
    CHECK(SYSINFO_STATUS == 1 && SYSINFO_ERR_ADDR == 0x20000000u, 24);
    SYSINFO_STATUS = 1;
    a = *(volatile u32 *)0x100u;
    *(volatile u32 *)0x100u = ~a;                                           /* ROM is read-only */
    CHECK(*(volatile u32 *)0x100u == a, 25);
    CHECK(SYSINFO_STATUS == 1 && SYSINFO_ERR_ADDR == 0x100u, 26);
    SYSINFO_STATUS = 1;
    (void)UART_STATUS;   /* a legal read must not log an error */
    CHECK(SYSINFO_STATUS == 0, 27);

    /* 6: UART loopback by polling */
    UART_TXDATA = 0x55;
    for (i = 0; i < 20000 && !(UART_STATUS & 2u); i++) { }
    CHECK(UART_STATUS & 2u, 28);
    CHECK(UART_RXDATA == 0x55u, 29);
    CHECK(!(UART_STATUS & 2u), 30);
    UART_TXDATA = 0xA3;
    for (i = 0; i < 20000 && !(UART_STATUS & 2u); i++) { }
    CHECK(UART_RXDATA == 0xA3u, 31);
    UART_TXDATA = 0x01; UART_TXDATA = 0x02;                                  /* second write while busy is dropped */
    CHECK(UART_STATUS & 8u, 32);
    UART_STATUS = 8u;  CHECK(!(UART_STATUS & 8u), 33);
    for (i = 0; i < 20000 && !(UART_STATUS & 2u); i++) { }
    CHECK(UART_RXDATA == 0x01u, 34);
    spin(400);
    CHECK(!(UART_STATUS & 3u), 35);                                          /* nothing else arrived, TX idle */

    /* 7a: timer interrupt (MTIP direct) */
    g_rearm = 0;
    TIMER_CMP_HI = 0; TIMER_CMP_LO = TIMER_MTIME_LO + 300;
    csr_set_mie(MIE_MTIE); csr_set_mstatus(MSTATUS_MIE);
    for (i = 0; i < 20000 && !g_tmr; i++) { }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MTIE);
    CHECK(g_tmr == 1 && g_cause_t == 0x80000007u, 36);

    /* 7b: UART receive interrupt through the interrupt controller (MEIP) */
    IRQC_ENABLE = 1;  UART_IRQ_EN = 1;
    csr_set_mie(MIE_MEIE); csr_set_mstatus(MSTATUS_MIE);
    UART_TXDATA = 0x3C;
    for (i = 0; i < 20000 && !g_uart; i++) { }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MEIE);
    CHECK(g_uart == 1 && g_uart_byte == 0x3Cu && g_cause_e == 0x8000000Bu, 37);
    IRQC_ENABLE = 0;

    /* 7c: GPIO rising-edge interrupt (OUT0 -> pin1 loopback) */
    GPIO_OUT = 0; GPIO_DIR = 1; GPIO_IRQ_ST = 0xFFFFFFFFu; GPIO_IRQ_EN = 2u; IRQC_ENABLE = 2u;
    csr_set_mie(MIE_MEIE); csr_set_mstatus(MSTATUS_MIE);
    GPIO_SET = 1u;
    for (i = 0; i < 20000 && !g_gpio; i++) { }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MEIE);
    CHECK(g_gpio == 1 && GPIO_IRQ_ST == 0, 38);
    IRQC_ENABLE = 0; GPIO_IRQ_EN = 0; GPIO_DIR = 0; GPIO_OUT = 0;

    /* 7d: periodic timer interrupts while the main loop does bus traffic. Nothing may be lost or repeated. */
    g_rearm = 1; g_tmr = 0;
    u32 w0 = SYSINFO_SCR_WRITES, r0 = SYSINFO_SCR_READS;
    TIMER_CMP_HI = 0; TIMER_CMP_LO = TIMER_MTIME_LO + 120;
    csr_set_mie(MIE_MTIE); csr_set_mstatus(MSTATUS_MIE);
    for (i = 1; i <= 300; i++) {
        SYSINFO_SCRATCH = i;
        CHECK(SYSINFO_SCRATCH == i, 39);
        GPIO_OUT = i ^ 0x55u;
        CHECK(GPIO_OUT == (i ^ 0x55u), 40);
    }
    csr_clr_mstatus(MSTATUS_MIE); csr_clr_mie(MIE_MTIE);
    TIMER_CMP_HI = 0xFFFFFFFFu; TIMER_CMP_LO = 0xFFFFFFFFu;
    CHECK(g_tmr >= 5, 41);
    CHECK(SYSINFO_SCR_WRITES - w0 == 300u, 43);   /* every store happened exactly once despite interrupts */
    CHECK(SYSINFO_SCR_READS - r0 == 300u, 44);
    CHECK(SYSINFO_STATUS == 0, 42);   /* no bus error occurred along the way */

    uart_puts("I2 PASS\n");
    for (i = 0; i < 4000 && (UART_STATUS & 1u); i++) { }
    test_pass();
}
