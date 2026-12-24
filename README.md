# Ember Chess Lab

Ember is a native macOS chess application built around a chess engine written for this project. It combines a playable board, a UCI engine, local self-play and evaluation tuning, match benchmarks, and a dashboard for reviewing results.

The project is an experiment in building a stronger engine over time. It is not a 3,000 Elo engine today. The latest completed local-pool run measured 1,947 with an approximate interval of 1,734–2,259. The interval is broad, and the point estimate is below the 2,000 milestone.

## Quick start

### Requirements

- An Apple Silicon Mac running macOS 26 or newer.
- Xcode Command Line Tools, including `clang++`, `swiftc`, `make`, and `xcrun`.
- The pinned Stockfish 17 Apple Silicon executable for Stockfish matches and pool benchmarks. It is not included in Git; see [Stockfish setup](#stockfish-setup).

Build and verify the project:

```sh
make
make verify
```

Open `Ember.app` from the project directory. The app reads and writes `Runs/` beside the bundle and looks for Stockfish in `opponents/stockfish/`.

`make` builds the C++ tools, compiles the SwiftUI app, copies the tools into the app bundle, and applies an ad hoc local signature. `make verify` runs the rules checks and the built-in tactical suite. `make format` applies the repository's C++ and Swift formatters; `make format-check` checks the source without changing it.

## What is in the app

### Live board

Play a human game against Ember or Stockfish, or watch the two engines play. Choose Ember's color, flip the board, pause and resume engine games, review moves, and copy completed games as PGN. Live games are kept separate from training and benchmark runs.

Move, capture, and check sounds use Chess.com's default sound files, loaded from Chess.com's public sound CDN at runtime. Sounds need an internet connection. The board pieces remain the app's built-in Unicode chess glyphs.

### Training

Ember's current trainer fits 13 interpretable evaluation weights from completed games. It is evaluator tuning, not neural-network training.

- **Self-play** generates 200 games using up to 15 local CPU workers. The default worker count is the number of available CPU cores minus one, capped at 15. Workers play independent games; they do not split a single search across CPU cores.
- **Train vs Stockfish** plays 200 games against the pinned local Stockfish 17 process. It runs one game at a time because the UCI match runner uses one Stockfish process.
- **Train from public PGN** imports standard PGN and SAN notation from a file selected in the app. Imports are limited to 2 MiB to keep memory use bounded. Completed-game outcomes are noisy training labels; they are not engine-strength ratings. Whole games are held out from fitting.
- **Auto train** repeats training, quick check, and validation. If a PGN file has been selected, auto train uses that file; otherwise it uses self-play. A failed screen begins another candidate cycle. Stop ends the automatic cycle after stopping the current job.

All training positions and game moves are processed in memory. After the run, Ember saves the fitted weights and summary counts. It keeps at most two winning highlight games from one run and eight highlight games across the whole local archive. Other complete games are discarded. PGN imports are read for fitting and are not copied into `Runs/`.

Training creates a candidate. It does not replace the champion on its own. Quick check screens it in 24 paired games. Candidates that pass play 128 validation games against the current champion. Ember promotes a candidate only when the approximate 95% lower confidence bound on its Elo difference is above zero. This conservative gate can reject a candidate even when its point estimate is positive.

### Shared community training

The shared champion is `shared/champion.json` in the public GitHub repository. It contains the 13 evaluator weights and a version identifier. It does not contain training games, imported PGNs, personal data, or local run history.

When a local candidate passes Ember's screen and validation, the app automatically offers it to GitHub. It uses the free GitHub CLI (`gh`) already installed and signed in on that computer. The app opens a contributor fork if needed, pushes a new candidate branch, and creates a pull request. If GitHub CLI is missing or not signed in, the candidate remains local; install GitHub CLI and run `gh auth login`, then use **Share champion** in Training. Sharing does not upload the local game logs or PGN.

Every proposed shared champion is checked by GitHub Actions on a free standard runner for this public repository. The candidate gate confirms the JSON schema and that the candidate names the current shared version as its parent, compiles the engine, runs the rules and tactical checks, then plays paired games against the current champion. The same 24-game screen and 128-game confidence gate used locally must pass. A candidate that fails remains a pull request and cannot replace the shared champion.

Passing checks do not merge a candidate. A maintainer reviews and merges the pull request. The app checks the public champion file at startup and when **Sync** is clicked. If the active local champion is still the previous community champion, it advances automatically. If the user has a separate local champion, the app keeps it and offers **Test community**; that version becomes a local candidate and must pass the local gate before replacing the user's champion.

This design has no paid server and does not run a central training service. Training stays on contributors' computers. GitHub stores the approved weights and runs the public candidate checks. Public standard GitHub Actions runners are free under GitHub's current plan rules. The repository does not use secrets for candidate CI, does not auto-merge, and grants the candidate workflow read-only repository access. It uses `pull_request`, not a privileged `pull_request_target` workflow.

The `main` branch requires pull requests and passing **Source checks** and **Candidate validation** statuses. Force pushes and branch deletion are disabled. A maintainer reviews each candidate before merging. This single-owner repository does not require a second approving account, because that would block the owner from merging contributions; add another trusted maintainer before enabling an approval requirement. The `.github/CODEOWNERS` file identifies sensitive workflow, candidate, CI, and sharing paths for review.

Contributors should review the exact files and permissions they approve. Candidate CI executes engine code from a pull request on an isolated runner with no repository secrets; it cannot write the champion. Changes to workflows or engine source still need a maintainer review before they can enter `main`.

### Benchmarks and ratings

The local engine-pool benchmark plays 72 games against Stockfish 17 at three UCI strength presets: 1,800, 2,400, and 3,000. Games use 12,000 nodes per move and paired openings with colors swapped. The app reports W/D/L, a fitted local rating estimate, and an approximate 95% interval.

The 3,000 goal refers only to this named local pool and setup. It is not an official Chess.com rating and should not be compared directly with human ratings. The rating pool is one Stockfish binary at three strength settings, so it is a local progress scale rather than a broad cross-engine rating list. Machine, engine version, node budget, opening suite, and sample size all affect results.

Chess.com Rapid and Blitz rating bands are displayed separately as human context. They are not conversion targets for Ember's engine-pool rating.

## Running the local tools

After `make`, the binaries are in `build/`.

Run the rules and tactical checks:

```sh
make verify
```

Generate 200 self-play games using 14 workers:

```sh
build/arena Runs train 14
```

Train from the pinned Stockfish executable. Replace the fingerprint only if you intentionally use a different approved binary:

```sh
build/arena Runs train-sf \
  opponents/stockfish/stockfish-macos-m1-apple-silicon \
  e2f919149c9e55f016c9338952fdab947842d6ab437c719b2beed9350e798704
```

Fit from a small PGN file:

```sh
build/arena Runs train-pgn /path/to/games.pgn
```

Screen and validate the candidate in order:

```sh
build/arena Runs screen
build/arena Runs validate
```

Run the local 72-game engine pool:

```sh
build/arena Runs pool \
  opponents/stockfish/stockfish-macos-m1-apple-silicon \
  e2f919149c9e55f016c9338952fdab947842d6ab437c719b2beed9350e798704
```

The command-line trainer and app share the same run folder and `active.lock`; do not start a second run while one is active.

## Project layout

| Path | Purpose |
| --- | --- |
| `engine/board.hpp` | Board state, FEN, legal move generation, special rules, notation, and perft support. |
| `engine/search.hpp` | Search, transposition table, evaluation features, and tunable weights. |
| `engine/pgn.hpp` | PGN mainline parsing and SAN-to-legal-move conversion for imported games. |
| `engine/main.cpp` | UCI command-line engine and diagnostic modes. |
| `engine/arena.cpp` | Self-play, PGN fitting, Stockfish games, screening, validation, and pool benchmarks. |
| `engine/check.cpp` | Rules and position-count checks. |
| `app/` | SwiftUI dashboard, board, game controls, and process integration. |
| `shared/champion.json` | Versioned, approved community evaluation weights downloaded by the app. |
| `.github/workflows/` | Read-only CI and the paired-match community candidate gate. |
| `ci/validate-community-candidate.py` | Validates candidate schema, weight bounds, and parent version. |
| `scripts/share-candidate.sh` | Creates a fork branch and pull request after local promotion. |
| `tools/Icon.swift` | Generates the macOS app icon. |
| `opponents/stockfish/` | Stockfish setup notes and license text; the executable is intentionally not tracked. |
| `Runs/` | Local run summaries, candidate weights, champion marker, and a capped highlight archive. |

### Run records

Each run writes a small JSON summary. Pool summaries store per-opponent W/D/L totals, so the benchmark dashboard does not need full game logs. Training runs also write a `.weights` file and metadata tying the candidate to its parent champion and build. `candidate`, `screened`, and `champion` are small marker files used by the app and runner. Only the capped highlight archive contains full move lists.

`Runs/`, `build/`, and `Ember.app/` are local generated state and are excluded from Git. The app trims older game logs on startup and moves any available per-preset totals into small pool summaries before pruning. A fresh checkout starts with an empty `Runs/`; the app seeds it with the checked-in community champion and checks GitHub for a newer approved version. Existing run history is not needed to build or run the source project.

## Engine design and current limitations

The engine uses a custom 0x88 mailbox board and implements legal moves, castling, en passant, promotions, FEN, repetition tracking, and standard notation. It communicates through UCI so the Swift app can manage the C++ process through standard input and output.

Search uses iterative-deepening alpha-beta, quiescence, move ordering, a transposition table, aspiration windows, principal variation search, and late move reductions. Null-move pruning remains an experiment. Evaluation is a linear combination of 13 hand-designed features. The trainer fits those weights by bounded coordinate search on game outcomes.

This design can produce useful local experiments, but current training is not enough to guarantee progress toward 2,000 or 3,000. A candidate must show improvement in paired matches before it is promoted. The public PGN path samples human game positions and outcomes; stronger labels and search improvements remain important future work.

## Stockfish setup

The project expects Stockfish 17 for Apple Silicon at:

```text
opponents/stockfish/stockfish-macos-m1-apple-silicon
```

Download the official [Stockfish 17 release](https://github.com/official-stockfish/Stockfish/releases/tag/sf_17), place the executable at that path, and confirm its SHA-256 matches the pinned value in `app/Model.swift`. The Stockfish license is in `opponents/stockfish/Copying.txt`. The binary is not checked into this repository.

## License and external assets

This repository does not currently include a project-level `LICENSE` file. Stockfish retains its own license. Chess.com move sounds are requested from Chess.com's CDN at runtime; this repository does not include copies of those audio files. Review Chess.com's terms before redistributing or shipping a build that uses those assets.
