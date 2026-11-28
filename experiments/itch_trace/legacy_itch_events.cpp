#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include <zlib.h>

static constexpr std::array<std::uint8_t, 256> make_msg_len() {
  std::array<std::uint8_t, 256> t{};
  t['S'] = 12; t['R'] = 39; t['H'] = 25; t['Y'] = 20; t['L'] = 26; t['V'] = 35;
  t['W'] = 12; t['K'] = 28; t['J'] = 35; t['h'] = 21; t['A'] = 36; t['F'] = 40;
  t['E'] = 31; t['C'] = 36; t['X'] = 23; t['D'] = 19; t['U'] = 35; t['P'] = 44;
  t['Q'] = 40; t['B'] = 19; t['I'] = 50; t['N'] = 20; t['O'] = 48;
  return t;
}
static constexpr auto MSG_LEN = make_msg_len();

static inline std::uint32_t rd32(const unsigned char *p) {
  return (std::uint32_t(p[0]) << 24) | (std::uint32_t(p[1]) << 16) |
         (std::uint32_t(p[2]) << 8) | p[3];
}
static inline std::uint64_t rd64(const unsigned char *p) {
  return (std::uint64_t(rd32(p)) << 32) | rd32(p + 4);
}
static std::string symbol(const unsigned char *p) {
  std::string s(reinterpret_cast<const char *>(p), 8);
  s.erase(s.find_last_not_of(' ') + 1);
  return s;
}

struct Order {
  std::uint32_t price, shares;
  std::uint16_t loc;
  char side;
};

struct Options {
  std::string in, out;
  std::uint64_t limit = 0, until_ns = 0;
  std::unordered_set<std::string> only;
};

static bool parse(int argc, char **argv, Options &o) {
  if (argc < 3) return false;
  o.in = argv[1];
  o.out = argv[2];
  for (int i = 3; i + 1 < argc; i += 2) {
    std::string k = argv[i], v = argv[i + 1];
    if (k == "--limit") {
      o.limit = std::stoull(v);
    } else if (k == "--until") {
      o.until_ns = (std::stoull(v.substr(0, 2)) * 60 + std::stoull(v.substr(3, 2))) *
                   60ULL * 1000000000ULL;
    } else if (k == "--symbols") {
      std::stringstream ss(v);
      for (std::string s; std::getline(ss, s, ',');)
        if (!s.empty()) o.only.insert(s);
    } else {
      std::cerr << "unknown option " << k << "\n";
      return false;
    }
  }
  return true;
}

int main(int argc, char **argv) {
  Options opt;
  if (!parse(argc, argv, opt)) {
    std::cerr << "usage: itch_events_legacy input.gz events.csv "
                 "[--limit N] [--until HH:MM] [--symbols A,B,...]\n";
    return 1;
  }
  gzFile f = gzopen(opt.in.c_str(), "rb");
  if (!f) { std::cerr << "cannot open " << opt.in << "\n"; return 1; }
  FILE *out = std::fopen(opt.out.c_str(), "wb");
  if (!out) { std::cerr << "cannot write " << opt.out << "\n"; return 1; }
  gzbuffer(f, 64 << 20);

  std::vector<unsigned char> buf(64ULL << 20);
  std::vector<std::string> name(65536);
  std::vector<std::int8_t> keep(65536, -1);
  std::unordered_map<std::uint64_t, Order> book;
  book.reserve(1 << 22);

  auto admit = [&](std::uint16_t loc, const std::string &s) {
    name[loc] = s;
    keep[loc] = (opt.only.empty() || opt.only.count(s)) ? 1 : 0;
  };

  std::uint64_t rows = 0, nmsg = 0, unknown = 0;
  bool stop = false, truncated = false;
  auto emit = [&](const char *type, const Order &x, std::uint32_t shares) {
    std::fprintf(out, "%s,%s,%c,%u,%u\n", type, name[x.loc].c_str(), x.side,
                 x.price, shares);
    if (++rows == opt.limit) stop = true;
  };

  std::size_t pending = 0;
  while (!stop) {
    int n = gzread(f, buf.data() + pending, unsigned(buf.size() - pending));
    if (n < 0) { truncated = true; break; }
    if (n == 0) break;
    std::size_t avail = pending + std::size_t(n), pos = 0;
    while (!stop && pos + 2 <= avail) {
      std::size_t len = (std::size_t(buf[pos]) << 8) | buf[pos + 1];
      if (pos + 2 + len > avail) break;
      const unsigned char *m = buf.data() + pos + 2;
      pos += 2 + len;
      ++nmsg;
      unsigned char type = m[0];
      if (MSG_LEN[type] && MSG_LEN[type] != len) continue;
      if (opt.until_ns) {
        std::uint64_t ts = 0;
        for (int b = 5; b < 11; ++b) ts = (ts << 8) | m[b];
        if (ts >= opt.until_ns) { stop = true; break; }
      }
      std::uint16_t loc = std::uint16_t((m[1] << 8) | m[2]);

      if (type == 'R') { admit(loc, symbol(m + 11)); continue; }
      if (type == 'A' || type == 'F') {
        if (keep[loc] < 0) admit(loc, symbol(m + 24));
        if (keep[loc] != 1) continue;
        Order x{rd32(m + 32), rd32(m + 20), loc, char(m[19] == 'B' ? 'B' : 'S')};
        book[rd64(m + 11)] = x;
        emit("ADD", x, x.shares);
        continue;
      }
      if (keep[loc] != 1) continue;

      if (type == 'E' || type == 'C' || type == 'X') {
        auto it = book.find(rd64(m + 11));
        if (it == book.end()) { ++unknown; continue; }
        emit("DEL", it->second, std::min(rd32(m + 19), it->second.shares));
      } else if (type == 'D') {
        auto it = book.find(rd64(m + 11));
        if (it == book.end()) { ++unknown; continue; }
        if (it->second.shares) emit("DEL", it->second, it->second.shares);
        book.erase(it);
      } else if (type == 'U') {
        auto it = book.find(rd64(m + 11));
        if (it == book.end()) { ++unknown; continue; }
        Order old = it->second;
        book.erase(it);
        if (old.shares) emit("DEL", old, old.shares);
        if (stop) break;
        Order r{rd32(m + 31), rd32(m + 27), old.loc, old.side};
        book[rd64(m + 19)] = r;
        emit("ADD", r, r.shares);
      }
    }
    pending = avail - pos;
    if (pending) std::memmove(buf.data(), buf.data() + pos, pending);
  }
  gzclose(f);
  std::fclose(out);
  std::cerr << "messages " << nmsg << ", rows " << rows << ", unknown refs " << unknown
            << (truncated ? ", input ends early (truncated .gz)" : "") << "\n";
  return truncated ? 2 : 0;
}
