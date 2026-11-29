/* Factors the 64-bit pq of the auth-key exchange with Pollard-Brent; answers the smaller factor. */
#include <stdint.h>

static uint64_t mulmod(uint64_t a, uint64_t b, uint64_t m) { return (uint64_t)((unsigned __int128)a * b % m); }
static uint64_t gcd(uint64_t a, uint64_t b) { while (b) { uint64_t t = a % b; a = b; b = t; } return a; }

long tn_pq_factor(long pq_signed) {
  uint64_t pq = (uint64_t)pq_signed;
  if (pq % 2 == 0) return 2;
  uint64_t y = 1, c = 1, m = 128, g = 1, r = 1, q = 1, x = 0, ys = 0;
  for (uint64_t seed = 1; ; seed++) {
    y = seed; c = seed * 3 + 1; g = r = q = 1;
    while (g == 1) {
      x = y;
      for (uint64_t i = 0; i < r; i++) y = (mulmod(y, y, pq) + c) % pq;
      for (uint64_t k = 0; k < r && g == 1; k += m) {
        ys = y;
        for (uint64_t i = 0; i < m && i < r - k; i++) {
          y = (mulmod(y, y, pq) + c) % pq;
          q = mulmod(q, x > y ? x - y : y - x, pq);
        }
        g = gcd(q, pq);
      }
      r *= 2;
    }
    if (g == pq) {
      do { ys = (mulmod(ys, ys, pq) + c) % pq; g = gcd(x > ys ? x - ys : ys - x, pq); } while (g == 1);
    }
    if (g != pq) { uint64_t other = pq / g; return (long)(g < other ? g : other); }
  }
}
