# Original Chess Engine

Build a purpose-built chess engine and native progress dashboard under the approved plan. The long-term aim is about 3000 engine Elo, subject to evidence from controlled matches.

## In scope

- Design an original engine architecture and staged development path.
- Make sound tactical and strategic strength the main move objective; treat impressive moves as a result of finding strong sacrifices, initiative, and forcing lines.
- Plan a training and evaluation loop that records reproducible results.
- Plan a dashboard for training progress and comparisons with Stockfish, Torch, and human rating pools.

## Settled choices

- **Move style:** choose the strongest move. Pursue brilliant looking moves when the engine's analysis supports them, and report style separately from playing strength.
- **Lead architecture:** start with our own alpha-beta engine and tunable evaluation. Use self-play and controlled matches to tune and measure it. This sets the first development path while leaving later additions open to evidence.
- **Build boundary:** write the engine, protocol layer, training and benchmark tools, and dashboard ourselves. Do not rely on an existing chess rules library or engine core. Published standards such as UCI, FEN, and PGN can still be implemented by our code if interoperability is useful.
- **Compute:** use the current computer as the only training and benchmarking machine. Keep experiments efficient and avoid making cloud or dedicated GPU services a dependency.
- **Primary rating:** define the 3,000 Elo goal against an engine pool. Show human rating references separately so a number from one pool is not presented as the same measure as a number from another.
- **Human reference:** use Chess.com as the human rating source. Keep it separate from the engine rating and name the relevant time control.
- **Human comparison:** show Chess.com rating bands as context. Do not claim that the engine has an official Chess.com rating or estimate a conversion from engine Elo.
- **Human time controls:** show Rapid and Blitz bands separately; do not combine their ratings.
- **Dashboard format:** build a desktop app.
- **Live board** defaults to Ember versus Stockfish 17 with automatic play, pause, and resume. Show each player’s name, color, and turn alongside the board. Allow either color for Ember and independent board orientation. Apply the strength slider only to Stockfish. Animate moves, provide optional local move/capture/check sound cues, and let the user copy a completed game as PGN. Keep human games available through New game and keep live matches separate from training and benchmark records.
- **Palette** uses warm charcoal panels, green actions, a green and cream board, and yellow move highlights throughout the Mac app.
- **Desktop target:** support the current Mac first; do not add Windows or Linux packaging to the first plan.
- **Languages:** build the engine and match runner in C++; build the Mac desktop interface in Swift.
- **Match cadence:** use quick paired tests to screen changes, then longer validations before promoting a new best version.

## Research findings

