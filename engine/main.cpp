#include "search.hpp"
#include <cstring>
#include <mutex>
#include <thread>
mutex output;
using namespace rook;
string status(const Board &b, const vector<Key> &h) {
  if (!b.legal().n)
    return b.check(b.turn) ? "Checkmate" : "Stalemate";
  if (b.draw(h))
    return "Draw";
  return b.check(b.turn) ? "Check" : "Playing";
}
int main(int argc, char **argv) {
  try {
    Weights w = argc > 2 && string(argv[1]) == "--weights" ? load(argv[2]) : base;
    if (argc > 1 && string(argv[1]) == "--notation") {
      Board b;
      for (int i = 2; i < argc; i++) {
        Move m = b.parse(argv[i]);
        cout << b.san(m) << ' ';
        b = b.next(m);
      }
      cout << endl;
      return 0;
    }
    if (argc > 1 && string(argv[1]) == "--board") {
      Board b;
      vector<Key> h{b.key()};
      for (int i = 2; i < argc; i++) {
        b = b.next(b.parse(argv[i]));
        h.push_back(b.key());
      }
      cout << b.fen() << '\n' << status(b, h) << '\n';
      for (auto m : b.legal())
        cout << m.uci() << " ";
      cout << endl;
      return 0;
    }
    if (argc > 1 && string(argv[1]) == "--review") {
      // Re-evaluate material four plies after a candidate across saved games.
      int ply;
      string moves;
      while (cin >> ply && getline(cin, moves)) {
        try {
          istringstream in(moves);
          Board b;
          string token;
          int cost = 0;
          for (int i = 1; i <= ply + 3; i++) {
            if (!(in >> token))
              throw runtime_error("Truncated game");
            auto m = b.parse(token);
            if (i >= ply) {
              int gain = b.capture(m) ? value[abs(b.at(m.b)) ? abs(b.at(m.b)) : P] : 0;
              if (m.p)
                gain += value[m.p] - value[P];
              cost += ((i - ply) % 2 ? 1 : -1) * gain;
            }
            b = b.next(m);
          }
          cout << (cost >= 150) << '\n';
        } catch (...) {
          cout << "0\n";
        }
      }
      return 0;
    }
    if (argc > 1 && string(argv[1]) == "--suite") {
      int solved = 0;
      vector<pair<string, string>> puzzles = {
          {"6k1/5ppp/8/8/8/8/5PPP/4R1K1 w - - 0 1", "e1e8"},
          {"3r2k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1", "d8d1"},
          {"7k/5K2/6Q1/8/8/8/8/8 w - - 0 1", "g6g7 g6g8 g6h6 g6h5"},
          {"4k3/8/8/3q4/8/2N5/8/4K3 w - - 0 1", "c3d5"},
          {"rnbqkb1r/pppp1ppp/5n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4", "h5f7"},
          {"rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq g3 0 2", "d8h4"},

      };

      for (auto &[fen, solution] : puzzles) {
        Search s(w);
        auto r = s.think(Board(fen), {}, 6, 50000, 0);
        cout << r.best.uci() << " " << r.depth << " " << r.nodes << endl;
        solved += solution.find(r.best.uci()) != string::npos;
      }
      Search s(w);
      s.advanced = argc < 3 || string(argv[2]) != "classic";
      s.nullPruning = argc >= 3 && string(argv[2]) == "null-probe";
      auto r = s.think(Board(), {}, 7, 0, 0);
      cout << "suite " << solved << " " << puzzles.size() << " " << r.nodes << " "
           << max(1LL, (long long)s.elapsed()) << " " << r.best.uci() << endl;
      return solved == int(puzzles.size()) ? 0 : 1;
    }
    Board board;
    vector<Key> h{board.key()};
    Search s(w);
    thread worker;
    auto join = [&]() {
      if (worker.joinable()) {
        s.stop = true;
        worker.join();
      }
    };
    string line;
    bool finite = false;
    while (getline(cin, line)) {
      istringstream in(line);
      string cmd, token;
      in >> cmd;
      if (cmd == "uci") {
        lock_guard guard(output);
        cout << "id name Ember 1.0\nid author Ember Project\nuciok" << endl;
      } else if (cmd == "isready") {
        lock_guard guard(output);
        cout << "readyok" << endl;
      } else if (cmd == "quit")
        break;
      else if (cmd == "stop")
        join();
      else if (cmd == "ucinewgame") {
        join();
        board = Board();
        h = {board.key()};
        fill(s.table.begin(), s.table.end(), Record{});
        memset(s.history, 0, sizeof s.history);
        memset(s.killers, 0, sizeof s.killers);
      } else if (cmd == "position") {
        join();
        try {
          in >> token;
          Board tmp;
          if (token == "fen") {
            string fen;
            for (int i = 0; i < 6; i++) {
              if (!(in >> token))
                throw runtime_error("Incomplete FEN");
              fen += token + " ";
            }
            tmp = Board(fen);
          } else if (token != "startpos")
            throw runtime_error("Invalid position");
          vector<Key> keys{tmp.key()};
          if (in >> token) {
            if (token != "moves")
              throw runtime_error("Expected moves");
            while (in >> token) {
              tmp = tmp.next(tmp.parse(token));
              keys.push_back(tmp.key());
            }
          }
          board = tmp;
          h = keys;
        } catch (exception &e) {
          cout << "info string " << e.what() << endl;
        }
      } else if (cmd == "go") {
        join();
        int depth = 80;
        long long count = 0, ms = 0, clock = -1, inc = 0, mtg = 28;
        string side = board.turn > 0 ? "w" : "b";
        while (in >> token) {
          if (token == "depth")
            in >> depth;
          else if (token == "nodes")
            in >> count;
          else if (token == "movetime")
            in >> ms;
          else if (token == side + "time")
            in >> clock;
          else if (token == side + "inc")
            in >> inc;
          else if (token == "movestogo")
            in >> mtg;
        }
        if (clock >= 0 && !ms)
          ms = max(1LL, min(clock / 3, clock / max(1LL, mtg) + inc * 3 / 4) - 5);
        finite = count > 0 || ms > 0 || depth < 80;
        s.stop = false;
        worker = thread([&, depth, count, ms] {
          auto r = s.think(board, h, depth, count, ms, [](Result x) {
            lock_guard guard(output);
            auto &out = cout;
            out << "info depth " << x.depth << " score ";
            if (abs(x.score) > 30000)
              out << "mate "
                  << (x.score > 0 ? 1 : -1) * ((MATE - abs(x.score) + 1) / 2);
            else
              out << "cp " << x.score;
            out << " nodes " << x.nodes << " time " << x.ms << " pv " << x.best.uci()
                << endl;
          });
          lock_guard guard(output);
          cout << "bestmove " << r.best.uci() << endl;
        });
      }
    }
    if (worker.joinable() && cin.eof() && finite)
      worker.join();
    else
      join();
  } catch (exception &e) {
    cerr << e.what() << endl;
    return 1;
  }
}
