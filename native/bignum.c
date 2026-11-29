/* Unsigned big integers as big-endian byte strings, for DH, RSA and SRP. A Spinel build through `spin`
 * has fixed-width Integers (no --int-overflow=promote), so lib/telethon/crypto/num.rb does this math
 * here; CRuby uses its own Integer. Limbs are 32-bit, least significant first. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint32_t *d; long n; } bn;

static bn from_be(const uint8_t *p, long len) {
  bn r; r.n = (len + 3) / 4; if (r.n == 0) r.n = 1;
  r.d = calloc((size_t)r.n, 4);
  for (long i = 0; i < len; i++) r.d[i / 4] |= (uint32_t)p[len - 1 - i] << (8 * (i % 4));
  return r;
}

/* Writes exactly len bytes, the low end of the value. */
static void to_be(bn a, uint8_t *out, long len) {
  for (long i = 0; i < len; i++) {
    long limb = i / 4;
    out[len - 1 - i] = limb < a.n ? (uint8_t)(a.d[limb] >> (8 * (i % 4))) : 0;
  }
}

static long top(bn a) { long n = a.n; while (n > 1 && a.d[n - 1] == 0) n--; return n; }

static int cmp(const uint32_t *a, long an, const uint32_t *b, long bn_) {
  long n = an > bn_ ? an : bn_;
  for (long i = n - 1; i >= 0; i--) {
    uint32_t x = i < an ? a[i] : 0, y = i < bn_ ? b[i] : 0;
    if (x != y) return x > y ? 1 : -1;
  }
  return 0;
}

/* a -= b, with a at least as long and at least as large. */
static void sub_in(uint32_t *a, long an, const uint32_t *b, long bn_) {
  int64_t borrow = 0;
  for (long i = 0; i < an; i++) {
    int64_t t = (int64_t)a[i] - (i < bn_ ? b[i] : 0) - borrow;
    borrow = t < 0; a[i] = (uint32_t)(t + (borrow ? ((int64_t)1 << 32) : 0));
  }
}

/* r = a mod m, shift-and-subtract one bit at a time: used only to reduce inputs, never in a loop. */
static bn mod(bn a, bn m) {
  long mn = top(m);
  bn r; r.n = mn + 1; r.d = calloc((size_t)r.n, 4);
  for (long bit = top(a) * 32 - 1; bit >= 0; bit--) {
    uint32_t carry = (a.d[bit / 32] >> (bit % 32)) & 1;
    for (long i = 0; i < r.n; i++) { uint32_t nc = r.d[i] >> 31; r.d[i] = (r.d[i] << 1) | carry; carry = nc; }
    if (cmp(r.d, r.n, m.d, mn) >= 0) sub_in(r.d, r.n, m.d, mn);
  }
  return r;
}

static bn mul(bn a, bn b) {
  bn r; r.n = a.n + b.n; r.d = calloc((size_t)r.n, 4);
  for (long i = 0; i < a.n; i++) {
    uint64_t carry = 0;
    for (long j = 0; j < b.n; j++) {
      uint64_t t = (uint64_t)a.d[i] * b.d[j] + r.d[i + j] + carry;
      r.d[i + j] = (uint32_t)t; carry = t >> 32;
    }
    for (long k = i + b.n; carry; k++) { uint64_t t = (uint64_t)r.d[k] + carry; r.d[k] = (uint32_t)t; carry = t >> 32; }
  }
  return r;
}

/* Montgomery multiplication (CIOS): r = a*b*R^-1 mod m, with a, b < m, n limbs, minv = -m^-1 mod 2^32. */
static void montmul(uint32_t *r, const uint32_t *a, const uint32_t *b, const uint32_t *m, long n, uint32_t minv, uint32_t *t) {
  memset(t, 0, (size_t)(n + 2) * 4);
  for (long i = 0; i < n; i++) {
    uint64_t c = 0;
    for (long j = 0; j < n; j++) { uint64_t x = (uint64_t)a[j] * b[i] + t[j] + c; t[j] = (uint32_t)x; c = x >> 32; }
    uint64_t x = (uint64_t)t[n] + c; t[n] = (uint32_t)x; t[n + 1] = (uint32_t)(x >> 32);
    uint32_t q = t[0] * minv;
    x = (uint64_t)q * m[0] + t[0]; c = x >> 32;
    for (long j = 1; j < n; j++) { x = (uint64_t)q * m[j] + t[j] + c; t[j - 1] = (uint32_t)x; c = x >> 32; }
    x = (uint64_t)t[n] + c; t[n - 1] = (uint32_t)x; t[n] = t[n + 1] + (uint32_t)(x >> 32);
  }
  if (t[n] || cmp(t, n, m, n) >= 0) sub_in(t, n + 1, m, n);
  memcpy(r, t, (size_t)n * 4);
}

