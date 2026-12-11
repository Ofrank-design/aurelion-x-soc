/* I6b: SHA-256 driver and LMS verifier (fw/include/boot_crypto.h) on the SoC, against a signature made by the independent
   pyhsslms signer (fw/include/lms_vectors.h). The valid signature must verify; every mutation must be refused, including each
   of the checked fields. The verify time is stored in BOOTCTL_BOOT_CYCLES for the testbench to report. */
#include "aurelion.h"
#include "boot_crypto.h"
#include "boot_pubkey.h"
#include "lms_vectors.h"

void trap_handler(u32 c, u32 e) { (void)c; (void)e; test_fail(0xE0u); }

static u8 sig[LMS_SIG_LEN], msg[64], pub[LMS_PUB_LEN], zb[LMS_P * 32u];
static void reload(void) {
    for (u32 i = 0; i < LMS_SIG_LEN; i++) sig[i] = lms_sig[i];
    for (u32 i = 0; i < 64; i++) msg[i] = lms_msg[i];
    for (u32 i = 0; i < LMS_PUB_LEN; i++) pub[i] = boot_pubkey[i];
}
/* positions inside the signature: q (0..3), ots type (4..7), C (8..39), y[0] (40), y[66], lms type, path[0], path[9] */
#define OFF_YLAST (40u + 66u * 32u)
#define OFF_LT    (40u + LMS_P * 32u)
#define OFF_PATH  (OFF_LT + 4u)

int main(void) {
    static const u8 abc_digest[32] = {0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
                                      0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad};
    u8 d[32]; u32 t0, t1;
    UART_BAUDDIV = 16;
    boot_sha256((const u8 *)"abc", 3, d);
    for (int i = 0; i < 32; i++) CHECK(d[i] == abc_digest[i], 1);
    reload();
    t0 = BOOTCTL_CYCLES;
    CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) == LMS_OK, 3);
    t1 = BOOTCTL_CYCLES;
    BOOTCTL_BOOT_CYCLES = t1 - t0;
    /* mutations: each must fail. (id = 0x10 + index) */
    static const u16 pos[] = {0, 3, 4, 8, 39, 40, 40 + 7 * 32 + 5, OFF_YLAST + 31, OFF_LT + 3, OFF_PATH, OFF_PATH + 9 * 32 + 31};
    for (u32 k = 0; k < sizeof(pos) / sizeof(pos[0]); k++) {
        reload(); sig[pos[k]] ^= 0x01u;
        CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x10 + k);
    }
    reload(); msg[0] ^= 0x80u;  CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x30);
    reload(); msg[63] ^= 0x01u; CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x31);
    reload(); CHECK(lms_verify(pub, msg, 63, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x32);                 /* shorter message */
    reload(); pub[24] ^= 0x01u; CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x33); /* wrong root */
    reload(); pub[10] ^= 0x01u; CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) != LMS_OK, 0x34); /* wrong I */
    reload(); pub[3] ^= 0x01u;  CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) == LMS_E_FORMAT, 0x35); /* other typecode refused */
    reload(); CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN - 1, zb) == LMS_E_FORMAT, 0x36);       /* wrong length */
    reload(); sig[2] = 0x04u;   CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) == LMS_E_FORMAT, 0x37); /* q >= 2^H */
    reload(); CHECK(lms_verify(pub, msg, 64, sig, LMS_SIG_LEN, zb) == LMS_OK, 0x40);                 /* still fine afterwards */
    uart_puts("LMS PASS\n");
    test_pass();
}
