#include "pgn.hpp"
#include "search.hpp"
#include <atomic>
#include <fcntl.h>
#include <filesystem>
#include <mutex>
#include <poll.h>
#include <random>
#include <set>
#include <signal.h>
#include <sys/file.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
using namespace rook;
namespace fs = filesystem;
string quoteJS(string s) {
  string out = "\"";
  for (unsigned char c : s) {
    if (c < 32)
      out += ' ';
    else {
      if (c == '"' || c == '\\')
        out += '\\';
      out += c;
    }
  }
  return out + '"';
}
string readOne(string file) {
  ifstream f(file);
  string s;
  getline(f, s);
  return s;
}
void atomicWrite(string path, string data) {
  ofstream f(path + ".tmp");
  f << data << endl;
  f.close();
  if (!f)
    throw runtime_error("Could not save " + path);
  fs::rename(path + ".tmp", path);
}
struct Peer {
  pid_t pid = -1;
  int sendfd = -1, recvfd = -1;
  string buf, id;
  void send(string cmd) {
    cmd += '\n';
    if (write(sendfd, cmd.data(), cmd.size()) != (ssize_t)cmd.size())
      throw runtime_error("Opponent disconnected");
  }
  string until(string prefix) {
    auto end = Clock::now() + chrono::seconds(20);
    while (Clock::now() < end) {
      auto n = buf.find('\n');
      if (n != string::npos) {
        string line = buf.substr(0, n);
        buf.erase(0, n + 1);
        if (!line.empty() && line.back() == '\r')
          line.pop_back();
        if (line.starts_with("id name "))
          id = line.substr(8);
        if (line.starts_with(prefix))
          return line.substr(prefix.size());
        continue;
      }
      pollfd p{recvfd, POLLIN, 0};
      if (poll(&p, 1, 250) <= 0)
        continue;
      char bytes[4096];
      int len = read(recvfd, bytes, sizeof bytes);
      if (len <= 0 || buf.size() > 1000000)
        throw runtime_error("Opponent failed to respond");
      buf.append(bytes, len);
    }
    throw runtime_error("Opponent timeout");
  }
  void launch(string file) {
    int a[2], b[2];
    if (pipe(a) || pipe(b))
      throw runtime_error("Pipe failure");
    pid = fork();
    if (pid < 0)
      throw runtime_error("Launch failed");
    if (!pid) {
      signal(SIGTERM, SIG_DFL);
      signal(SIGINT, SIG_DFL);
      dup2(a[0], 0);
      dup2(b[1], 1);
      close(a[0]);
      close(a[1]);
      close(b[0]);
      close(b[1]);
      execl(file.c_str(), file.c_str(), (char *)nullptr);
      _exit(127);
    }
    close(a[0]);
    close(b[1]);
    sendfd = a[1];
    recvfd = b[0];
    send("uci");
    until("uciok");
    if (id.empty())
      throw runtime_error("Missing UCI name");
  }
  void reset(int rating) {
    if (id == "Stockfish 17") {
      send("setoption name Threads value 1");
      send("setoption name Hash value 16");
      send(string("setoption name UCI_LimitStrength value ") +
           (rating ? "true" : "false"));
      if (rating)
        send("setoption name UCI_Elo value " + to_string(rating));
    }
    send("ucinewgame");
    send("isready");
    until("readyok");
  }
  string play(string moves, int budget) {
    send("position startpos moves " + moves);
    send("go nodes " + to_string(budget));
    string s = until("bestmove ");
    return s.substr(0, s.find(' '));
  }
  ~Peer() {
    if (pid > 0) {
      close(sendfd);
      close(recvfd);
      kill(pid, SIGTERM);
      waitpid(pid, nullptr, 0);
    }
  }
};
// Each family reserves its own line. Small balanced continuations are
// selected before the pair so both players see exactly the same position.
const vector<string> book = {"e2e4 e7e5 g1f3 b8c6 f1b5 a7a6",
                             "e2e4 e7e5 g1f3 b8c6 f1c4 f8c5",
                             "e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6",
                             "e2e4 c7c5 g1f3 b8c6 d2d4 c5d4 f3d4 e7e6",
                             "e2e4 e7e6 d2d4 d7d5 b1c3 g8f6",
                             "e2e4 c7c6 d2d4 d7d5 b1c3 d5e4 c3e4 c8f5",
                             "d2d4 d7d5 c2c4 e7e6 b1c3 g8f6",
                             "d2d4 d7d5 c2c4 c7c6 g1f3 g8f6",
                             "d2d4 g8f6 c2c4 g7g6 b1c3 f8g7",
                             "d2d4 g8f6 c2c4 e7e6 b1c3 f8b4",
                             "c2c4 e7e5 b1c3 g8f6 g2g3 d7d5",
                             "g1f3 d7d5 g2g3 g8f6 f1g2 e7e6",
                             "e2e4 d7d6 d2d4 g8f6 b1c3 g7g6",
                             "d2d4 g8f6 c2c4 e7e6 g1f3 b7b6",
                             "e2e4 e7e5 g1f3 g8f6 f3e5 d7d6 e5f3 f6e4",
                             "c2c4 c7c5 g1f3 g8f6 b1c3 b8c6"};
