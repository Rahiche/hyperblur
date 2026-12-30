// Exhaustive certificate for the XOR-shifted, 16-footprint tile family.
// Compile with c++ -std=c++17 -O3 minimax.cpp -o minimax. Keep assertions on.
#ifdef NDEBUG
#error Assertions are required for the certificate
#endif
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <numeric>
#include <tuple>
#include <vector>

using Rule = std::array<int, 16>;
constexpr int N = 16, FULL = (1 << N) - 1;
constexpr Rule selected{6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0};
constexpr Rule phase{0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7};

// Costs in units of 1/256. A state is the column subset of a row prefix.
struct Node {
  Rule row{}, lower{};
  int total = 0, best = 0;
  uint64_t ways = 0;
};
Node dp[FULL + 1];
std::vector<Rule> winners;

void prefixes() {
  dp[0].ways = 1;
  for (int m = 1; m <= FULL; m++) {
    Node &s = dp[m];
    int k = __builtin_popcount(m);
    for (int g = 0; g < N; g++) {
      int count = 0;
      for (int x = 0; x < N; x++) {
        count += (m >> (x ^ g)) & 1;
        s.row[g] += std::abs(N * count - k * (x + 1));
      }
      s.total += s.row[g];
    }
    s.best = 100000000;
    for (int b = m; b; b &= b - 1) {
      const Node &t = dp[m ^ (b & -b)];
      int cost = t.best + s.total;
      if (cost < s.best) {
        s.best = cost;
        s.lower.fill(100000000);
        s.ways = 0;
      }
      if (cost != s.best) continue;
      s.ways += t.ways;
      // Per-phase lower bound over minimum-total paths ending at m.
      for (int g = 0; g < N; g++)
        s.lower[g] = std::min(s.lower[g], t.lower[g] + s.row[g]);
    }
  }
}

int worst(const Rule &p) {
  int m = 0;
  Rule totals{};
  for (int x : p) {
    m |= 1 << x;
    for (int g = 0; g < N; g++) totals[g] += dp[m].row[g];
  }
  assert(m == FULL);
  return *std::max_element(totals.begin(), totals.end());
}

void visit(int m, Rule &p, const Rule &prior) {
  if (!m) {
    assert(worst(p) == 1392);
    winners.push_back(p);
    return;
  }
  const Node &s = dp[m];
  Rule sum{};
  for (int g = 0; g < N; g++) {
    if (prior[g] + s.lower[g] > 1392) return;
    sum[g] = prior[g] + s.row[g];
  }
  for (int b = m; b; b &= b - 1) {
    // Normalize the last column to 0. A global XOR only relabels phases.
    int col = __builtin_ctz(b);
    if (m == FULL && col != 0) break;
    int t = m ^ (1 << col);
    if (dp[t].best + s.total != s.best) continue;
    p[__builtin_popcount(m)-1] = col;
    visit(t, p, sum);
  }
}

Rule linear(int a, int b, int c, int d) {
  Rule out{};
  for (int i = 0; i < 16; i++)
    out[i] = (i & 1 ? a : 0) ^ (i & 2 ? b : 0) ^
             (i & 4 ? c : 0) ^ (i & 8 ? d : 0);
  return out;
}
bool invertible(const Rule &a, const Rule &b = {}) {
  int mask = 0;
  for (int i = 0; i < N; i++) mask |= 1 << (a[i] ^ b[i]);
  return mask == FULL;
}
using Mask = std::array<std::pair<int,int>,256>;
Mask mask(const Rule &p,const Rule &a) {
  Mask result;
  for (int g = 0; g < N; g++)
    for (int i = 0; i < N; i++)
      result[g*N+i] = {16*(g/4)+(p[i]^a[g]),16*(g%4)+i};
  return result;
}

int main() {
  prefixes();
  assert(dp[FULL].best == 22240 && dp[FULL].ways == (uint64_t(1)<<32));
  // Every phase score is even by parity of sum_{i,j} i*j. A maximum
  // below 1392 would require all scores to equal the mean lower bound 1390.
  Rule p{};
  visit(FULL, p, {});
  assert(winners.size() == 9);
  const Rule old=linear(7,11,13,14), spectral=linear(11,14,7,13);
  const Rule reverse=linear(8,4,2,1);
  assert(worst(reverse) == 2048 && worst(spectral) == 1500);
  const Rule id=linear(1,2,4,8), sp=linear(11,7,9,1), rev=linear(3,1,12,4);
  const Mask refs[]={mask(old,id),mask(spectral,sp),mask(reverse,rev)};

  // Secondary design choice among normalized, minimum-mean winners.
  // Prefer low cross-correlation against three existing binary masks.
  std::tuple<int,int,Rule,Rule> best{1000,0,{},{}};
  int maps = 0;
  for (int code = 0; code <= FULL; code++) {
    Rule a=linear(code&15,(code>>4)&15,(code>>8)&15,code>>12);
    if (!invertible(a) || !invertible(a,id) ||
        !invertible(a,sp) || !invertible(a,rev)) continue;
    maps++;
    for (const Rule &w : winners) {
      Mask samples = mask(w,a);
      int peak=0, energy=0;
      for (const auto &ref : refs) {
        int counts[4096]{};
        for (auto [x,y] : samples)
          for (auto [u,v] : ref)
            ++counts[((x-u+64)%64)*64+(y-v+64)%64];
        for (int z : counts) {
          peak = std::max(peak, std::abs(z-16));
          energy += (z-16)*(z-16);
        }
      }
      best = std::min(best, std::make_tuple(peak,energy,w,a));
    }
  }
  assert(maps == 440);
  assert(best == std::make_tuple(10,86656,selected,phase));
  std::printf("Minimum phase mean 1390/256. Minimum phase maximum 1392/256.\n"
              "Nine normalized joint winners. 440 maps. Peak cross-deviation 10/256.\n");
}