static void free_bn(bn a) { free(a.d); }

long tn_bn_mod(uint8_t *out, const uint8_t *a, long al, const uint8_t *m, long ml) {
  bn x = from_be(a, al), y = from_be(m, ml), r = mod(x, y);
  to_be(r, out, ml); free_bn(x); free_bn(y); free_bn(r);
  return ml;
}

long tn_bn_mul(uint8_t *out, const uint8_t *a, long al, const uint8_t *b, long bl) {
  bn x = from_be(a, al), y = from_be(b, bl), r = mul(x, y);
  to_be(r, out, al + bl); free_bn(x); free_bn(y); free_bn(r);
  return al + bl;
}

/* out is max(al, bl) + 1 bytes. */
long tn_bn_add(uint8_t *out, const uint8_t *a, long al, const uint8_t *b, long bl) {
  long len = (al > bl ? al : bl) + 1;
  int carry = 0;
  for (long i = 0; i < len; i++) {
    int x = i < al ? a[al - 1 - i] : 0, y = i < bl ? b[bl - 1 - i] : 0, s = x + y + carry;
    out[len - 1 - i] = (uint8_t)s; carry = s >> 8;
  }
  return len;
}

/* out = a - b, both len bytes, a >= b. */
long tn_bn_sub(uint8_t *out, const uint8_t *a, const uint8_t *b, long len) {
  int borrow = 0;
  for (long i = len - 1; i >= 0; i--) {
    int s = a[i] - b[i] - borrow;
    borrow = s < 0; out[i] = (uint8_t)(s + (borrow ? 256 : 0));
  }
  return len;
}

/* out = b^e mod m (ml bytes). m must be odd: every modulus MTProto uses is a prime or an RSA key. */
long tn_bn_modpow(uint8_t *out, const uint8_t *b, long bl, const uint8_t *e, long el, const uint8_t *m, long ml) {
  bn M = from_be(m, ml);
  long n = top(M);
  if ((M.d[0] & 1) == 0) { free_bn(M); return -1; }
  uint32_t inv = 1;
  for (int i = 0; i < 5; i++) inv *= 2 - M.d[0] * inv;
  uint32_t minv = (uint32_t)(0 - inv);
  /* R^2 mod m, R = 2^(32n). */
  bn R2; R2.n = 2 * n + 1; R2.d = calloc((size_t)R2.n, 4); R2.d[2 * n] = 1;
  bn Mt; Mt.n = n; Mt.d = M.d;
  bn r2 = mod(R2, Mt);
  bn B = from_be(b, bl), Br = mod(B, Mt);
  uint32_t *t = calloc((size_t)n + 2, 4), *x = calloc((size_t)n, 4), *acc = calloc((size_t)n, 4), *one = calloc((size_t)n, 4);
  montmul(x, Br.d, r2.d, M.d, n, minv, t);      /* x = b*R mod m */
  one[0] = 1;
  montmul(acc, one, r2.d, M.d, n, minv, t);     /* acc = R mod m, i.e. 1 */
  for (long i = 0; i < el; i++) {
    for (int bit = 7; bit >= 0; bit--) {
      montmul(acc, acc, acc, M.d, n, minv, t);
      if ((e[i] >> bit) & 1) montmul(acc, acc, x, M.d, n, minv, t);
    }
  }
  montmul(acc, acc, one, M.d, n, minv, t);      /* out of Montgomery form */
  bn A; A.d = acc; A.n = n;
  to_be(A, out, ml);
  free(t); free(x); free(acc); free(one); free_bn(M); free_bn(R2); free_bn(r2); free_bn(B); free_bn(Br);
  return ml;
}
