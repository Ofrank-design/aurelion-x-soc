/* Register level driver for the AES-GCM peripheral (docs/spec/crypto.md), shared by the system demo and the random regression.
   Polling only. Needs aurelion.h (register map, CHECK) included first. Outputs go to the global buffers cout (data blocks) and ivu (IV used). */
#ifndef AES_DRV_H
#define AES_DRV_H
#define ST_BUSY 1u
#define ST_DONE 2u
#define ST_AFAIL 4u
#define ST_KEYV 8u
#define ST_INRDY 0x10u
#define ST_AVAIL 0x40u
#define ST_ERR 0x80u

static u32 cout[16], ivu[3];
static int wait_bit(u32 m) { u32 t = 0; while (!(CRYPTO_STATUS & m) && t < 200000u) t++; return t < 200000u; }
static u32 aes_op(int dec, u32 alen, u32 dlen, const u32 *aad, const u32 *din, const u32 *iv, const u32 *tag) {
    u32 i, k = 0, nba = (alen + 15) / 16, nbd = (dlen + 15) / 16;
    CRYPTO_AAD_LEN = alen; CRYPTO_DATA_LEN = dlen;
    if (dec) {
        CRYPTO_IV_IN0 = iv[0]; CRYPTO_IV_IN1 = iv[1]; CRYPTO_IV_IN2 = iv[2];
        CRYPTO_TAG_IN0 = tag[0]; CRYPTO_TAG_IN1 = tag[1]; CRYPTO_TAG_IN2 = tag[2]; CRYPTO_TAG_IN3 = tag[3];
    }
    CRYPTO_CTRL = dec ? 3u : 1u;
    for (i = 0; i < nba + nbd; i++) {
        const u32 *w = i < nba ? &aad[4 * i] : &din[4 * (i - nba)];
        CHECK(wait_bit(ST_INRDY), 92);
        CRYPTO_DIN0 = w[0]; CRYPTO_DIN1 = w[1]; CRYPTO_DIN2 = w[2]; CRYPTO_DIN3 = w[3];
    }
    CHECK(wait_bit(ST_DONE), 93);
    while (CRYPTO_STATUS & ST_AVAIL) {
        cout[4 * k] = CRYPTO_DOUT0; cout[4 * k + 1] = CRYPTO_DOUT1; cout[4 * k + 2] = CRYPTO_DOUT2; cout[4 * k + 3] = CRYPTO_DOUT3; k++;
    }
    ivu[0] = CRYPTO_IV_USED0; ivu[1] = CRYPTO_IV_USED1; ivu[2] = CRYPTO_IV_USED2;
    return CRYPTO_STATUS;
}

#endif
