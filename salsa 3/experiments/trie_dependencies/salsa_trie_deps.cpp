#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <deque>
#include <fstream>
#include <random>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

static const int B = 16, LOOK = 16, OVERHEAD = 4;
static const double MHZ = 300.0;

static uint64_t fnv(const char *p, size_t n, uint64_t salt = 0) {
  uint64_t h = 1469598103934665603ULL ^ salt;
  for (size_t i = 0; i < n; i++) { h ^= (uint8_t)p[i]; h *= 1099511628211ULL; }
  h ^= h >> 29; h *= 0xbf58476d1ce4e5b9ULL; h ^= h >> 32;
  return h;
}
static size_t lcp(const std::string &a, const std::string &b) {
  size_t n = std::min(a.size(), b.size()), i = 0;
  while (i < n && a[i] == b[i]) i++;
  return i;
}

struct Lookup { std::vector<uint8_t> bank; };

struct Result {
  double thr = 0, conflict = 0, lat_mean = 0, wait_mean = 0;
  int p50 = 0, p99 = 0, pmax = 0, w50 = 0, w99 = 0, wmax = 0;
};

static Result run_dyn(const std::vector<Lookup> &lk, const std::vector<uint32_t> &order,
                      const std::vector<long long> &arrive, int T) {
  size_t n = order.size();
  struct Slot { uint32_t k; int w; long long ready, arr, adm; };
  std::vector<Slot> fl;
  std::deque<size_t> q;
  std::vector<int> lat; lat.reserve(n);
  size_t next = 0, done = 0;
  long long cycle = 0, req = 0, lost = 0, last = 0;
  std::vector<int> owner(B);
  while (done < n) {
    while (next < n && arrive[next] <= cycle) q.push_back(next++);
    if (!q.empty() && (int)fl.size() < T) {
      size_t i = q.front(); q.pop_front();
      fl.push_back({order[i], 0, cycle + 1, arrive[i], cycle});
    }
    std::fill(owner.begin(), owner.end(), -1);
    for (int j = 0; j < (int)fl.size(); j++) {
      Slot &s = fl[j];
      const Lookup &L = lk[s.k];
      if (s.w >= (int)L.bank.size() || s.ready > cycle) continue;
      req++;
      int b = L.bank[s.w];
      if (owner[b] < 0) { owner[b] = j; s.w++; s.ready = cycle + 2; }
      else lost++;
    }
    for (int j = 0; j < (int)fl.size();) {
      Slot &s = fl[j];
      if (s.w >= (int)lk[s.k].bank.size() && s.ready <= cycle + 1) {
        long long fin = std::max(s.ready, s.adm + 1) + OVERHEAD;
        lat.push_back((int)(fin - s.arr)); last = std::max(last, fin);
        fl.erase(fl.begin() + j); done++;
      } else j++;
    }
    cycle++;
  }
  Result r;
  r.thr = (double)n / (double)std::max(last, cycle);
  r.conflict = req ? (double)lost / (double)req : 0;
  std::sort(lat.begin(), lat.end());
  double s = 0; for (int x : lat) s += x;
  r.lat_mean = s / n; r.p50 = lat[n / 2]; r.p99 = lat[(size_t)(0.99 * (n - 1))]; r.pmax = lat.back();
  return r;
}

static Result run_resv(const std::vector<Lookup> &lk, const std::vector<uint32_t> &order,
                       const std::vector<long long> &arrive, int maxw) {
  size_t n = order.size();
  int span = 2 * maxw + 4;
  std::vector<std::vector<uint8_t>> rt(span, std::vector<uint8_t>(B, 0));
  std::deque<size_t> q;
  std::vector<int> lat; lat.reserve(n);
  size_t next = 0, done = 0;
  long long cycle = 0, last = 0; double wait = 0;
  std::vector<int> waits; waits.reserve(n);
  while (done < n) {
    while (next < n && arrive[next] <= cycle) q.push_back(next++);
    int pick = -1;
    for (int i = 0; i < (int)q.size() && i < LOOK; i++) {
      const Lookup &L = lk[order[q[i]]]; bool ok = true;
      for (int w = 0; w < (int)L.bank.size() && ok; w++) if (rt[(cycle + 1 + 2 * w) % span][L.bank[w]]) ok = false;
      if (ok) { pick = i; break; }
    }
    if (pick >= 0) {
      size_t i = q[pick];
      const Lookup &L = lk[order[i]];
      for (int w = 0; w < (int)L.bank.size(); w++) rt[(cycle + 1 + 2 * w) % span][L.bank[w]] = 1;
      long long fin = cycle + 1 + 2 * (long long)L.bank.size() + OVERHEAD;
      lat.push_back((int)(fin - arrive[i])); wait += cycle - arrive[i]; waits.push_back((int)(cycle - arrive[i])); last = std::max(last, fin);
      q.erase(q.begin() + pick); done++;
    }
    std::fill(rt[cycle % span].begin(), rt[cycle % span].end(), 0);
    cycle++;
  }
  Result r;
  r.thr = (double)n / (double)std::max(last, cycle);
  std::sort(lat.begin(), lat.end());
  double s = 0; for (int x : lat) s += x;
  r.lat_mean = s / n; r.wait_mean = wait / n;
  r.p50 = lat[n / 2]; r.p99 = lat[(size_t)(0.99 * (n - 1))]; r.pmax = lat.back();
  std::sort(waits.begin(), waits.end());
  r.w50 = waits[n / 2]; r.w99 = waits[(size_t)(0.99 * (n - 1))]; r.wmax = waits.back();
  return r;
}

