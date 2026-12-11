/* SHA-256 through the hardware block, and LMS (RFC 8554) signature verification with the fixed parameter set
   LMS_SHA256_M32_H10 (typecode 6) + LMOTS_SHA256_N32_W4 (typecode 3). Any other typecode is rejected: no algorithm agility.
   Public API:  boot_sha256(msg, len, out)  and  lms_verify(pub56, msg, msglen, sig, siglen)  (0 = valid, nonzero = reason). */
#ifndef BOOT_CRYPTO_H
#define BOOT_CRYPTO_H
#include "aurelion.h"

#define LMS_PUB_LEN   56u
#define LMS_P         67u
#define LMS_H         10u
#define LMS_SIG_LEN   (4u + 4u + 32u + LMS_P * 32u + 4u + LMS_H * 32u)   /* 2508 */
#define LMS_OK        0u
#define LMS_E_FORMAT  1u    /* wrong length, typecode or leaf index */
#define LMS_E_BAD     2u    /* signature does not verify */

static inline u32 be32(const u8 *p) { return ((u32)p[0] << 24) | ((u32)p[1] << 16) | ((u32)p[2] << 8) | p[3]; }
static inline void put_be32(u8 *p, u32 v) { p[0] = (u8)(v >> 24); p[1] = (u8)(v >> 16); p[2] = (u8)(v >> 8); p[3] = (u8)v; }

static inline void sha_block(const u8 *b, int first) {
    volatile u32 *w = &SHA256_BLOCK0;
    for (int i = 0; i < 16; i++) w[i] = be32(b + 4 * i);
    SHA256_CTRL = first ? 3u : 1u;
    while (SHA256_STATUS & 1u) { }
}
static inline void sha_digest(u8 *out) {
    volatile u32 *d = &SHA256_DIGEST0;
    for (int i = 0; i < 8; i++) put_be32(out + 4 * i, d[i]);
}

typedef struct { u8 buf[64]; u32 n; u32 total; int first; } sha_t;
static inline void sha_init(sha_t *s) { s->n = 0; s->total = 0; s->first = 1; }
static inline void sha_update(sha_t *s, const u8 *m, u32 len) {
    s->total += len;
    while (len) {
        u32 k = 64u - s->n; if (k > len) k = len;
        for (u32 i = 0; i < k; i++) s->buf[s->n + i] = m[i];
        s->n += k; m += k; len -= k;
        if (s->n == 64u) { sha_block(s->buf, s->first); s->first = 0; s->n = 0; }
    }
}
static inline void sha_final(sha_t *s, u8 *out) {
    u32 bits_hi = s->total >> 29, bits_lo = s->total << 3;
    s->buf[s->n++] = 0x80;
    if (s->n > 56u) {
        while (s->n < 64u) s->buf[s->n++] = 0;
        sha_block(s->buf, s->first); s->first = 0; s->n = 0;
    }
    while (s->n < 56u) s->buf[s->n++] = 0;
    put_be32(s->buf + 56, bits_hi); put_be32(s->buf + 60, bits_lo);
    sha_block(s->buf, s->first);
    sha_digest(out);
}
static inline void boot_sha256(const u8 *m, u32 len, u8 *out) { sha_t s; sha_init(&s); sha_update(&s, m, len); sha_final(&s, out); }

/* one hash of exactly 55 bytes  I(16) | q(4) | i(2) | j(1) | z(32)  -> one block */
static inline void lm_chain(const u8 *I, const u8 *q4, u32 i, u32 j, const u8 *zin, u8 *zout) {
    u8 b[64];
    for (int k = 0; k < 16; k++) b[k] = I[k];
    for (int k = 0; k < 4; k++) b[16 + k] = q4[k];
    b[20] = (u8)(i >> 8); b[21] = (u8)i; b[22] = (u8)j;
    for (int k = 0; k < 32; k++) b[23 + k] = zin[k];
    b[55] = 0x80; for (int k = 56; k < 62; k++) b[k] = 0; b[62] = 0x01; b[63] = 0xB8;   /* 440 bits */
    sha_block(b, 1);
    sha_digest(zout);
}

