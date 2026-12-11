#ifndef AURELION_H
#define AURELION_H
#include "aurelion_map.h"
typedef unsigned int u32;
typedef unsigned char u8;
typedef unsigned short u16;

/* Test mailbox: first word of SRAM. */
#define MAILBOX        (*(volatile u32 *)SRAM_BASE)
#define MB_PASS        0x600D600Du
#define MB_FAIL(id)    (0xBAD00000u | (u32)(id))

/* Publish memory writes (descriptors, buffers) to hardware that reads them without the compiler knowing. */
#define MEM_BARRIER() __asm__ volatile("" ::: "memory")

static inline u32 csr_read_mip(void)   { u32 v; __asm__ volatile("csrr %0, mip" : "=r"(v)); return v; }
static inline void csr_set_mie(u32 m)  { __asm__ volatile("csrs mie, %0" :: "r"(m)); }
static inline void csr_clr_mie(u32 m)  { __asm__ volatile("csrc mie, %0" :: "r"(m)); }
static inline void csr_set_mstatus(u32 m) { __asm__ volatile("csrs mstatus, %0" :: "r"(m)); }
static inline void csr_clr_mstatus(u32 m) { __asm__ volatile("csrc mstatus, %0" :: "r"(m)); }
#define MSTATUS_MIE (1u << 3)
#define MIE_MTIE    (1u << 7)
#define MIE_MEIE    (1u << 11)

static inline void uart_putc(char c) {
    while (UART_STATUS & 1u) { }
    UART_TXDATA = (u32)(u8)c;
}
static inline void uart_puts(const char *s) { while (*s) uart_putc(*s++); }

__attribute__((noreturn)) static inline void test_pass(void) { MAILBOX = MB_PASS; for (;;) { } }
__attribute__((noreturn)) static inline void test_fail(u32 id) { MAILBOX = MB_FAIL(id); for (;;) { } }
#define CHECK(cond, id) do { if (!(cond)) test_fail(id); } while (0)

void trap_handler(u32 mcause, u32 mepc);
#endif
