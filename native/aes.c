/* AES-256 with the IGE mode MTProto encrypts with and the CTR mode its obfuscated transport uses.
 * Linked only into the Spinel build (lib/telethon/crypto/native.rb); CRuby uses openssl instead, and
 * test/crypto_test.rb checks under `spin test` that both give the same bytes. */
#include <stdint.h>
#include <string.h>

static const uint8_t SBOX[256] = {
  0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
  0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
  0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
  0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
  0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
  0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
  0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
  0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
  0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
  0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
  0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
  0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
  0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
  0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
  0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
  0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16};

static uint8_t INV[256];
static int inv_ready = 0;

static void make_inv(void) {
  if (inv_ready) return;
  for (int i = 0; i < 256; i++) INV[SBOX[i]] = (uint8_t)i;
  inv_ready = 1;
}

static uint8_t xt(uint8_t x) { return (uint8_t)((x << 1) ^ ((x >> 7) * 0x1b)); }

static uint8_t mul(uint8_t a, uint8_t b) {
  uint8_t r = 0;
  while (b) { if (b & 1) r ^= a; a = xt(a); b >>= 1; }
  return r;
}

/* 15 round keys of 16 bytes. */
static void expand(const uint8_t *key, uint8_t *w) {
  static const uint8_t rcon[8] = {0x01,0x02,0x04,0x08,0x10,0x20,0x40,0x80};
  memcpy(w, key, 32);
  for (int i = 8; i < 60; i++) {
    uint8_t t[4];
    memcpy(t, w + 4 * (i - 1), 4);
    if (i % 8 == 0) {
      uint8_t u = t[0];
      t[0] = SBOX[t[1]] ^ rcon[i / 8 - 1]; t[1] = SBOX[t[2]]; t[2] = SBOX[t[3]]; t[3] = SBOX[u];
    } else if (i % 8 == 4) {
      for (int j = 0; j < 4; j++) t[j] = SBOX[t[j]];
    }
    for (int j = 0; j < 4; j++) w[4 * i + j] = w[4 * (i - 8) + j] ^ t[j];
  }
}

static void enc_block(const uint8_t *w, const uint8_t *in, uint8_t *out) {
  uint8_t s[16], t[16];
  for (int i = 0; i < 16; i++) s[i] = in[i] ^ w[i];
  for (int r = 1; r <= 14; r++) {
    for (int i = 0; i < 16; i++) s[i] = SBOX[s[i]];
    for (int c = 0; c < 4; c++) for (int row = 0; row < 4; row++) t[4 * c + row] = s[4 * ((c + row) % 4) + row];
    if (r != 14) {
      for (int c = 0; c < 4; c++) {
        uint8_t *a = t + 4 * c, a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3];
        s[4*c+0] = xt(a0) ^ (xt(a1) ^ a1) ^ a2 ^ a3;
        s[4*c+1] = a0 ^ xt(a1) ^ (xt(a2) ^ a2) ^ a3;
        s[4*c+2] = a0 ^ a1 ^ xt(a2) ^ (xt(a3) ^ a3);
        s[4*c+3] = (xt(a0) ^ a0) ^ a1 ^ a2 ^ xt(a3);
      }
    } else {
      memcpy(s, t, 16);
    }
    for (int i = 0; i < 16; i++) s[i] ^= w[16 * r + i];
  }
  memcpy(out, s, 16);
}

static void dec_block(const uint8_t *w, const uint8_t *in, uint8_t *out) {
  uint8_t s[16], t[16];
  make_inv();
  for (int i = 0; i < 16; i++) s[i] = in[i] ^ w[16 * 14 + i];
  for (int r = 13; r >= 0; r--) {
    for (int c = 0; c < 4; c++) for (int row = 0; row < 4; row++) t[4 * ((c + row) % 4) + row] = s[4 * c + row];
    for (int i = 0; i < 16; i++) s[i] = INV[t[i]] ^ w[16 * r + i];
    if (r != 0) {
      for (int c = 0; c < 4; c++) {
        uint8_t *a = s + 4 * c, a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3];
        a[0] = mul(a0,14) ^ mul(a1,11) ^ mul(a2,13) ^ mul(a3,9);
        a[1] = mul(a0,9) ^ mul(a1,14) ^ mul(a2,11) ^ mul(a3,13);
        a[2] = mul(a0,13) ^ mul(a1,9) ^ mul(a2,14) ^ mul(a3,11);
        a[3] = mul(a0,11) ^ mul(a1,13) ^ mul(a2,9) ^ mul(a3,14);
      }
    }
  }
  memcpy(out, s, 16);
}

/* iv is 32 bytes: the previous ciphertext block, then the previous plaintext block. n % 16 == 0. */
long tn_aes_ige(uint8_t *out, const uint8_t *in, long n, const uint8_t *key, const uint8_t *iv, long encrypt) {
  uint8_t w[240], c_prev[16], p_prev[16], x[16], y[16];
  expand(key, w);
  memcpy(c_prev, iv, 16);
  memcpy(p_prev, iv + 16, 16);
  for (long off = 0; off < n; off += 16) {
    const uint8_t *blk = in + off;
    if (encrypt) {
      for (int i = 0; i < 16; i++) x[i] = blk[i] ^ c_prev[i];
      enc_block(w, x, y);
      for (int i = 0; i < 16; i++) y[i] ^= p_prev[i];
      memcpy(p_prev, blk, 16);
      memcpy(c_prev, y, 16);
    } else {
      for (int i = 0; i < 16; i++) x[i] = blk[i] ^ p_prev[i];
      dec_block(w, x, y);
      for (int i = 0; i < 16; i++) y[i] ^= c_prev[i];
      memcpy(c_prev, blk, 16);
      memcpy(p_prev, y, 16);
    }
    memcpy(out + off, y, 16);
  }
  return n;
}

/* state is 33 bytes the caller keeps between calls: the 16-byte big-endian counter, the keystream block
 * it last produced, and how many of that block are used (16, none left, on the first call). */
long tn_aes_ctr(uint8_t *out, const uint8_t *in, long n, const uint8_t *key, uint8_t *state) {
  uint8_t w[240];
  uint8_t *ctr = state, *ks = state + 16;
  long used = state[32];
  expand(key, w);
  for (long i = 0; i < n; i++) {
    if (used >= 16) {
      enc_block(w, ctr, ks);
      for (int j = 15; j >= 0; j--) if (++ctr[j]) break;
      used = 0;
    }
    out[i] = in[i] ^ ks[used++];
  }
  state[32] = (uint8_t)used;
  return n;
}

/* One block with a raw key, for the tests' FIPS-197 vector. */
long tn_aes_block(uint8_t *out, const uint8_t *in, const uint8_t *key) {
  uint8_t w[240];
  expand(key, w);
  enc_block(w, in, out);
  return 16;
}