struct Game {
  Board b;
  string moves;
  vector<Key> keys{b.key()};
  void play(Move m) {
    if (moves.size())
      moves += " ";
    moves += m.uci();
    b = b.next(m);
    keys.push_back(b.key());
  }
  explicit Game(string line) {
    istringstream in(line);
    string s;
    while (in >> s)
      play(b.parse(s));
  }
};
string opening(int index, unsigned seed, int extra) {
  Game g(book.at(index));
  mt19937 rng(seed);
  Search s;
  for (int k = 0; k < extra; k++) {
    vector<pair<int, Move>> ranked;
    for (auto m : g.b.legal()) {
      Board x = g.b.next(m);
      s.stop = false;
      auto r = s.think(x, {}, 2, 1000, 0);
      ranked.push_back({-r.score, m});
    }
    sort(ranked.begin(), ranked.end(),
         [](auto a, auto b) { return a.first > b.first; });
    int n = 1;
    while (n < min(6, int(ranked.size())) && ranked[n].first >= ranked[0].first - 35)
      n++;
    g.play(ranked[rng() % n].second);
  }
  return g.moves;
}
struct Sample {
  Features f;
  double result;
};
using Data = vector<Sample>;
double predict(double cp) {
  return 1 / (1 + exp(-cp / 190));
}
double loss(const Data &data, const Weights &w) {
  double total = 0;
  for (const auto &v : data) {
    double err = predict(v.f.score(w)) - v.result;
    total += err * err;
  }
  return total / max<size_t>(1, data.size());
}
Weights tune(const Data &data, Weights w) {
  // Coordinate descent on game outcome error, with bounded steps per run.
  for (double scale : {1., .5, .25})
    for (int i = 0; i < int(w.size()); i++) {
      double best = loss(data, w);
      Weights choice = w;
      for (int sign : {-1, 1}) {
        Weights trial = w;
        trial[i] += scale * sign * (i < 4 ? 8 : 2);
        if (abs(trial[i] - base[i]) > (i < 4 ? 60 : 12))
          continue;
        double e = loss(data, trial);
        if (e < best) {
          choice = trial;
          best = e;
        }
      }
      w = choice;
    }
  return w;
}
string weightsText(Weights w) {
  ostringstream out;
  for (double v : w)
    out << v << ' ';
  return out.str();
}
struct Score {
  int wins = 0, losses = 0, draws = 0;
  vector<pair<int, double>> pairs;
  map<int, array<int, 3>> byAnchor;
  void add(double x, int anchor = 0) {
    int result = x == 1 ? 0 : x == 0 ? 2 : 1;
    if (result == 0)
      wins++;
    else if (result == 2)
      losses++;
    else
      draws++;
    if (anchor > 0)
      byAnchor[anchor][result]++;
  }
  // Fit expected score against the declared local opponent settings.
  // Invert a Wilson score interval using each opening pair as one trial.
  double rating(double z) const {
    double mean = 0;
    for (auto [_, x] : pairs)
      mean += x;
    double n = pairs.size();
    mean /= n;
    double target =
        (mean + z * z / (2 * n) + z * sqrt((mean * (1 - mean) + z * z / (4 * n)) / n)) /
        (1 + z * z / n);
    double lo = -5000, hi = 7000;
    for (int i = 0; i < 60; i++) {
      double r = (lo + hi) / 2, total = 0;
      for (auto [anchor, _] : pairs)
        total += 1 / (1 + pow(10., (anchor - r) / 400));
      if (total / n < target)
        lo = r;
      else
        hi = r;
    }
    return (lo + hi) / 2;
  }
  string report() const {
    ostringstream out;
    out << ",\"wins\":" << wins << ",\"losses\":" << losses << ",\"draws\":" << draws;
    if (pairs.size() >= 4 && wins + draws && losses + draws) {
      out << ",\"rating\":" << round(rating(0)) << ",\"low\":" << floor(rating(-1.96))
          << ",\"high\":" << ceil(rating(1.96));
    }
    if (!byAnchor.empty()) {
      out << ",\"anchors\":[";
      bool first = true;
      for (const auto &[anchor, result] : byAnchor) {
        if (!first)
          out << ',';
        first = false;
        out << "{\"anchor\":" << anchor << ",\"wins\":" << result[0]
            << ",\"draws\":" << result[1] << ",\"losses\":" << result[2] << '}';
      }
      out << ']';
    }
    return out.str();
  }
};
struct Highlight {
  string before, uci, reply, kind;
  int ply = 0;
};
string describe(Highlight h) {
  return ",\"highlight\":" + quoteJS(h.kind) + ",\"position\":" + quoteJS(h.before) +
         ",\"move\":" + quoteJS(h.uci) + ",\"reply\":" + quoteJS(h.reply) +
         ",\"ply\":" + to_string(h.ply);
}
void trimGameArchive() {
  vector<fs::path> logs;
  for (const auto &entry : fs::directory_iterator(fs::current_path()))
    if (entry.is_regular_file() && entry.path().extension() == ".jsonl")
      logs.push_back(entry.path());
  sort(logs.begin(), logs.end(), [](const fs::path &a, const fs::path &b) {
    return a.filename().string() > b.filename().string();
  });

  constexpr size_t maxStoredHighlights = 8;
  size_t kept = 0;
  for (const auto &path : logs) {
    if (kept == maxStoredHighlights) {
      fs::remove(path);
      continue;
    }
    ifstream input(path);
    vector<string> highlights;
    string line;
    while (getline(input, line)) {
      bool won = false;
      auto scoreField = line.find("\"score\":");
      if (scoreField != string::npos)
        try {
          won = stod(line.substr(scoreField + 8)) == 1;
        } catch (const exception &) {
        }
      bool tagged =
          line.find("\"highlight\":\"Sacrifice · rechecked\"") != string::npos ||
          line.find("\"highlight\":\"Forced mate\"") != string::npos;
      if (won && tagged && kept < maxStoredHighlights) {
        highlights.push_back(line);
        kept++;
      }
    }
    if (highlights.empty()) {
      fs::remove(path);
      continue;
    }
    ofstream output(path.string() + ".tmp", ios::trunc);
    for (const auto &record : highlights)
      output << record << '\n';
    output.close();
    if (!output)
      throw runtime_error("Could not trim game archive");
    fs::rename(path.string() + ".tmp", path);
  }
}
struct Outcome {
  double white;
  string reason;
};
Outcome play(Game &g, Weights first, Weights second, int color, Peer *peer, int budget,
             Data *data, Highlight &highlight, long long &nodes, bool classic,
             bool previous) {
  Search a(first), b(second);
  b.advanced = !classic;
  a.nullPruning = previous;
  vector<Features> samples;
  vector<pair<Highlight, int>> offers;
  vector<int> material(g.keys.size(), 0);
  auto finish = [&](double white, string reason) {
    if (data && reason != "Move cap")
      for (auto &v : samples)
        data->push_back({v, white});
    if ((color > 0 ? white : 1 - white) != 1)
      highlight = {};
    else {
      for (auto &[h, at] : offers)
        if (at + 3 < int(material.size()) && h.reply.size() &&
            material[at + 3] <= material[at - 1] - 150) {
          Board root(h.before);
          Search audit(first);
          auto verify = audit.think(root, {}, 12, max(30000, 3 * budget), 0);
          if (verify.best.uci() == h.uci && verify.score >= 0 && verify.depth >= 4) {
            h.kind = "Sacrifice · rechecked";
            highlight = h;
            break;
          }
        }
    }
    return Outcome{white, reason};
  };
  for (int ply = 0; ply < 400; ply++) {
    Board &pos = g.b;
    int balance = 0;
    for (int piece : pos.cells)
      balance += piece > 0 ? value[piece] : -value[-piece];
    material.resize(g.keys.size());
    material.back() = color * balance;
    auto l = pos.legal();
    if (!l.n)
      return pos.check(pos.turn) ? finish(pos.turn > 0 ? 0 : 1, "Mate")
                                 : finish(.5, "Stalemate");
    if (pos.draw(g.keys))
      return finish(.5, pos.dead()        ? "Material"
                        : pos.half >= 100 ? "Fifty moves"
                                          : "Repetition");
    bool ours = pos.turn == color;
    Move m;
    Result r;
    if (!ours && peer)
      m = pos.parse(peer->play(g.moves, budget));
    else {
      Search &s = ours ? a : b;
      s.stop = false;
      r = s.think(pos, g.keys, 40, budget, 0);
      nodes += r.nodes;
      m = r.best;
      if (data && ply % 5 == 0 && !pos.check(pos.turn) && !pos.capture(m) &&
          abs(r.score) < 2000)
        samples.emplace_back(pos);
    }
    if (ours) {
      if (r.score > MATE - 20 && highlight.kind.empty())
        highlight = {pos.fen(), m.uci(), "", "Forced mate", int(g.keys.size())};
      int diff = value[abs(pos.at(m.a))] - value[abs(pos.at(m.b))];
      if (diff >= 150 && abs(pos.at(m.a)) != K && r.score >= 0 && r.score < 30000 &&
          pos.next(m).attacked(m.b, -color)) {
        offers.push_back(
            {{pos.fen(), m.uci(), "", "Sacrifice candidate", int(g.keys.size())},
             int(g.keys.size())});
      }
    } else {
      if (!offers.empty()) {
        auto &[h, at] = offers.back();
        if (at + 1 == int(g.keys.size()) && name(m.b) == h.uci.substr(2))
          h.reply = m.uci();
      }
      if (highlight.kind.size() && highlight.reply.empty())
        highlight.reply = m.uci();
    }
    g.play(m);
  }
  return finish(.5, "Move cap");
}