- Engine Elo depends on the rating pool, hardware, time control, and match setup. CCRL's 2024 list showed Stockfish 17 and Torch v3 around 3,640 under its four CPU conditions, so a 3,000 target needs a named pool and setup before it can be judged. [CCRL rating list](https://computerchess.org/) and [CCRL testing rules](https://computerchess.org/about.html).
- Credible strength tracking needs fixed match conditions, paired games with colors swapped, and uncertainty ranges. Sequential match testing can help decide whether a code change improved strength. [Fishtest FAQ](https://official-stockfish.github.io/docs/fishtest-wiki/Fishtest-FAQ.html) and [Stockfish testing](https://stockfishchess.org/get-involved/).
- Self-play training has precedent in neural chess engines, but brings a different compute and engineering burden from tuning a search engine. [Leela Chess Zero](https://github.com/LeelaChessZero/lczero) and [AlphaZero paper](https://arxiv.org/abs/1712.01815).
- Chess.com describes its ratings as Glicko based. Chess.com, Lichess, and FIDE ratings come from different systems and player pools, so the dashboard should name the source and time control instead of implying that values convert directly. [Chess.com rating help](https://support.chess.com/en/articles/8566476-how-do-ratings-work-on-chess-com) and [Lichess rating systems](https://lichess.org/page/rating-systems).
- Canonical perft positions give reference move counts for checking legal move generation before adding search. [Perft results](https://chessprogramming.org/Perft_Results).
- A Texel-style fit can tune evaluation weights from game results and positions, but its own reference warns that correlations can reinforce missing knowledge. Keep a held-out set and require match strength to improve before adopting a fit. [Texel tuning method](https://chessprogramming.org/Texel%27s_Tuning_Method).
- A C++ engine process can communicate with the Swift app through UCI over stdin/stdout. The app can manage the process with Foundation `Process`, avoiding a shared C++/Swift memory interface. [UCI protocol](https://github.com/ChrisWhittington/Chess-engines---UCI-Protocol/blob/main/Protocol.txt) and [Apple Process](https://developer.apple.com/documentation/foundation/process).

## Approved design

- Build a custom C++ command-line engine that implements UCI in our code. The Swift desktop app can launch it and the local match runner with process pipes, then read their versioned game and benchmark records. Keep UCI output separate from training telemetry.
- Implement our own board state, legal move generation, special chess rules, make/unmake operations, and search. Add search improvements only after the rules and baseline are correct.
- Start with a parameterized evaluation, then fit feature weights on self-play positions and outcomes from varied openings. Hold back games and openings from tuning, and use match results to decide whether a candidate becomes the new best version.
- Treat training in the first version as self-play data generation and evaluator-weight tuning. Keep a future learned evaluator as an option only if the measured search engine needs it.
- Build project-owned training, paired-match benchmark, results storage, and dashboard tools around a shared game and match record format. Run all workloads on the current computer.
- Use pinned Stockfish and Torch versions with fixed local match settings for the main rating. Store versions, opening, time control, and engine settings with every result.
- Show Chess.com rating bands as separately labeled context, with time control and reference date.
- Keep engine rating, tactical accuracy, and style measures separate so an attractive move never hides a strength regression.
- Measure style separately with human review or defined tags for sound sacrifices, initiative, and forcing moves. Do not count a move as brilliant solely because it is risky or surprising.

## Implementation stages

1. **Correct rules core:** create a board representation, legal move generation, FEN handling, and reversible moves. Verify special rules and position counts against canonical perft references before search work.
2. **Playable search baseline:** add negamax alpha-beta and a simple evaluation, then implement UCI. Require legal best moves, including checkmate, stalemate, and time-stop cases.
3. **Search strength:** add iterative deepening, move ordering, quiescence, and a transposition table one at a time. Later test PVS, aspiration windows, and reductions against tactical positions and paired matches.
4. **Tunable evaluation:** add interpretable material and positional features. Fit their weights on self-play positions from varied openings, hold out games and openings, and verify each candidate with quick paired matches.
5. **Local rating system:** build a match runner for pinned Stockfish and Torch versions. Use a balanced opening suite with colors swapped, fast screening batches, and longer validation matches. Report W/D/L, Elo estimate, uncertainty, game count, versions, and machine settings.
6. **Mac dashboard:** show strength history, test confidence, engine matchups, Chess.com Rapid and Blitz bands separately, training runs, and a gallery of sound sacrifices and forcing wins.
7. **Strength iterations:** profile the local engine, add one measured search or evaluation improvement at a time, and preserve the best version when new candidates fail the strength gate.

## Done criteria

- The custom rules core matches canonical perft counts and handles special moves and game endings correctly.
- The engine can play legal complete games through the implemented UCI interface and has repeatable tactical-suite results.
- Every candidate and rating result records engine version, opponent version, opening, time control, settings, and machine details.
- Fast tests can reject regressions; longer paired validations report W/D/L, local engine-pool Elo, game count, and uncertainty before a candidate is promoted.
- Early versions can show progress through rules correctness, tactical-suite results, and search speed while their match sample is too small for a stable Elo estimate.
- The dashboard shows the run history and benchmark evidence, plus separate Chess.com Rapid and Blitz reference bands with source date.
- The 3,000 goal is reported only on the named engine pool and match setup; it is not presented as a Chess.com rating.

### System flow

```mermaid
flowchart LR
    Core[Custom engine core] --> Runner[Local training and match runner]
    Tuner[Evaluation tuning] --> Core
    Runner --> Records[Versioned games and benchmark records]
    Records --> Dashboard[Desktop dashboard]
    Opponents[Stockfish and Torch versions] <--> Runner
    HumanBands[Chess.com rating bands] --> Dashboard
```
