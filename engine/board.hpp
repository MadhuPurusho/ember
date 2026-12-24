#pragma once
#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
using namespace std;
namespace rook {
using Key = uint64_t;
constexpr int P = 1, N = 2, B = 3, R = 4, Q = 5, K = 6;
constexpr int dirs[] = {1, -1, 16, -16, 15, -15, 17, -17};
constexpr int jumps[] = {14, -14, 18, -18, 31, -31, 33, -33};
constexpr int value[] = {0, 100, 320, 335, 505, 940, 20000};
const string pieces = " pnbrqk";
const string start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
inline bool valid(int s) {
  return !(s & 0x88);
}
inline string name(int s) {
  return {char('a' + s % 16), char('1' + s / 16)};
}
inline int square(string s) {
  if (s.size() != 2 || s[0] < 'a' || s[0] > 'h' || s[1] < '1' || s[1] > '8')
    throw runtime_error("Invalid square");
  return s[0] - 'a' + 16 * (s[1] - '1');
}
inline Key mix(Key n) {
  n += 0x9e3779b97f4a7c15ULL;
  n = (n ^ (n >> 30)) * 0xbf58476d1ce4e5b9ULL;
  n = (n ^ (n >> 27)) * 0x94d049bb133111ebULL;
  return n ^ (n >> 31);
}
struct Move {
  int a = 0, b = 0, p = 0;
  bool operator==(const Move &) const = default;
  string uci() const {
    return a == b ? "0000" : name(a) + name(b) + (p ? string(1, pieces[p]) : "");
  }
};
struct List {
  Move moves[256];
  int n = 0;
  void add(int a, int b, int p = 0) {
    if (n >= 256)
      throw runtime_error("Too many moves");
    moves[n++] = {a, b, p};
  }
  Move *begin() {
    return moves;
  }
  Move *end() {
    return moves + n;
  }
};
// Files 8..15 in each row are off-board sentinels. Each child owns a
// snapshot so unwinding a variation restores all rule and hash state.
struct Board {
  int8_t cells[128] = {};
  int turn = 1, rights = 0, ep = -1, half = 0, full = 1, king[2] = {-1, -1};
  Key hash = 0;
  int at(int s) const {
    return valid(s) ? cells[s] : 0;
  }
  void put(int s, int t) {
    if (cells[s])
      hash ^= mix(s * 16 + cells[s] + 7);
    cells[s] = t;
    if (t)
      hash ^= mix(s * 16 + t + 7);
  }
  explicit Board(string fen = start) {
    istringstream in(fen);
    string pos, side, castle, target;
    if (!(in >> pos >> side >> castle >> target) || (side != "w" && side != "b"))
      throw runtime_error("Invalid FEN");
    in >> half >> full;
    if (half < 0 || half > 100000 || full < 1 || full > 1000000)
      throw runtime_error("Invalid counters");
    turn = side == "w" ? 1 : -1;
    int rank = 7, file = 0;
    int counts[2] = {};
    for (char ch : pos) {
      if (ch == '/') {
        if (file != 8 || --rank < 0)
          throw runtime_error("Invalid rank");
        file = 0;
        continue;
      }
      if (ch >= '1' && ch <= '8') {
        file += ch - '0';
        continue;
      }
      auto i = pieces.find(tolower((unsigned char)ch));
      if (i == string::npos || file >= 8 || (i == P && (rank == 0 || rank == 7)))
        throw runtime_error("Invalid piece");
      int s = rank * 16 + file++, color = isupper((unsigned char)ch) ? 1 : -1;
      if (++counts[color < 0] > 16)
        throw runtime_error("Too many pieces");
      put(s, color * int(i));
      if (i == K) {
        if (king[color < 0] != -1)
          throw runtime_error("Duplicate king");
        king[color < 0] = s;
      }
    }
    if (rank || file != 8 || king[0] < 0 || king[1] < 0)
      throw runtime_error("Incomplete board");
    for (int i = 0; i < 4; i++)
      if (castle.find("KQkq"[i]) != string::npos)
        rights |= 1 << i;
    if (target != "-") {
      ep = square(target);
      if (ep / 16 != (turn > 0 ? 5 : 2) || at(ep) || at(ep - turn * 16) != -turn * P)
        throw runtime_error("Invalid en passant");
    }
    if (check(-turn))
      throw runtime_error("Illegal king position");
  }
  string fen() const {
    string f;
    for (int r = 7; r >= 0; r--) {
      int empty = 0;
      for (int x = 0; x < 8; x++) {
        int t = at(r * 16 + x);
        if (!t) {
          empty++;
          continue;
        }
        if (empty)
          f += char('0' + empty);
        empty = 0;
        f += t > 0 ? toupper(pieces[t]) : pieces[-t];
      }
      if (empty)
        f += char('0' + empty);
      if (r)
        f += '/';
    }
    f += turn > 0 ? " w " : " b ";
    if (!rights)
      f += '-';
    for (int i = 0; i < 4; i++)
      if (rights & (1 << i))
        f += "KQkq"[i];
    return f + " " + (ep < 0 ? "-" : name(ep)) + " " + to_string(half) + " " +
           to_string(full);
  }
  bool check(int color) const {
    return attacked(king[color < 0], -color);
  }
  bool attacked(int s, int c) const {
    if (at(s - 16 * c + 1) == c * P || at(s - 16 * c - 1) == c * P)
      return true;
    for (int d : jumps)
      if (at(s + d) == c * N)
        return true;
    for (int i = 0; i < 8; i++) {
      int d = dirs[i], b = s + d;
      if (at(b) == c * K)
        return true;
      while (valid(b) && !cells[b])
        b += d;
      int t = at(b) * c;
      if (t == Q || t == (i < 4 ? R : B))
        return true;
    }
    return false;
  }
  bool capture(Move m) const {
    return at(m.b) || (abs(at(m.a)) == P && m.b == ep);
  }
  Board next(Move m) const {
    Board x = *this;
    int a = m.a, b = m.b, t = at(a), k = abs(t);
    x.half = (k == P || at(b)) ? 0 : half + 1;
    x.full += turn < 0;
    x.turn = -turn;
    x.ep = -1;
    if (k == P) {
      if (b == ep)
        x.put(b - 16 * turn, 0);
      if (abs(a - b) == 32)
        x.ep = (a + b) / 2;
    }
    if (k == K) {
      x.king[turn < 0] = b;
      x.rights &= turn > 0 ? 12 : 3;
      if (abs(b - a) == 2) {
        x.put(a + (b > a ? 3 : -4), 0);
        x.put((a + b) / 2, R * turn);
      }
    }
    if (rights) {
      if (a == 0 || b == 0)
        x.rights &= ~2;
      if (a == 7 || b == 7)
        x.rights &= ~1;
      if (a == 112 || b == 112)
        x.rights &= ~8;
      if (a == 119 || b == 119)
        x.rights &= ~4;
    }
    x.put(a, 0);
    x.put(b, m.p ? m.p * turn : t);
    return x;
  }
  Key key() const {
    int target = 0;
    if (ep >= 0)
      for (int a : {ep - turn * 16 + 1, ep - turn * 16 - 1})
        if (at(a) == turn * P && !next({a, ep}).check(turn))
          target = ep;
    return hash ^ mix(4096 + rights + 16 * (turn < 0) + 32 * target);
  }
  void generate(List &l, bool tactical = false) const {
    for (int a = 0; a < 120; a++) {
      if (!valid(a)) {
        a += 7;
        continue;
      }
      int t = cells[a] * turn;
      if (t <= 0)
        continue;
      if (t == P) {
        int f = turn * 16, b = a + f;
        auto pawn = [&](int z) {
          if (z / 16 == 0 || z / 16 == 7) {
            for (int p : {Q, N, B, R})
              l.add(a, z, p);
          } else
            l.add(a, z);
        };
        if (!at(b)) {
          if (!tactical || b / 16 == 0 || b / 16 == 7)
            pawn(b);
          if (!tactical && a / 16 == (turn > 0 ? 1 : 6) && !at(b + f))
            l.add(a, b + f);
        }
        for (int z : {b + 1, b - 1})
          if (valid(z) && (at(z) * turn < 0 || z == ep))
            pawn(z);
        continue;
      }
      if (t == K && !tactical && rights && a == (turn > 0 ? 4 : 116) && !check(turn)) {
        int mask = rights >> (turn > 0 ? 0 : 2);
        if ((mask & 1) && at(a + 3) == turn * R && !at(a + 1) && !at(a + 2) &&
            !attacked(a + 1, -turn))
          l.add(a, a + 2);
        if ((mask & 2) && at(a - 4) == turn * R && !at(a - 1) && !at(a - 2) &&
            !at(a - 3) && !attacked(a - 1, -turn))
          l.add(a, a - 2);
      }
      for (int i = t == B ? 4 : 0; i < (t == R ? 4 : 8); i++) {
        int d = t == N ? jumps[i] : dirs[i];
        for (int b = a + d; valid(b); b += d) {
          if (cells[b] * turn > 0)
            break;
          if (!tactical || cells[b])
            l.add(a, b);
          if (cells[b] || t == N || t == K)
            break;
        }
      }
    }
  }
  bool hasLegal() const {
    List l;
    generate(l);
    for (auto m : l)
      if (!next(m).check(turn))
        return true;
    return false;
  }
  List legal() const {
    List l;
    generate(l);
    int n = 0;
    for (Move m : l)
      if (!next(m).check(turn))
        l.moves[n++] = m;
    l.n = n;
    return l;
  }
  string san(Move m) const {
    int t = abs(at(m.a));
    string out;
    if (t == K && abs(m.a - m.b) == 2)
      out = m.b > m.a ? "O-O" : "O-O-O";
    else {
      if (t != P) {
        out += toupper(pieces[t]);
        bool file = false, rank = false, ambiguous = false;
        for (auto other : legal())
          if (other.b == m.b && other.a != m.a && at(other.a) == at(m.a)) {
            ambiguous = true;
            file |= other.a % 16 == m.a % 16;
            rank |= other.a / 16 == m.a / 16;
          }
        if (ambiguous) {
          if (!file || rank)
            out += name(m.a)[0];
          if (file)
            out += name(m.a)[1];
        }
      } else if (capture(m))
        out += name(m.a)[0];
      if (capture(m))
        out += 'x';
      out += name(m.b);
      if (m.p) {
        out += '=';
        out += toupper(pieces[m.p]);
      }
    }
    Board child = next(m);
    if (child.check(child.turn))
      out += child.hasLegal() ? "+" : "#";
    return out;
  }
  Move parse(const string &s) const {
    for (auto m : legal())
      if (m.uci() == s)
        return m;
    throw runtime_error("Illegal move " + s);
  }
  bool dead() const {
    int knights = 0, colors = 0;
    for (int a = 0; a < 120; a++) {
      int t = abs(cells[a]);
      if (t == P || t == R || t == Q)
        return false;
      if (t == N)
        knights++;
      if (t == B)
        colors |= 1 << ((a + a / 16) & 1);
    }
    return knights ? knights == 1 && !colors : colors != 3;
  }
  bool draw(const vector<Key> &hist) const {
    return half >= 100 || dead() || count(hist.begin(), hist.end(), key()) >= 3;
  }
};
inline long long perft(const Board &b, int d) {
  if (!d)
    return 1;
  long long n = 0;
  List list;
  b.generate(list);
  for (auto m : list) {
    Board x = b.next(m);
    if (!x.check(b.turn))
      n += perft(x, d - 1);
  }
  return n;
}
} // namespace rook
