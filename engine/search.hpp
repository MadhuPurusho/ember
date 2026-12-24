#pragma once
#include "board.hpp"
#include <atomic>
#include <chrono>
#include <fstream>
#include <functional>
#include <iostream>
namespace rook {
using Clock = chrono::steady_clock;
using Weights = array<double, 13>;
// Knight, bishop, rook, queen, centralization, activity, pawn defects,
// passers, bishop pair, shelter, king activity, pressure and tempo.
constexpr Weights base = {320, 336, 508, 947, 5, 3, -13, 5, 33, 13, 5, 6, 11};
inline Weights load(string path) {
  Weights w = base;
  if (path.empty())
    return w;
  ifstream f(path);
  for (auto &v : w)
    if (!(f >> v) || !isfinite(v) || abs(v) > 3000)
      throw runtime_error("Invalid weights");
  return w;
}
struct Features {
  array<int, 13> x = {};
  int fixed = 0;
  explicit Features(const Board &b) {
    int pawns[2][10] = {}, front[2][10] = {}, bishops[2] = {}, phase = 0;
    for (int a = 0; a < 120; a++)
      if (int piece = b.cells[a]) {
        int t = abs(piece), side = piece < 0, c = side ? -1 : 1, f = a % 16 + 1,
            r = side ? 7 - a / 16 : a / 16;
        if (t == P) {
          pawns[side][f]++;
          front[side][f] = max(front[side][f], r);
          fixed += c * (100 + r * 3);
        }
        if (t == B)
          bishops[side]++;
        if (t >= N && t <= Q) {
          x[t - N] += c;
          phase += t == Q ? 4 : t == R ? 2 : 1;
        }
      }
    phase = min(phase, 24);
    x[8] = (bishops[0] >= 2) - (bishops[1] >= 2);
    x[12] = b.turn;
    for (int a = 0; a < 120; a++)
      if (int piece = b.cells[a]) {
        int t = abs(piece), side = piece < 0, c = side ? -1 : 1, f = a % 16 + 1,
            r = side ? 7 - a / 16 : a / 16;
        int center = 7 - abs(2 * f - 9) / 2 - abs(2 * r - 7) / 2;
        if (t == P) {
          auto own = pawns[side];
          auto other = front[!side];
          x[6] += c * ((own[f] > 1) + (!own[f - 1] && !own[f + 1]));
          if (max({other[f - 1], other[f], other[f + 1]}) < 7 - r)
            x[7] += c * r * r * (36 - phase) / 24;
          if (f == 4 || f == 5)
            fixed += c * min(r, 3) * 5;
        } else if (t == K) {
          for (int d = -1; d <= 1; d++)
            if (b.at(a + 16 * c + d) == c * P)
              x[9] += c * phase;
          x[10] += c * center * (24 - phase);
          if (r == 0 && (f <= 3 || f >= 7))
            fixed += c * phase;
        } else {
          if (t == B || t == N)
            x[4] += c * (center - 4);
          if (t == R)
            fixed +=
                c * ((!pawns[side][f]) * 13 + (!pawns[!side][f]) * 6 + (r == 6) * 18);
          int activity = 0, pressure = 0, king = b.king[!side];
          for (int i = t == B ? 4 : 0; i < (t == R ? 4 : 8); i++) {
            int d = t == N ? jumps[i] : dirs[i];
            for (int z = a + d; valid(z) && b.cells[z] * c <= 0; z += d) {
              activity++;
              if (abs(z / 16 - king / 16) <= 1 && abs(z % 16 - king % 16) <= 1)
                pressure++;
              if (t == N || b.cells[z])
                break;
            }
          }
          x[5] += c * (t == Q ? activity / 2 : activity);
          x[11] += c * pressure * (t == Q ? 3 : 2);
        }
      }
    x[9] /= 24;
    x[10] /= 24;
  }
  double score(const Weights &w) const {
    double s = fixed;
    for (size_t i = 0; i < w.size(); i++)
      s += w[i] * x[i];
    return s;
  }
};
constexpr int INF = 32000, MATE = 31000;
struct Record {
  Key key = 0;
  Move move;
  int score = 0, depth = -1, bound = 0;
};
struct Result {
  Move best;
  int score = 0, depth = 0;
  long long nodes = 0, ms = 0;
};
struct Search {
  Weights w;
  vector<Record> table;
  Move killers[100][2] = {};
  int history[2][128][128] = {};
  vector<Key> path;
  atomic<bool> stop = false;
  Clock::time_point begin;
  long long nodes = 0, limit = 0, ms = 0;
  bool advanced = true;
  bool nullPruning = false;
  explicit Search(Weights weights = base) : w(weights), table(1 << 19) {}
  long long elapsed() {
    return chrono::duration_cast<chrono::milliseconds>(Clock::now() - begin).count();
  }
  int eval(const Board &b) {
    return clamp(int(Features(b).score(w)) * b.turn, -29000, 29000);
  }
  int search(const Board &b, int depth, int alpha, int beta, int ply, Move &best,
             bool allowPass = true) {
    if (stop || (limit && nodes >= limit) ||
        (ms && !(nodes & 127) && elapsed() >= ms)) {
      stop = true;
      return 0;
    }
    ++nodes;
    bool check = b.check(b.turn);
    if (ply >= 96)
      return eval(b);
    if (ply && (b.half >= 100 || b.dead() ||
                count(path.end() - min<int>(path.size(), b.half + 1), path.end(),
                      path.back()) >= 3))
      return check && !b.hasLegal() ? -MATE + ply : 0;
    int initial = alpha;
    bool quiet = depth <= 0;
    Key key = path.back() ^ mix(8000 + b.half);
    Record &slot = table[key & (table.size() - 1)];
    Move preferred;
    if (key == slot.key && slot.depth >= 0) {
      preferred = slot.move;
      int score = slot.score;
      if (abs(score) > 30000)
        score += score > 0 ? -ply : ply;
      if (ply && !quiet && slot.depth >= depth && beta == alpha + 1 &&
          (slot.bound == 0 || (slot.bound < 0 && score <= alpha) ||
           (slot.bound > 0 && score >= beta)))
        return score;
    }
    // Probe whether the position still beats beta even after passing.
    // Skip pawn endings, checks and mate windows where passing is misleading.
    if (advanced && nullPruning && allowPass && !check && depth >= 4 && ply > 0 &&
        beta == alpha + 1 && abs(beta) < 29000 && b.half < 85 && eval(b) >= beta) {
      int material = 0;
      for (int t : b.cells)
        if (t * b.turn >= N && t * b.turn <= Q)
          material += value[abs(t)];
      if (material >= 800 && b.hasLegal()) {
        Board pass = b;
        pass.turn = -b.turn;
        pass.ep = -1;
        pass.half = 0;
        path.push_back(pass.key());
        Move reply;
        int probe = -search(pass, depth - 3 - depth / 5, -beta, 1 - beta, ply + 1,
                            reply, false);
        path.pop_back();
        if (stop)
          return 0;
        if (probe >= beta && probe < 29000)
          return beta;
      }
    }
    int high = -INF;
    if (quiet && !check) {
      high = eval(b);
      if (high >= beta)
        return b.hasLegal() ? high : 0;
      alpha = max(alpha, high);
    }
    List list;
    b.generate(list, quiet && !check);
    int order[256];
    for (int i = 0; i < list.n; i++) {
      auto m = list.moves[i];
      order[i] = m == preferred ? 2000000
                 : m.p || b.capture(m)
                     ? 1000000 + value[m.p] + 16 * value[abs(b.at(m.b))] -
                           value[abs(b.at(m.a))]
                 : m == killers[ply][0] ? 900000
                 : m == killers[ply][1] ? 800000
                                        : history[b.turn < 0][m.a][m.b];
    }
    int tried = 0;
    for (int i = 0; i < list.n; i++) {
      int j = max_element(order + i, order + list.n) - order;
      swap(order[i], order[j]);
      swap(list.moves[i], list.moves[j]);
      Move m = list.moves[i];
      Board child = b.next(m);
      if (child.check(b.turn))
        continue;
      path.push_back(child.key());
      Move response;
      bool plain = !m.p && !b.capture(m);
      auto run = [&](int d, int lo, int hi) {
        return -search(child, d, -hi, -lo, ply + 1, response);
      };
      int s;
      if (!advanced || !tried || quiet)
        s = run(depth - 1, alpha, beta);
      else {
        int reduce = tried >= 4 && depth >= 3 && plain && !check &&
                     !child.check(child.turn) && order[i] < 800000;
        s = run(depth - 1 - reduce, alpha, alpha + 1);
        if (reduce && s > alpha)
          s = run(depth - 1, alpha, alpha + 1);
        if (s > alpha && s < beta)
          s = run(depth - 1, alpha, beta);
      }
      path.pop_back();
      if (stop)
        return 0;
      tried++;
      if (s > high) {
        high = s;
        best = m;
      }
      alpha = max(alpha, s);
      if (alpha >= beta) {
        if (plain && !quiet) {
          if (!(m == killers[ply][0])) {
            killers[ply][1] = killers[ply][0];
            killers[ply][0] = m;
          }
          int &v = history[b.turn < 0][m.a][m.b];
          v = min(500000, v + depth * depth);
        }
        break;
      }
    }
    if (!tried) {
      if (check)
        return -MATE + ply;
      if (!quiet || !b.hasLegal())
        return 0;
    }
    if (!quiet) {
      int saved = high;
      if (abs(saved) > 30000)
        saved += saved > 0 ? ply : -ply;
      slot = {key, best, saved, depth, high <= initial ? -1 : high >= beta ? 1 : 0};
    }
    return high;
  }
  Result think(const Board &b, vector<Key> h, int depth, long long maxNodes,
               long long timeMs, function<void(Result)> report = {}) {
    begin = Clock::now();
    nodes = 0;
    ms = timeMs;
    limit = maxNodes;
    path = std::move(h);
    if (path.empty() || path.back() != b.key())
      path.push_back(b.key());
    Result out;
    List l = b.legal();
    if (!l.n) {
      out.score = b.check(b.turn) ? -MATE : 0;
      return out;
    }
    out.best = l.moves[0];
    if (b.draw(path))
      return out;
    for (int d = 1; d <= min(depth, 80); d++) {
      Move m;
      int width = advanced && d >= 5 ? 35 : INF;
      int lo = max(-INF, out.score - width), hi = min(INF, out.score + width);
      int score = search(b, d, lo, hi, 0, m);
      if (!stop && (score <= lo || score >= hi))
        score = search(b, d, -INF, INF, 0, m);
      if (stop)
        break;
      out = {m, score, d, nodes, elapsed()};
      if (report)
        report(out);
      if (abs(score) > 30000 || (ms && elapsed() * 2 >= ms))
        break;
    }
    out.nodes = nodes;
    out.ms = elapsed();
    return out;
  }
};
} // namespace rook
