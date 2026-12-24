import Charts
import SwiftUI

struct RunList: View {
  @EnvironmentObject var lab: Lab
  var rows: [Run]
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Run history").font(.title3.bold())
      if rows.isEmpty { Text("Completed games and evaluations will appear here.").note() }
      ForEach(rows) { r in
        Divider()
        Button {
          lab.selected = r
        } label: {
          HStack(spacing: 12) {
            Image(
              systemName: ["train", "train-sf"].contains(r.mode)
                ? "arrow.triangle.2.circlepath" : "flag.checkered"
            )
            .foregroundStyle(leaf).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
              Text(r.title).fontWeight(.semibold)
              Text(r.date.formatted(date: .abbreviated, time: .shortened)).note()
            }
            Spacer()
            Text(r.summary).monospacedDigit()
            Text(r.state).foregroundStyle(r.state == "Failed" ? warning : sage).frame(
              width: 142, alignment: .trailing)
            Image(systemName: "chevron.right").foregroundStyle(muted)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }.tile()
  }
}
struct Metric: View {
  let title, value, caption: String
  init(_ title: String, _ value: String, _ caption: String) {
    self.title = title
    self.value = value
    self.caption = caption
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title.uppercased()).eyebrow()
      Text(value).font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit()
      Text(caption).note().lineLimit(1).minimumScaleFactor(0.8)
    }.tile(15)
  }
}
struct Strength: View {
  @EnvironmentObject var lab: Lab
  var body: some View {
    let recent = lab.pool.first
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Local engine pool").font(.title3.bold())
        Spacer()
        Text("GOAL   3,000").eyebrow()
      }
      HStack(alignment: .lastTextBaseline) {
        Text(recent?.rating?.formatted() ?? "Unrated").font(
          .system(size: 48, weight: .semibold, design: .rounded)
        ).foregroundStyle(leaf)
        if let r = recent, let l = r.low, let h = r.high {
          VStack(alignment: .leading) {
            Text("\(l.formatted()) – \(h.formatted())").monospacedDigit().fontWeight(.semibold)
            Text("Approx. 95% interval").note()
          }
        }
      }
      if let r = recent {
        Text("\(r.played) games   /   \(r.score)").note()
        Chart {
          RuleMark(y: .value("Target", 3000)).foregroundStyle(muted).lineStyle(
            StrokeStyle(lineWidth: 1, dash: [4, 4]))
          ForEach(Array(lab.pool.reversed().enumerated()), id: \.element.id) { i, row in
            if let mid = row.rating, let low = row.low, let high = row.high {
              RuleMark(
                x: .value("Run", i + 1), yStart: .value("Low", low), yEnd: .value("High", high)
              ).foregroundStyle(leaf.opacity(0.42)).lineStyle(StrokeStyle(lineWidth: 4))
              LineMark(x: .value("Run", i + 1), y: .value("Rating", mid)).foregroundStyle(leaf)
              PointMark(x: .value("Run", i + 1), y: .value("Rating", mid)).foregroundStyle(leaf)
                .symbolSize(60)
            }
          }
        }.chartXScale(domain: 0...max(2, lab.pool.count + 1)).chartXAxis(.hidden).chartYAxis {
          AxisMarks(position: .leading)
        }.frame(height: 97)
        Text("Stockfish 17 presets  ·  12,000 nodes per move").note()
      } else {
        Text("Run the local pool to estimate strength across three Stockfish settings.").note()
          .frame(minHeight: 90)
      }
      Action(name: "Run local pool", icon: "play.fill", primary: true) { lab.start("pool") }
        .disabled(lab.isRunning)
    }.tile()
  }
}
struct Overview: View {
  @EnvironmentObject var lab: Lab
  var body: some View {
    HStack(spacing: 14) {
      Metric("Games", lab.runs.reduce(0) { $0 + $1.played }.formatted(), "All recorded runs")
      Metric("Move counts", lab.rules, "Reference positions")
      Metric("Tactics", lab.suite, "Starter puzzles")
      Metric("Nodes / sec", lab.speed, "Base search  ·  depth 7")
    }
    HStack(alignment: .top, spacing: 16) {
      Strength()
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Label("Game highlight", systemImage: "sparkles").font(.title3.bold())
          Spacer()
          Button("Gallery") { lab.page = 3 }.buttonStyle(.plain).foregroundStyle(leaf)
        }
        if let g = lab.highlights.first(where: { $0.highlight.contains("Sacrifice") })
          ?? lab.highlights.first
        {
          Button {
            lab.replay = g
          } label: {
            Chessboard(fen: g.position, emphasis: g.move).frame(width: 226, height: 226)
              .allowsHitTesting(false)
          }.buttonStyle(.plain).frame(maxWidth: .infinity)
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text(g.highlight).bold()
              Text("\(g.move)   ·   \(g.against)").note()
            }
            Spacer()
            Button {
              lab.replay = g
            } label: {
              Image(systemName: "play.circle.fill").font(.title).foregroundStyle(leaf)
            }.buttonStyle(.plain)
          }
        } else {
          Chessboard(fen: startFen).frame(width: 225, height: 225)
          Text("Play a match to collect highlights.").note()
        }
      }.tile().frame(width: 320)
    }
    RunList(rows: Array(lab.runs.prefix(5)))
  }
}
struct Training: View {
  @EnvironmentObject var lab: Lab
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Text("Evaluation tuning").font(.title2.bold())
      Text(
        "Train fits 13 evaluation weights from game results. Run parallel self-play or train against Stockfish 17. Quick check screens the candidateID in 24 paired games. If it passes, Validate plays 128 games and promotes it only when the estimated lower bound beats the champion."
      ).note()
      HStack(spacing: 14) {
        Action(name: "1   Self-play", icon: "arrow.triangle.2.circlepath", primary: true) {
          lab.start("train")
        }
        Action(
          name: lab.autoTraining ? "Stop auto training" : "Auto train",
          icon: lab.autoTraining ? "stop.fill" : "repeat"
        ) {
          if lab.autoTraining {
            lab.stop()
          } else {
            lab.autoTraining = true
            lab.start(lab.pgnPath == nil ? "train" : "train-pgn")
          }
        }
        Action(name: "2   Quick check", icon: "bolt.fill") { lab.start("screen") }.disabled(
          !lab.hasCandidate)
        Action(name: "3   Validate", icon: "checkmark.seal") { lab.start("validate") }.disabled(
          !lab.hasCandidate || lab.screenedCandidateID != lab.candidateID)
      }.disabled(lab.isRunning)
      HStack(spacing: 14) {
        Action(name: "Train vs Stockfish", icon: "figure.chess") { lab.start("train-sf") }
        Action(name: "Train from public PGN", icon: "doc.text.magnifyingglass") {
          lab.pgnPath = nil
          lab.start("train-pgn")
        }
        Picker("CPU workers", selection: $lab.selfPlayWorkers) {
          ForEach(1...15, id: \.self) { count in Text("\(count) CPU workers").tag(count) }
        }.frame(width: 175)
      }.disabled(lab.isRunning)
      Text(
        "Self-play and Stockfish training each use 200 games. Self-play spreads games across up to 15 CPU workers. Candidates still have to pass engine matches."
      ).note()
      Divider()
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 5) {
          Text("Community training").font(.headline)
          Text(lab.communityStatus).note()
          if !lab.shareStatus.isEmpty { Text(lab.shareStatus).note() }
        }
        Spacer()
        Button {
          Task { await lab.refreshCommunityChampion() }
        } label: {
          Label("Sync", systemImage: "arrow.clockwise")
        }.disabled(lab.isRunning || lab.sharingChampion)
        if lab.communityChampion != nil && lab.championID != lab.communityChampion?.version {
          Button {
            lab.importCommunityChampion()
          } label: {
            Label("Test community", systemImage: "arrow.down.circle")
          }.disabled(lab.isRunning)
        }
        if lab.canShareChampion {
          Button {
            lab.shareCurrentChampion()
          } label: {
            Label(
              lab.sharingChampion ? "Sharing…" : "Share champion", systemImage: "arrow.up.circle")
          }.disabled(lab.isRunning || lab.sharingChampion)
        }
      }
      Divider()
      Text(
        "Champion   \(lab.championID.isEmpty ? "Base":lab.championID)     /     Candidate   \(lab.hasCandidate ? lab.candidateID:"—")"
      ).monospacedDigit()
    }.tile()
    if let fit = lab.runs.first(where: { $0.after != nil }), let before = fit.before,
      let after = fit.after
    {
      HStack {
        Metric("Training positions", "\(fit.samples ?? 0)", "Quiet positions")
        Metric("Held out", "\(fit.heldOut ?? 0)", "Separate opening families")
        Metric("Prediction error", String(format: "%.4f → %.4f", before, after), "Lower is better")
      }
    }
    if let r = lab.runs.first(where: { $0.mode == "validate" && $0.state != "Running" }) {
      HStack {
        Text(r.state).foregroundStyle(sage).bold()
        Spacer()
        Text(r.score)
        if let delta = r.rating, let lo = r.low, let hi = r.high {
          Text("Δ \(delta) Elo   [\(lo), \(hi)]").monospacedDigit().foregroundStyle(leaf)
        }
      }.tile()
    }
    RunList(
      rows: lab.runs.filter {
        ["train", "train-sf", "train-pgn", "validate", "screen", "baseline", "previous"].contains(
          $0.mode)
      })
  }
}
struct Benchmarks: View {
  @EnvironmentObject var lab: Lab
  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      Strength()
      VStack(alignment: .leading, spacing: 14) {
        Text("Head to head").font(.title3.bold())
        ForEach(["stockfish", "torch"], id: \.self) { mode in
          let last = lab.runs.first { $0.mode == mode && $0.state == "Complete" }
          Text(last?.opponent ?? labels[mode]!).font(.headline)
          Text(last?.score ?? "No local match yet").note()
          Action(
            name: mode == "torch" ? "Choose Torch executable" : "Play Stockfish 17",
            icon: "flag.checkered"
          ) { lab.start(mode) }.disabled(lab.isRunning)
          Divider()
        }
        Link("CCRL 40/15  ↗  16 Nov 2024", destination: URL(string: "https://computerchess.org/")!)
          .foregroundStyle(leaf)
        Text("Published 4 CPU ratings\nStockfish 17   3,642    ·    Torch v3   3,636").note()
      }.tile().frame(width: 325)
    }
    VStack(alignment: .leading, spacing: 10) {
      Text("How to read the pool").font(.headline)
      Text(
        "Each run pairs the same openings in both colors against Stockfish 17 at 1,800, 2,400 and 3,000. Its strength settings anchor our local scale. Node limits affect their playing strength. Compare runs under the same settings."
      ).note()
      if let r = lab.pool.first {
        if let anchors = r.anchors {
          ForEach([1800, 2400, 3000], id: \.self) { level in
            let result = anchors.first { $0.anchor == level }
            let total = max(1, (result?.wins ?? 0) + (result?.draws ?? 0) + (result?.losses ?? 0))
            let score = Double(result?.wins ?? 0) + Double(result?.draws ?? 0) / 2
            HStack {
              Text("Preset \(level)").frame(width: 110, alignment: .leading)
              ProgressView(value: score / Double(total)).tint(sage)
              Text(
                "\(result?.wins ?? 0) W   \(result?.draws ?? 0) D   \(result?.losses ?? 0) L"
              ).monospacedDigit().frame(width: 156, alignment: .trailing)
            }
          }
        } else {
          Text(
            "Per-preset totals were not stored for this older run. New benchmarks keep these counts in the summary."
          )
          .note()
        }
      }
    }.tile()
    HumanBands()
    RunList(rows: lab.runs.filter { ["pool", "torch", "stockfish"].contains($0.mode) })
    Action(name: "Compare against classic search", icon: "cpu") { lab.start("baseline") }.disabled(
      lab.isRunning)
  }
}
struct HumanBands: View {
  let rapid = [28.0, 25, 19, 13, 8, 4, 2, 0.7, 0.3, 0.1]
  let blitz = [28.0, 24, 19, 13, 8, 4, 2, 1, 0.5, 0.2]
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Chess.com player bands").font(.title3.bold())
      Text(
        "Share of active players in each published rating band. Human ratings use a separate scale."
      ).note()
      HStack(spacing: 30) {
        band("Rapid", rapid, sage)
        band("Blitz", blitz, leaf)
      }
      Link(
        "Chess.com  ↗  24 June – 22 September 2022  ·  Rounded percentages",
        destination: URL(
          string: "https://www.chess.com/blog/aranhawaii/chess-consumer-segments-defined")!
      ).foregroundStyle(muted)
    }.tile()
  }
  func band(_ name: String, _ values: [Double], _ tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(name).foregroundStyle(tint).bold()
      ForEach(0..<10, id: \.self) { i in
        HStack {
          Text(i == 9 ? "2,000+" : "\((i+1)*200)–\((i+2)*200-1)").frame(
            width: 85, alignment: .leading)
          GeometryReader { g in
            Capsule().fill(tint).frame(width: max(2, g.size.width * values[i] / 28))
          }
          .frame(height: 6)
          Text(values[i].formatted() + "%").frame(width: 45, alignment: .trailing)
        }.font(.caption.monospacedDigit())
      }
    }
  }
}