volatile sig_atomic_t stopped = 0;
void interrupt(int) {
  stopped = 1;
}
#ifndef BUILD_ID
#define BUILD_ID "dev"
#endif
int main(int argc, char **argv) {
  try {
    if (argc < 3)
      throw runtime_error(
          "Usage: arena RUNS "
          "train|train-sf|train-pgn|screen|validate|pool|stockfish|torch|baseline|"
          "previous [opponent]");
    string binary = argc >= 4 ? fs::absolute(argv[3]).string() : "";
    fs::create_directories(argv[1]);
    fs::current_path(argv[1]);
    int lock = open("active.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB))
      throw runtime_error("Run folder busy");
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, interrupt);
    signal(SIGINT, interrupt);
    string mode = argv[2];
    bool train = mode == "train" || mode == "train-sf" || mode == "train-pgn";
    bool selfPlay = mode == "train", trainSF = mode == "train-sf";
    bool trainPGN = mode == "train-pgn";
    bool screen = mode == "screen", validate = mode == "validate",
         pool = mode == "pool", classic = mode == "baseline",
         previous = mode == "previous";
    bool external = pool || mode == "stockfish" || mode == "torch" || trainSF;
    if (!external && !train && !screen && !validate && !classic && !previous)
      throw runtime_error("Unknown run type");
    if (trainPGN && argc < 4)
      throw runtime_error("Choose a local PGN file");
    string id = to_string(chrono::duration_cast<chrono::milliseconds>(
                              chrono::system_clock::now().time_since_epoch())
                              .count());
    string champ = readOne("champion"), candidate = readOne("candidate");
    string player = champ;
    if (screen || validate) {
      if (candidate.empty() || readOne(candidate + ".parent") != champ)
        throw runtime_error("Train a candidate first");
      if (fs::exists(candidate + ".build") && readOne(candidate + ".build") != BUILD_ID)
        throw runtime_error("Train a new candidate for this build");
      if (validate && readOne("screened") != candidate)
        throw runtime_error("Candidate must pass a quick check first");
      player = candidate;
    }
    Weights one = load(player.empty() ? "" : player + ".weights"),
            two = load(champ.empty() ? "" : champ + ".weights");
    string foe = previous   ? "Ember without null pruning"
                 : classic  ? "Ember classic"
                 : selfPlay ? "Self-play"
                 : trainSF  ? "Stockfish 17 training"
                 : trainPGN ? "Public PGN training"
                            : "Champion";
    Peer peer;
    if (external) {
      if (argc < 4)
        throw runtime_error("Choose an opponent executable");
      peer.launch(binary);
      foe = peer.id;
      if (mode != "torch" && foe != "Stockfish 17")
        throw runtime_error("Expected Stockfish 17");
      if (mode == "torch" && foe.find("Torch") == string::npos)
        throw runtime_error("Expected a Torch UCI executable");
    }
    int pairs = train ? 100 : validate ? 64 : pool ? 36 : external ? 8 : 12;
    int budget = train ? 1800 : validate || pool || external ? 12000 : 2400;
    int workers = selfPlay && argc >= 4 ? clamp(atoi(argv[3]), 1, 15) : 1;
    unsigned seed = train      ? unsigned(stoull(id))
                    : validate ? 5089
                    : screen   ? 1209
                               : 317;
    utsname machine{};
    uname(&machine);
    string hardware = string(machine.machine) + " / Darwin " + machine.release + " / " +
                      to_string(sysconf(_SC_NPROCESSORS_ONLN)) + " CPUs";
    string meta = "\"id\":" + quoteJS(id) + ",\"mode\":" + quoteJS(mode) +
                  ",\"build\":" + quoteJS("Ember 1.0 · " BUILD_ID) +
                  ",\"player\":" + quoteJS(player.empty() ? "Base" : player) +
                  ",\"champion\":" + quoteJS(champ.empty() ? "Base" : champ) +
                  ",\"opponent\":" + quoteJS(foe) +
                  ",\"machine\":" + quoteJS(hardware) +
                  ",\"threads\":" + to_string(workers) +
                  ",\"budget\":" + to_string(budget) + ",\"seed\":" + to_string(seed) +
                  ",\"total\":" + to_string(trainPGN ? 0 : pairs * 2) +
                  ",\"weights\":" + quoteJS(weightsText(one)) +
                  ",\"otherWeights\":" + quoteJS(external ? "" : weightsText(two));
    if (external)
      meta += ",\"binary\":" + quoteJS(binary) +
              ",\"fingerprint\":" + quoteJS(argc > 4 ? argv[4] : "unspecified");
    Score score;
    Data fit, hold;
    vector<pair<int, string>> archivedHighlights;
    constexpr size_t maxHighlightsPerRun = 2;
    auto retainHighlight = [&](string record, const Highlight &highlight,
                               double score) {
      if (score != 1 || highlight.kind.empty())
        return;
      int rank = highlight.kind.find("Sacrifice") != string::npos ? 2 : 1;
      archivedHighlights.emplace_back(rank, std::move(record));
      stable_sort(archivedHighlights.begin(), archivedHighlights.end(),
                  [](const auto &a, const auto &b) { return a.first > b.first; });
      if (archivedHighlights.size() > maxHighlightsPerRun)
        archivedHighlights.pop_back();
    };
    long long nodes = 0;
    auto started = Clock::now();
    string extra, decision = "Running";
    auto publish = [&]() {
      long long ms =
          chrono::duration_cast<chrono::milliseconds>(Clock::now() - started).count();
      string record = "{" + meta + score.report() + ",\"nodes\":" + to_string(nodes) +
                      ",\"ms\":" + to_string(ms) + ",\"state\":" + quoteJS(decision) +
                      extra + "}";
      atomicWrite(id + ".json", record);
      cout << record << endl;
    };
    publish();
    try {
      set<string> used;
      if (trainPGN) {
        string file = fs::absolute(argv[3]).string();
        auto size = fs::file_size(file);
        if (size > 2ULL * 1024 * 1024)
          throw runtime_error(
              "PGN import is limited to 2 MiB; select a small partial export");
        ifstream in(file, ios::binary);
        if (!in)
          throw runtime_error("Could not open PGN file");
        string text((istreambuf_iterator<char>(in)), istreambuf_iterator<char>());
        auto sourceGames = parsePGN(text);
        if (sourceGames.empty())
          throw runtime_error("No completed PGN games found");
        size_t gameCount = 0;
        for (size_t i = 0; i < sourceGames.size(); i++) {
          const auto &g = sourceGames[i];
          if (g.whiteScore < 0 || g.positions.size() < 9)
            continue;
          gameCount++;
          Data &target = i % 10 == 0 ? hold : fit;
          for (size_t ply = 8; ply < g.positions.size(); ply += 4) {
            target.push_back({Features(g.positions[ply]), g.whiteScore});
            if (fit.size() + hold.size() >= 50000)
              break;
          }
          if (fit.size() + hold.size() >= 50000)
            break;
        }
        if (fit.size() < 100 || hold.size() < 20)
          throw runtime_error("PGN needs at least 100 training and 20 held-out "
                              "positions from completed games");
        extra = ",\"source\":\"PGN import\",\"sourceGames\":" + to_string(gameCount);
      } else if (selfPlay) {
        struct Job {
          int game, color, family;
          string start;
          bool held;
        };
        struct Done {
          string record;
          Highlight highlight;
          Data fit, hold;
          long long nodes = 0;
          double score = 0;
        };
        vector<Job> jobs;
        for (int i = 0; i < pairs; i++) {
          int family = i % 12;
          for (int color : {1, -1}) {
            string line;
            for (unsigned j = 0; j < 100; j++) {
              line = opening(family, seed + i + (color < 0 ? 1000 : 0) + j * 101,
                             color < 0 ? 6 : 4 + (i / 16) * 2);
              if (used.insert(line).second)
                break;
              if (j == 99)
                throw runtime_error("Training suite exhausted");
            }
            jobs.push_back(
                {2 * i + (color > 0 ? 1 : 2), color, family, line, family >= 10});
          }
        }
        vector<Done> done(jobs.size());
        atomic<size_t> next{0};
        auto work = [&] {
          for (;;) {
            size_t index = next.fetch_add(1);
            if (index >= jobs.size() || stopped)
              return;
            const Job &job = jobs[index];
            Game g(job.start);
            Highlight h;
            long long localNodes = 0;
            auto result = play(g, one, two, job.color, nullptr, budget,
                               job.held ? &done[index].hold : &done[index].fit, h,
                               localNodes, false, false);
            done[index].highlight = h;
            done[index].nodes = localNodes;
            // play writes directly to the selected per-game data vector.
            double x = job.color > 0 ? result.white : 1 - result.white;
            done[index].score = x;
            done[index].record =
                "{" + meta + ",\"game\":" + to_string(job.game) +
                ",\"anchor\":0,\"color\":" + to_string(job.color) +
                ",\"score\":" + to_string(x) + ",\"reason\":" + quoteJS(result.reason) +
                ",\"opening\":" + quoteJS(job.start) +
                ",\"moves\":" + quoteJS(g.moves) +
                ",\"held\":" + string(job.held ? "true" : "false") + describe(h) + "}";
          }
        };
        vector<thread> pool;
        for (int i = 0; i < workers; i++)
          pool.emplace_back(work);
        for (auto &t : pool)
          t.join();
        for (size_t i = 0; i < done.size(); i++) {
          if (done[i].record.empty()) {
            decision = "Stopped";
            publish();
            return 0;
          }
          score.add(done[i].score);
          nodes += done[i].nodes;
          fit.insert(fit.end(), done[i].fit.begin(), done[i].fit.end());
          hold.insert(hold.end(), done[i].hold.begin(), done[i].hold.end());
          retainHighlight(done[i].record, done[i].highlight, done[i].score);
          publish();
        }
      } else {
        for (int i = 0; i < pairs; i++) {
          int anchor = pool ? 1800 + 600 * (i % 3) : 0;
          int family = train ? i % 12 : screen || validate ? 12 + i % 4 : i % 16;
          string line;
          for (unsigned j = 0; j < 100; j++) {
            line = opening(family, seed + i + j * 101, 4 + (i / 16) * 2);
            if (used.insert(line).second)
              break;
            if (j == 99)
              throw runtime_error("Opening suite exhausted");
          }
          double sum = 0;
          for (int color : {1, -1}) {
            if (stopped) {
              decision = "Stopped";
              publish();
              return 0;
            }
            Game g(line);
            Highlight h;
            if (external)
              peer.reset(anchor);
            // Two self-play games need different starts to avoid identical
            // samples.
            if (selfPlay && color == -1) {
              for (unsigned j = 0; j < 100; j++) {
                g = Game(opening(family, seed + i + 1000 + j * 101, 6));
                if (used.insert(g.moves).second)
                  break;
                if (j == 99)
                  throw runtime_error("Training suite exhausted");
              }
            }
            string startMoves = g.moves;
            bool held = family >= 10;
            auto result = play(g, one, two, color, external ? &peer : nullptr, budget,
                               train ? (held ? &hold : &fit) : nullptr, h, nodes,
                               classic, previous);
            double x = color > 0 ? result.white : 1 - result.white;
            score.add(x, pool ? anchor : 0);
            sum += x;
            string record =
                "{" + meta + ",\"game\":" + to_string(2 * i + (color > 0 ? 1 : 2)) +
                ",\"anchor\":" + to_string(anchor) + ",\"color\":" + to_string(color) +
                ",\"score\":" + to_string(x) + ",\"reason\":" + quoteJS(result.reason) +
                ",\"opening\":" + quoteJS(startMoves) +
                ",\"moves\":" + quoteJS(g.moves) +
                ",\"held\":" + string(train && held ? "true" : "false") + describe(h) +
                "}";
            retainHighlight(std::move(record), h, x);
            if (color < 0 && !train)
              score.pairs.push_back({anchor, sum / 2});
            publish();
          }
        }
      }
      if (stopped) {
        decision = "Stopped";
        publish();
        return 0;
      }
      decision = "Complete";
      if (train) {
        if (fit.empty() || hold.empty())
          throw runtime_error("Insufficient finished training games");
        Weights tuned = tune(fit, one);
        extra = ",\"samples\":" + to_string(fit.size()) +
                ",\"heldOut\":" + to_string(hold.size()) +
                ",\"before\":" + to_string(loss(hold, one)) +
                ",\"after\":" + to_string(loss(hold, tuned)) +
                ",\"fitted\":" + quoteJS(weightsText(tuned));
        atomicWrite(id + ".build", BUILD_ID);
        atomicWrite(id + ".weights", weightsText(tuned));
        atomicWrite(id + ".parent", champ);
        atomicWrite("candidate", id);
        decision = "Candidate ready";
      } else if (screen) {
        bool pass = score.wins >= score.losses;
        atomicWrite("screened", pass ? candidate : "");
        decision = pass ? "Screen passed" : "Screen failed";
      } else if (validate) {
        bool pass = score.rating(-1.96) > 0;
        if (pass)
          atomicWrite("champion", candidate);
        decision = pass ? "Promoted" : "Champion retained";
        atomicWrite("screened", "");
      }
      if (!archivedHighlights.empty()) {
        ofstream games(id + ".jsonl", ios::trunc);
        for (const auto &[_, record] : archivedHighlights)
          games << record << '\n';
        games.close();
        if (!games)
          throw runtime_error("Game highlight archive write failed");
      }
      trimGameArchive();
      publish();
    } catch (exception &e) {
      decision = "Failed";
      extra = ",\"error\":" + quoteJS(e.what());
      publish();
      throw;
    }
  } catch (exception &e) {
    cerr << e.what() << endl;
    return 1;
  }
}
