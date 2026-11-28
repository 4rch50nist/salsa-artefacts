#include <stdio.h>
#include <stdint.h>
int main(void) {
    const int W = 16, K = 12, B = 16;
    long bad[2][2] = {{0,0},{0,0}};
    for (uint32_t k = 1; k < (1u << W); k++)
        for (int walk = 0; walk < 2; walk++)
            for (int rk = 0; rk < 2; rk++) {
                unsigned seen = 0; int conflict = 0;
                for (uint32_t v = k; v > 0 && v < (1u << W); v = walk == 0 ? v + (v & -v) : (v & (v - 1))) {
                    uint32_t lo = v & ((1u << K) - 1);
                    if (!lo) continue;
                    int r = rk == 0 ? __builtin_ctz(v) : __builtin_popcount(lo);
                    int bk = (r + (v >> K)) % B;
                    if (seen >> bk & 1) conflict = 1;
                    seen |= 1u << bk;
                }
                bad[walk][rk] += conflict;
            }
    printf("brute force, all keys: nu2 update %ld, nu2 query %ld, popcount update %ld, popcount query %ld conflicting walks\n",
           bad[0][0], bad[1][0], bad[0][1], bad[1][1]);
    uint32_t k = 33793; printf("Z3 counterexample key %u: update walk", k);
    for (uint32_t v = k; v > 0 && v < (1u << W); v += v & -v) { uint32_t lo = v & 0xFFF; if (lo) printf(" %u(bank %d)", v, (__builtin_popcount(lo) + (v >> K)) % B); }
    printf("\n");
    return 0;
}