int main(int argc, char **argv) {
  if (argc < 2) { std::fprintf(stderr, "usage: %s <dataset.txt> [R=1] [T=32]\n", argv[0]); return 1; }
  int R = argc >= 3 ? std::atoi(argv[2]) : 1, T = argc >= 4 ? std::atoi(argv[3]) : 32;
  std::string name = argv[1]; name = name.substr(name.find_last_of('/') + 1);
  std::ifstream in(argv[1]);
  std::vector<std::string> keys;
  for (std::string line; std::getline(in, line);) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (!line.empty()) keys.push_back(line);
  }
  std::sort(keys.begin(), keys.end());
  keys.erase(std::unique(keys.begin(), keys.end()), keys.end());
  size_t n = keys.size();

  const int AN = 2;
  std::vector<std::string> anc(n); std::vector<size_t> cvec(n); std::vector<char> tl(n);
  std::vector<std::string> ids; std::vector<int> aid(n);
  { std::unordered_map<std::string, int> m;
    for (size_t i = 0; i < n; i++) {
      const std::string &k = keys[i];
      size_t l = 0;
      if (i > 0) l = std::max(l, lcp(k, keys[i - 1]));
      if (i + 1 < n) l = std::max(l, lcp(k, keys[i + 1]));
      cvec[i] = std::min(k.size(), l + 1); tl[i] = k.size() > cvec[i];
      anc[i] = k.substr(0, std::min<size_t>(AN, k.size()));
      auto it = m.find(anc[i]); if (it == m.end()) { it = m.emplace(anc[i], (int)ids.size()).first; ids.push_back(anc[i]); }
      aid[i] = it->second; } }
  size_t NA = ids.size();
  std::vector<std::vector<long long>> hcap(NA, std::vector<long long>(B, 0)), htrf(NA, std::vector<long long>(B, 0));
  for (size_t i = 0; i < n; i++) {
    size_t c = cvec[i], start = i > 0 ? lcp(keys[i], keys[i - 1]) : 0;
    for (size_t L = std::max(start + 1, (size_t)R + 1); L <= c; L++) hcap[aid[i]][L % B]++;
    for (size_t L = R + 1; L <= c; L++) htrf[aid[i]][L % B]++;
    if (tl[i]) htrf[aid[i]][(c + 1) % B]++;
  }
  auto balance = [&](const std::vector<std::vector<long long>> &h) {
    std::vector<size_t> ord(NA); for (size_t a = 0; a < NA; a++) ord[a] = a;
    std::vector<long long> tot(NA, 0); for (size_t a = 0; a < NA; a++) for (int b = 0; b < B; b++) tot[a] += h[a][b];
    std::stable_sort(ord.begin(), ord.end(), [&](size_t x, size_t y) { return tot[x] > tot[y]; });
    std::vector<long long> load(B, 0); std::vector<int> g(NA, 0);
    for (size_t a : ord) {
      int best = 0; long long bm = -1, bs = -1;
      for (int o = 0; o < B; o++) {
        long long mx = 0, ss = 0;
        for (int b = 0; b < B; b++) { long long v = load[(b + o) % B] + h[a][b]; mx = std::max(mx, v); ss += v * v; }
        if (bm < 0 || mx < bm || (mx == bm && ss < bs)) { bm = mx; bs = ss; best = o; }
      }
      g[a] = best; for (int b = 0; b < B; b++) load[(b + best) % B] += h[a][b];
    }
    return g;
  };
  std::vector<int> gcap = balance(hcap), gtrf = balance(htrf);

  const char *pname[4] = {"salsa_cap", "salsa_trf", "level", "addr"};
  std::vector<Lookup> lk[4];
  for (auto &v : lk) v.resize(n);
  std::vector<int> waves(n);
  std::unordered_set<std::string> regs;
  std::vector<long long> occ[4]; for (auto &o : occ) o.assign(B, 0); long long nodes = 0;
  for (size_t i = 0; i < n; i++) {
    const std::string &k = keys[i];
    size_t l = 0;
    if (i > 0) l = std::max(l, lcp(k, keys[i - 1]));
    if (i + 1 < n) l = std::max(l, lcp(k, keys[i + 1]));
    size_t c = std::min(k.size(), l + 1);
    bool tail = k.size() > c;
    uint64_t g = gcap[aid[i]], g2 = gtrf[aid[i]];
    for (size_t L = 1; L <= std::min<size_t>(R, c); L++) regs.insert(k.substr(0, L));
    for (size_t L = R + 1; L <= c; L++) {
      lk[0][i].bank.push_back((uint8_t)((L + g) % B));
      lk[1][i].bank.push_back((uint8_t)((L + g2) % B));
      lk[2][i].bank.push_back((uint8_t)(L % B));
      lk[3][i].bank.push_back((uint8_t)(fnv(k.data(), L) % B));
    }
    if (tail) {
      lk[0][i].bank.push_back((uint8_t)((c + 1 + g) % B));
      lk[1][i].bank.push_back((uint8_t)((c + 1 + g2) % B));
      lk[2][i].bank.push_back((uint8_t)((c + 1) % B));
      lk[3][i].bank.push_back((uint8_t)(fnv(k.data(), k.size(), 99) % B));
    }
    waves[i] = (int)lk[0][i].bank.size();
    size_t start = i > 0 ? lcp(k, keys[i - 1]) : 0;
    for (size_t L = std::max(start + 1, (size_t)R + 1); L <= c; L++) {
      occ[0][(L + g) % B]++; occ[1][(L + g2) % B]++; occ[2][L % B]++; occ[3][fnv(k.data(), L) % B]++; nodes++;
    }
  }
  std::vector<int> ws(waves); std::sort(ws.begin(), ws.end());
  double wmean = 0; for (int w : ws) wmean += w; wmean /= n;
  int maxw = ws.back();
  double skew[4];
  for (int p = 0; p < 4; p++) skew[p] = (double)*std::max_element(occ[p].begin(), occ[p].end()) / ((double)nodes / B);

  std::vector<uint32_t> order(n);
  for (size_t i = 0; i < n; i++) order[i] = (uint32_t)i;
  std::mt19937_64 rng(42);
  std::shuffle(order.begin(), order.end(), rng);

  std::printf("# %s: %zu keys, R=%d (registers hold %zu nodes), T=%d tags, B=%d banks\n", name.c_str(), n, R, regs.size(), T, B);
  std::printf("# waves per lookup: mean %.2f, p50 %d, p99 %d, max %d\n", wmean, ws[n / 2], ws[(size_t)(0.99 * (n - 1))], maxw);
  std::printf("# anchors (two-character prefixes): %zu\n", NA);
  std::printf("# banked trie nodes %lld; fullest bank / mean: salsa_cap %.3f, salsa_trf %.3f, level %.3f, addr %.3f\n", nodes, skew[0], skew[1], skew[2], skew[3]);
  std::printf("waves,%s,%d,%.2f,%d,%d,%d,%lld,%.3f,%.3f,%.3f,%.3f\n", name.c_str(), R, wmean, ws[n / 2], ws[(size_t)(0.99 * (n - 1))], maxw, nodes, skew[0], skew[1], skew[2], skew[3]);
  std::printf("csv,dataset,R,placement,policy,load,throughput,conflict_rate,admit_wait,lat_mean,lat_p50,lat_p99,lat_max,lat_mean_ns,lat_p99_ns,wait_p50,wait_p99,wait_max\n");

  auto arrivals = [&](double lam) {
    std::vector<long long> a(n);
    if (lam <= 0) { std::fill(a.begin(), a.end(), 0); return a; }
    std::mt19937_64 r(7); std::bernoulli_distribution b(std::min(1.0, lam));
    long long t = 0;
    for (size_t i = 0; i < n; i++) { while (!b(r)) t++; a[i] = t; t++; }
    return a;
  };
  auto emit = [&](const char *pl, const char *pol, const char *ld, const Result &r) {
    std::printf("csv,%s,%d,%s,%s,%s,%.4f,%.4f,%.2f,%.2f,%d,%d,%d,%.1f,%.1f,%d,%d,%d\n", name.c_str(), R, pl, pol, ld,
                r.thr, r.conflict, r.wait_mean, r.lat_mean, r.p50, r.p99, r.pmax,
                r.lat_mean * 1000.0 / MHZ, r.p99 * 1000.0 / MHZ, r.w50, r.w99, r.wmax);
    std::fflush(stdout);
  };
  auto sat = arrivals(0);
  Result base = run_resv(lk[0], order, sat, maxw);
  emit("salsa_cap", "resv", "sat", base);
  emit("salsa_trf", "resv", "sat", run_resv(lk[1], order, sat, maxw));
  emit("level", "resv", "sat", run_resv(lk[2], order, sat, maxw));
  for (int p = 0; p < 4; p++) emit(pname[p], "dyn", "sat", run_dyn(lk[p], order, sat, T));
  for (double f : {0.25, 0.5, 0.75, 0.9}) {
    auto a = arrivals(f * base.thr);
    char ld[32]; std::snprintf(ld, sizeof ld, "%.2f", f);
    emit("salsa_cap", "resv", ld, run_resv(lk[0], order, a, maxw));
    emit("salsa_trf", "resv", ld, run_resv(lk[1], order, a, maxw));
    emit("level", "resv", ld, run_resv(lk[2], order, a, maxw));
    for (int p = 0; p < 4; p++) emit(pname[p], "dyn", ld, run_dyn(lk[p], order, a, T));
  }
  return 0;
}
