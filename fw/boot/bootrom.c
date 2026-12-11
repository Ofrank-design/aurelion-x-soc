/* AURELION-X boot ROM (I6b). Single documented boot source: UART image download at 16 clocks per bit (docs/spec/boot.md).
   Image = header(64) | LMS signature(2508) | payload. The payload is only started if, in this order:
   header fields are sane and in bounds -> payload received into the image window -> SHA-256(payload) matches the header ->
   the LMS signature over the 64 byte header verifies against the ROM public key -> version >= anti-rollback counter.
   Only then: counter raised, boot record written, LOCK set, jump. Nothing in this file is secret: the ROM holds a public key. */
#include "aurelion.h"
#include "boot_crypto.h"
#include "boot_pubkey.h"

#define IMG_MAGIC      0x31585541u         /* "AUX1" little endian */
#define IMG_FORMAT     1u
#define HDR_LEN        64u
#define WIN_BASE       0x10001800u         /* image window: [WIN_BASE, WIN_END), 8 KiB. ROM statics (.bss, below) end well under WIN_BASE */
#define WIN_END        0x10003800u         /* the ROM stack lives above WIN_END */
#define RX_IDLE_POLLS  40000u              /* ~400k clocks without a byte inside an image = timeout */
#define DRAIN_POLLS    3000u               /* ~30k clocks of silence ends the drain after a failure */
#define MAX_TRIES      3u
#define WDT_BOOT_LOAD  0x01000000u         /* ~16.7M clocks. The longest stretch without a feed is one image attempt (~1.1M clocks) */
#define WDT_KEY        0x5EEDF00Du

enum { R_OK = 0, R_RXERR = 1, R_TIMEOUT = 2, R_MAGIC = 3, R_FORMAT = 4, R_RANGE = 5, R_ENTRY = 6, R_SIZE = 7,
       R_DIGEST = 8, R_SIG = 9, R_ROLLBACK = 10, R_SIGFMT = 11 };

void trap_handler(u32 c, u32 e) { (void)c; (void)e; MAILBOX = 0xB0070EE0u; for (;;) { } }

static void wdt_feed(void) { WDT_FEED = WDT_KEY; }
static void put_hex8(u32 v) { const char *h = "0123456789ABCDEF"; uart_putc(h[(v >> 4) & 15u]); uart_putc(h[v & 15u]); }

/* 0 ok, R_TIMEOUT, R_RXERR */
static u32 rx_byte(u8 *b) {
    for (u32 n = 0; n < RX_IDLE_POLLS; n++) {
        u32 st = UART_STATUS;
        if (st & 2u) {
            *b = (u8)UART_RXDATA;
            if (st & 0x14u) { UART_STATUS = 0x14u; return R_RXERR; }       /* overrun or framing error: a byte may be lost */
            return R_OK;
        }
    }
    return R_TIMEOUT;
}
static u32 recv(u8 *dst, u32 n) {
    for (u32 i = 0; i < n; i++) { u32 r = rx_byte(&dst[i]); if (r) return r; }
    return R_OK;
}
static void drain(void) {
    u32 quiet = 0;
    while (quiet < DRAIN_POLLS) {
        if (UART_STATUS & 2u) { (void)UART_RXDATA; UART_STATUS = 0x14u; quiet = 0; } else quiet++;
    }
}
static u8 hdr_buf[HDR_LEN], sig_buf[LMS_SIG_LEN], z_buf[LMS_P * 32u];   /* ROM scratch in .bss: header, signature, LM-OTS chain results */
static u32 le32(const u8 *p) { return (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24); }

static u32 boot_once(u32 *entry, u32 *version) {
    u8 *hdr = hdr_buf, *sig = sig_buf;
    u32 r = recv(hdr, HDR_LEN);
    if (r) return r;
    if (le32(hdr) != IMG_MAGIC) return R_MAGIC;
    if (le32(hdr + 4) != IMG_FORMAT || le32(hdr + 24) != LMS_SIG_LEN || le32(hdr + 28) != 0u) return R_FORMAT;
    u32 ver = le32(hdr + 8), len = le32(hdr + 12), load = le32(hdr + 16), ent = le32(hdr + 20);
    if (len == 0u || len > WIN_END - WIN_BASE) return R_SIZE;
    if ((load & 3u) || load < WIN_BASE || load > WIN_END - len) return R_RANGE;       /* overflow safe: no load+len */
    if ((ent & 3u) || ent < load || ent - load >= len) return R_ENTRY;
    r = recv(sig, LMS_SIG_LEN);
    if (r) return r;
    r = recv((u8 *)load, len);
    if (r) return r;
    u8 dig[32];
    boot_sha256((const u8 *)load, len, dig);
    u8 bad = 0;
    for (int i = 0; i < 32; i++) bad |= (u8)(dig[i] ^ hdr[32 + i]);
    if (bad) return R_DIGEST;
    r = lms_verify(boot_pubkey, hdr, HDR_LEN, sig, LMS_SIG_LEN, z_buf);
    if (r == LMS_E_FORMAT) return R_SIGFMT;
    if (r) return R_SIG;
    if (ver < BOOTCTL_ROLLBACK) return R_ROLLBACK;
    *entry = ent; *version = ver;
    return R_OK;
}

int main(void) {
    u32 tries = 0, entry = 0, ver = 0, r;
    MAILBOX = 0;
    UART_BAUDDIV = 16;
    WDT_LOAD = WDT_BOOT_LOAD;                          /* armed for the whole boot; stays armed for the image, which must feed it */
    WDT_CTRL = 1u;
    uart_puts("BOOT\n");
    for (;;) {
        wdt_feed();
        r = boot_once(&entry, &ver);
        if (r == R_OK) break;
        BOOTCTL_REASON = r;
        if (r != R_TIMEOUT) drain();
        uart_puts("FAIL "); put_hex8(r); uart_putc('\n');
        if (++tries >= MAX_TRIES) {
            uart_puts("HALT\n");
            MAILBOX = 0xB0070000u | r;                     /* terminal state: reason in the low byte */
            for (;;) wdt_feed();                           /* halted on purpose: keep the watchdog quiet so the state is stable */
        }
    }
    /* commit: counter first (monotonic), then record, then lock, then hand over */
    BOOTCTL_ROLLBACK = ver;
    BOOTCTL_IMG_VERSION = ver;
    BOOTCTL_REASON = R_OK;
    BOOTCTL_STATE = 1u;
    BOOTCTL_BOOT_CYCLES = BOOTCTL_CYCLES;
    uart_puts("OK\n");
    while (UART_STATUS & 1u) { }
    BOOTCTL_LOCK = 1u;
    wdt_feed();
    ((void (*)(void))entry)();
    for (;;) { }
}
