#pragma once
#include "board.hpp"
#include <map>

namespace rook {
// A PGN game keeps the initial position and each position reached by its main
// line. whiteScore is 1, 0.5, or 0 from White's point of view.
struct PGNGame {
  map<string, string> headers;
  vector<Board> positions;
  vector<Move> moves;
  double whiteScore = -1;
  string result;
};

inline string pgnTrim(string s) {
  auto first = s.find_first_not_of(" \t\r\n");
  if (first == string::npos)
    return "";
  return s.substr(first, s.find_last_not_of(" \t\r\n") - first + 1);
}

inline string pgnSanKey(string s) {
  s.erase(remove_if(s.begin(), s.end(),
                    [](unsigned char c) {
                      return c == '!' || c == '?' || c == '+' || c == '#';
                    }),
          s.end());
  replace(s.begin(), s.end(), '0', 'O');
  if (s.size() >= 4 && s.substr(s.size() - 4) == "e.p.")
    s.erase(s.size() - 4);
  return s;
}

inline Move parseSAN(const Board &b, const string &token) {
  string wanted = pgnSanKey(token);
  for (Move m : b.legal())
    if (pgnSanKey(b.san(m)) == wanted)
      return m;
  throw runtime_error("Invalid SAN move: " + token);
}

inline vector<PGNGame> parsePGN(const string &text) {
  vector<PGNGame> games;
  PGNGame game;
  bool hasMoves = false;
  int variation = 0;
  auto finishGame = [&] {
    if (!hasMoves)
      return;
    string result = game.result;
    if (result.empty()) {
      auto it = game.headers.find("Result");
      if (it != game.headers.end())
        result = it->second;
    }
    if (result == "1-0")
      game.whiteScore = 1;
    else if (result == "0-1")
      game.whiteScore = 0;
    else if (result == "1/2-1/2")
      game.whiteScore = 0.5;
    else
      game.whiteScore = -1;
    game.result = result;
    games.push_back(std::move(game));
    game = PGNGame{};
    hasMoves = false;
  };

  for (size_t i = 0; i < text.size();) {
    unsigned char c = text[i];
    if (isspace(c)) {
      ++i;
      continue;
    }
    if (!variation && c == '[') {
      if (hasMoves)
        finishGame();
      size_t end = text.find(']', i + 1);
      if (end == string::npos)
        throw runtime_error("Unclosed PGN tag");
      string row = pgnTrim(text.substr(i + 1, end - i - 1));
      size_t split = row.find_first_of(" \t");
      if (split == string::npos)
        throw runtime_error("Invalid PGN tag");
      string key = row.substr(0, split), value = pgnTrim(row.substr(split));
      if (value.size() < 2 || value.front() != '"' || value.back() != '"')
        throw runtime_error("Invalid PGN tag value");
      value = value.substr(1, value.size() - 2);
      string unescaped;
      for (size_t k = 0; k < value.size(); k++) {
        if (value[k] == '\\' && k + 1 < value.size())
          ++k;
        unescaped += value[k];
      }
      game.headers[key] = unescaped;
      i = end + 1;
      continue;
    }
    if (c == '{') {
      size_t end = text.find('}', i + 1);
      if (end == string::npos)
        throw runtime_error("Unclosed PGN comment");
      i = end + 1;
      continue;
    }
    if (c == ';') {
      size_t end = text.find('\n', i + 1);
      i = end == string::npos ? text.size() : end + 1;
      continue;
    }
    if (c == '(') {
      ++variation;
      ++i;
      continue;
    }
    if (c == ')') {
      if (variation == 0)
        throw runtime_error("Unmatched PGN variation close");
      --variation;
      ++i;
      continue;
    }
    size_t end = i;
    while (end < text.size() && !isspace((unsigned char)text[end]) &&
           text[end] != '{' && text[end] != '}' && text[end] != '(' &&
           text[end] != ')' && text[end] != ';' && text[end] != '[')
      ++end;
    string token = text.substr(i, end - i);
    i = max(i + 1, end);
    if (variation || token.empty() || token[0] == '$')
      continue;
    if (token == "e.p." || token == "ep")
      continue;
    if (token == "1-0" || token == "0-1" || token == "1/2-1/2" || token == "*") {
      game.result = token;
      finishGame();
      continue;
    }
    // Move numbers may be attached to SAN: 1.e4 or 23...Nf6.
    size_t p = 0;
    while (p < token.size() && isdigit((unsigned char)token[p]))
      ++p;
    if (p && p < token.size() && token[p] == '.') {
      while (p < token.size() && token[p] == '.')
        ++p;
      if (p == token.size())
        continue;
      token.erase(0, p);
    }
    if (token.empty())
      continue;
    if (!hasMoves) {
      auto it = game.headers.find("FEN");
      game.positions.emplace_back(it == game.headers.end() ? start : it->second);
      hasMoves = true;
    }
    Board next = game.positions.back();
    Move m = parseSAN(next, token);
    game.moves.push_back(m);
    game.positions.push_back(next.next(m));
  }
  if (variation)
    throw runtime_error("Unclosed PGN variation");
  if (hasMoves)
    finishGame();
  return games;
}
} // namespace rook
