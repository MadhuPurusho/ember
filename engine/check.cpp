#include "board.hpp"
#include <iostream>
using namespace rook;
void require(bool ok, string message) {
  if (!ok)
    throw runtime_error(message);
}
int main() {
  for (auto [fen, expected] : vector<pair<string, long long>>{
           {start, 197281},
           {"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - "
            "0 1",
            4085603},
           {"8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 43238},
           {"r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 422333},
           {"rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 2103487},
           {"r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - "
            "- 0 10",
            3894594}}) {
    Board b(fen);
    require(b.fen() == fen, "FEN round trip");
    auto n = perft(b, 4);
    cout << n << endl;
    require(n == expected, fen);
    for (auto m : b.legal()) {
      auto x = b.next(m);
      require(x.key() == Board(x.fen()).key(), "Incremental key");
    }
  }
  Board b;
  vector<Key> h = {b.key()};
  for (int i = 0; i < 2; i++)
    for (string s : {"g1f3", "g8f6", "f3g1", "f6g8"}) {
      b = b.next(b.parse(s));
      h.push_back(b.key());
    }
  require(b.draw(h), "Repetition");
  require(Board("8/8/8/8/8/K7/8/k6R b - - 100 98").draw({}), "Fifty moves");
  require(Board("k7/8/1QK5/8/8/8/8/8 b - - 0 1").legal().n == 0, "Stalemate");
  require(Board("k7/1Q6/2K5/8/8/8/8/8 b - - 0 1").check(-1), "Mate");
  require(Board("k7/8/2K5/8/8/8/8/8 b - - 0 1").dead(), "Dead position");
  Board castle("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1");
  require(castle.san(castle.parse("e1c1")) == "O-O-O", "Castle notation");
  Board pinned("7k/8/8/r4pPK/8/8/8/8 w - f6 0 1");
  require(pinned.key() == Board("7k/8/8/r4pPK/8/8/8/8 w - - 0 1").key(),
          "Pinned ep key");
  for (auto m : pinned.legal())
    require(m.uci() != "g5f6", "Pinned capture");
  Board promo("7k/P7/8/8/8/8/8/1K6 w - - 0 1");
  require(promo.san(promo.parse("a7a8r")) == "a8=R+", "Underpromotion");
  Board mate;
  for (string m : {"f2f3", "e7e5", "g2g4"})
    mate = mate.next(mate.parse(m));
  require(mate.san(mate.parse("d8h4")) == "Qh4#", "Mate notation");
  cout << "Rules passed\n";
}