/* returns LMS_OK, LMS_E_FORMAT or LMS_E_BAD */
/* zbuf: caller scratch of LMS_P*32 bytes. The SHA block has ONE hash context, so the 67 chain results are collected first and hashed
   afterwards; interleaving chain hashes with the streaming Kc hash would corrupt it. */
static u32 lms_verify(const u8 *pub, const u8 *msg, u32 msglen, const u8 *sig, u32 siglen, u8 *zbuf) {
    const u8 *I = pub + 8, *K = pub + 24;
    if (be32(pub) != 6u || be32(pub + 4) != 3u) return LMS_E_FORMAT;          /* LMS_SHA256_M32_H10, LMOTS_SHA256_N32_W4 */
    if (siglen != LMS_SIG_LEN) return LMS_E_FORMAT;
    u32 q = be32(sig);
    if (q >= (1u << LMS_H)) return LMS_E_FORMAT;
    if (be32(sig + 4) != 3u) return LMS_E_FORMAT;
    const u8 *C = sig + 8, *y = sig + 40;
    const u8 *lt = y + LMS_P * 32u;
    if (be32(lt) != 6u) return LMS_E_FORMAT;
    const u8 *path = lt + 4;
    u8 q4[4]; put_be32(q4, q);
    /* Q = H(I | q | 0x8181 | C | msg) */
    u8 Q[32 + 2];
    { sha_t s; u8 t[2] = {0x81, 0x81}; sha_init(&s); sha_update(&s, I, 16); sha_update(&s, q4, 4); sha_update(&s, t, 2);
      sha_update(&s, C, 32); sha_update(&s, msg, msglen); sha_final(&s, Q); }
    u32 sum = 0;
    for (u32 i = 0; i < 64; i++) sum += 15u - ((i & 1u) ? (Q[i >> 1] & 0xFu) : (Q[i >> 1] >> 4));
    sum <<= 4; Q[32] = (u8)(sum >> 8); Q[33] = (u8)sum;
    /* key candidate Kc = H(I | q | 0x8080 | z_0 ... z_66) */
    for (u32 i = 0; i < LMS_P; i++) {
        u32 a = (i & 1u) ? (Q[i >> 1] & 0xFu) : (Q[i >> 1] >> 4);
        u8 *z = zbuf + 32u * i;
        for (int k = 0; k < 32; k++) z[k] = y[i * 32 + k];
        for (u32 j = a; j < 15u; j++) lm_chain(I, q4, i, j, z, z);
    }
    sha_t kc; u8 t80[2] = {0x80, 0x80};
    sha_init(&kc); sha_update(&kc, I, 16); sha_update(&kc, q4, 4); sha_update(&kc, t80, 2);
    sha_update(&kc, zbuf, LMS_P * 32u);
    u8 Kc[32]; sha_final(&kc, Kc);
    /* Merkle path */
    u32 node = (1u << LMS_H) + q; u8 tmp[32];
    { sha_t s; u8 t[2] = {0x82, 0x82}, n4[4]; put_be32(n4, node);
      sha_init(&s); sha_update(&s, I, 16); sha_update(&s, n4, 4); sha_update(&s, t, 2); sha_update(&s, Kc, 32); sha_final(&s, tmp); }
    for (u32 i = 0; i < LMS_H; i++) {
        sha_t s; u8 t[2] = {0x83, 0x83}, n4[4]; put_be32(n4, node >> 1);
        sha_init(&s); sha_update(&s, I, 16); sha_update(&s, n4, 4); sha_update(&s, t, 2);
        if (node & 1u) { sha_update(&s, path + 32 * i, 32); sha_update(&s, tmp, 32); }
        else           { sha_update(&s, tmp, 32); sha_update(&s, path + 32 * i, 32); }
        sha_final(&s, tmp);
        node >>= 1;
    }
    u8 diff = 0;
    for (int k = 0; k < 32; k++) diff |= (u8)(tmp[k] ^ K[k]);
        return diff ? LMS_E_BAD : LMS_OK;
}
#endif
