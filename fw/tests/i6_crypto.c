/* I6a: AES-128-GCM peripheral, firmware known-answer test. Vectors come from OpenSSL (scripts/gen_crypto_vectors.py,
   fw/include/crypto_vectors.h), not from the VHDL repo. For every case: encrypt with the hardware nonce (the IV must equal
   fixed:counter), decrypt, then decrypt with one flipped ciphertext bit and with a flipped tag bit (must fail closed:
   no plaintext, bus error on DOUT, buffer wiped). Finally ZEROIZE and check the key is gone. */
#include "aurelion.h"
#include "crypto_vectors.h"

#define ST_BUSY 1u
#define ST_DONE 2u
#define ST_AFAIL 4u
#define ST_KEYV 8u
#define ST_INRDY 0x10u
#define ST_AVAIL 0x40u
#define ST_ERR 0x80u

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }

static u32 out[16];
static u32 tagout[4];
static u32 ivused[3];

static void zeroize(void) {
    u32 t = 0;
    CRYPTO_CTRL = 4u;
    while ((CRYPTO_STATUS & (ST_BUSY | 0x1000u)) && t < 100000u) t++;
    CHECK(t < 100000u, 90);
}
static void load_key(void) {
    zeroize();
    CRYPTO_IV_FIXED = cv_fixed;
    CRYPTO_KEY0 = cv_key[0]; CRYPTO_KEY1 = cv_key[1]; CRYPTO_KEY2 = cv_key[2]; CRYPTO_KEY3 = cv_key[3];
    CHECK(CRYPTO_STATUS & ST_KEYV, 91);
}
static void put_block(const u32 *w) { CRYPTO_DIN0 = w[0]; CRYPTO_DIN1 = w[1]; CRYPTO_DIN2 = w[2]; CRYPTO_DIN3 = w[3]; }
static int wait_bit(u32 m) { u32 t = 0; while (!(CRYPTO_STATUS & m) && t < 200000u) t++; return t < 200000u; }

/* returns STATUS at the end; out[]/tagout[] hold the results */
static u32 op(int dec, u32 alen, u32 dlen, const u32 *aad, const u32 *din, const u32 *iv, const u32 *tag, u32 *nout) {
    u32 i, k = 0, nba = (alen + 15) / 16, nbd = (dlen + 15) / 16;
    CRYPTO_AAD_LEN = alen; CRYPTO_DATA_LEN = dlen;
    if (dec) {
        CRYPTO_IV_IN0 = iv[0]; CRYPTO_IV_IN1 = iv[1]; CRYPTO_IV_IN2 = iv[2];
        CRYPTO_TAG_IN0 = tag[0]; CRYPTO_TAG_IN1 = tag[1]; CRYPTO_TAG_IN2 = tag[2]; CRYPTO_TAG_IN3 = tag[3];
    }
    CRYPTO_CTRL = dec ? 3u : 1u;
    for (i = 0; i < nba + nbd; i++) {
        CHECK(wait_bit(ST_INRDY), 92);
        put_block(i < nba ? &aad[4 * i] : &din[4 * (i - nba)]);
    }
    CHECK(wait_bit(ST_DONE), 93);
    *nout = 0;
    while (CRYPTO_STATUS & ST_AVAIL) {
        out[4 * k] = CRYPTO_DOUT0; out[4 * k + 1] = CRYPTO_DOUT1; out[4 * k + 2] = CRYPTO_DOUT2; out[4 * k + 3] = CRYPTO_DOUT3;
        k++;
    }
    *nout = k;
    tagout[0] = CRYPTO_TAG_OUT0; tagout[1] = CRYPTO_TAG_OUT1; tagout[2] = CRYPTO_TAG_OUT2; tagout[3] = CRYPTO_TAG_OUT3;
    ivused[0] = CRYPTO_IV_USED0; ivused[1] = CRYPTO_IV_USED1; ivused[2] = CRYPTO_IV_USED2;
    return CRYPTO_STATUS;
}

int main(void) {
    u32 n, i, k, nb, st, ctr0;
    u32 bad[16], badtag[4];
    UART_BAUDDIV = 16;
    CHECK(CRYPTO_VERSION == 0xC0DE0001u, 1);
    CHECK((CRYPTO_STATUS & (ST_BUSY | ST_KEYV | ST_ERR)) == 0, 2);
    CHECK(CRYPTO_KEY0 == 0 && SYSINFO_STATUS == 1u, 3);          /* key words cannot be read: bus error logged */
    SYSINFO_STATUS = 1;
    ctr0 = CRYPTO_NONCE_CTR;
    load_key();
    for (n = 0; n < CV_N; n++) {
        u32 alen = cv_len[n][0], dlen = cv_len[n][1];
        nb = (dlen + 15) / 16;
        st = op(0, alen, dlen, cv_aad[n], cv_pt[n], 0, 0, &k);
        CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE, 10);
        CHECK(k == nb, 11);
        for (i = 0; i < 3; i++) CHECK(ivused[i] == cv_iv[n][i], 12);          /* hardware IV = fixed : counter */
        for (i = 0; i < 4 * nb; i++) CHECK(out[i] == cv_ct[n][i], 13);
        for (i = 0; i < 4; i++) CHECK(tagout[i] == cv_tag[n][i], 14);
        CHECK(CRYPTO_NONCE_CTR == ctr0 + n + 1, 15);
        /* decrypt the vector back */
        st = op(1, alen, dlen, cv_aad[n], cv_ct[n], cv_iv[n], cv_tag[n], &k);
        CHECK((st & (ST_DONE | ST_AFAIL | ST_ERR)) == ST_DONE && k == nb, 16);
        for (i = 0; i < 4 * nb; i++) CHECK(out[i] == cv_pt[n][i], 17);
        CHECK(tagout[0] == 0 && tagout[3] == 0, 18);                        /* decrypt never shows a tag */
        /* tamper: flip one tag bit, and one ciphertext bit when there is data */
        for (i = 0; i < 4; i++) badtag[i] = cv_tag[n][i];
        badtag[n & 3u] ^= 1u << (n & 31u);
        st = op(1, alen, dlen, cv_aad[n], cv_ct[n], cv_iv[n], badtag, &k);
        CHECK((st & (ST_DONE | ST_AFAIL)) == (ST_DONE | ST_AFAIL) && k == 0 && !(st & ST_AVAIL), 20);
        CHECK(CRYPTO_DOUT0 == 0 && SYSINFO_STATUS == 1u, 21);              /* no plaintext, bus error */
        SYSINFO_STATUS = 1;
        CHECK(tagout[0] == 0 && tagout[1] == 0 && tagout[2] == 0 && tagout[3] == 0, 22);
        if (dlen) {
            for (i = 0; i < 16; i++) bad[i] = cv_ct[n][i];
            bad[0] ^= 0x00010000u;
            st = op(1, alen, dlen, cv_aad[n], bad, cv_iv[n], cv_tag[n], &k);
            CHECK((st & (ST_DONE | ST_AFAIL)) == (ST_DONE | ST_AFAIL) && k == 0, 23);
            CHECK(CRYPTO_DOUT0 == 0, 24); SYSINFO_STATUS = 1;
        }
        CRYPTO_CTRL = 8u;                                                   /* CLEAR */
    }
    /* policy visible from software: a key cannot be replaced without ZEROIZE */
    CRYPTO_KEY0 = 0xFFFFFFFFu;
    CHECK((CRYPTO_STATUS & ST_ERR) && ((CRYPTO_STATUS >> 8) & 0xFu) == 5u && SYSINFO_STATUS == 1u, 30);
    SYSINFO_STATUS = 1; CRYPTO_CTRL = 8u;
    zeroize();
    CHECK(!(CRYPTO_STATUS & (ST_KEYV | ST_BUSY | ST_DONE)), 31);
    CRYPTO_DATA_LEN = 16; CRYPTO_CTRL = 1u;                                  /* no key: refused, nothing consumed */
    CHECK((CRYPTO_STATUS & ST_ERR) && ((CRYPTO_STATUS >> 8) & 0xFu) == 2u && !(CRYPTO_STATUS & ST_BUSY), 32);
    CHECK(CRYPTO_NONCE_CTR == ctr0 + CV_N, 33);                              /* zeroize does not rewind the counter */
    uart_puts("I6 PASS\n");
    test_pass();
}
