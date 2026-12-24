import SwiftUI

struct Gallery: View {
  @EnvironmentObject var lab: Lab
  @State private var filter = "All"
  var body: some View {
    let games = lab.highlights.filter { filter == "All" || $0.highlight.contains(filter) }
    HStack {
      Text("\(games.count) highlights").font(.title3.bold())
      Spacer()
      Picker("Theme", selection: $filter) {
        Text("All").tag("All")
        Text("Sacrifices").tag("Sacrifice")
        Text("Mates").tag("Forced")
      }.labelsHidden().pickerStyle(.segmented).frame(width: 275)
    }
    Text(
      "Select any position to replay the game. Sacrifices cost at least 1.5 pawns after four half-moves. Deeper analysis still preferred the move, and Ember won. Forced mates come from the search."
    ).note()
    if games.isEmpty {
      Text("No matching games yet. Run a training cycle or a benchmark to see new positions.")
        .tile()
    }
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 214, maximum: 300), spacing: 16)], spacing: 16)
    {
      ForEach(games, id: \.key) { g in
        Button {
          lab.replay = g
        } label: {
          VStack(alignment: .leading, spacing: 9) {
            Chessboard(fen: g.position, emphasis: g.move).allowsHitTesting(false)
            HStack {
              Text(g.move).font(.headline.monospaced()).foregroundStyle(leaf)
              Spacer()
              Text(g.highlight).font(.caption.bold())
            }
            Text("\(g.against)   ·   Game \(g.game)").note()
          }.tile(12).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }
  }
}
struct Detail: View {
  let run: Run
  @State var replay: GameLog?
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text(run.title).font(.title.bold())
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Text(run.date.formatted() + "   ·   " + run.state).foregroundStyle(sage)
      Text(
        "\(run.build)   /   \(run.machine)\n\(run.player) vs \(run.opponent)   ·   \(run.budget) nodes per move   ·   \(run.mode == "train" ? "\(run.threads ?? 1) CPU workers" : "1 thread per engine")"
      ).note().textSelection(.enabled)
      Text(
        "\(run.score)    ·    \(run.played) games    ·    \(Double(run.ms)/1000,specifier:"%.1f") s"
      ).font(.headline)
      if run.state != "Running", let mid = run.rating, let low = run.low, let high = run.high {
        Text(
          "\(run.mode=="pool" ? "Local estimate":"Elo difference")   \(mid)   ·   Approx. 95% interval   \(low) – \(high)"
        ).foregroundStyle(leaf)
      } else if run.mode != "train" {
        Text("Insufficient evidence for a finite estimate").note()
      }
      if let error = run.error { Text(error).foregroundStyle(warning) }
      let games = run.games
      ScrollView {
        LazyVStack(spacing: 10) {
          ForEach(games, id: \.key) { g in
            Divider()
            Button {
              replay = g
            } label: {
              HStack {
                Text("#\(g.game)").frame(width: 45, alignment: .leading).foregroundStyle(muted)
                Text(g.color > 0 ? "White" : "Black").frame(width: 54, alignment: .leading)
                Text(g.against).frame(width: 135, alignment: .leading)
                Text(g.result).foregroundStyle(g.score == 1 ? sage : g.score == 0 ? warning : light)
                Spacer()
                Text(g.reason).note()
                Image(systemName: "play.circle").foregroundStyle(leaf)
              }.contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }
      HStack {
        Text("Run \(run.id)").note()
        Spacer()
        Button("Reveal game log") {
          NSWorkspace.shared.activateFileViewerSelecting([
            runsDirectory.appendingPathComponent(run.id + ".jsonl")
          ])
        }
      }
    }.padding(26).frame(width: 630, height: 620).background(ink).sheet(item: $replay) {
      Replay(game: $0)
    }
  }
}
struct Dashboard: View {
  @StateObject var lab = Lab()
  @StateObject var match = Match()
  let tabs = ["Overview", "Training", "Benchmarks", "Highlights", "Live board"]
  let icons = [
    "square.grid.2x2.fill", "slider.horizontal.3", "chart.bar.fill", "sparkles",
    "checkerboard.rectangle",
  ]
  var subtitles: [String] {
    [
      "Search performance and recent games", "Tune the evaluator and review candidates",
      "Measure playing strength under fixed conditions", "Review sacrifices and forcing lines",
      match.settings.pairing.rawValue,
    ]
  }
  var sidebar: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 10) {
        Image(systemName: "flame.fill").font(.system(size: 26)).foregroundStyle(leaf)
        Text("Ember").font(.system(size: 25, weight: .bold, design: .rounded))
      }.padding(.horizontal, 10).padding(.vertical, 18)
      Text("CHESS LAB").eyebrow().padding(.horizontal, 12).padding(.bottom, 4)
      ForEach(tabs.indices, id: \.self) { i in
        Button {
          lab.page = i
        } label: {
          HStack(spacing: 11) {
            Image(systemName: icons[i]).frame(width: 18)
            Text(tabs[i]).fontWeight(.medium)
            Spacer()
          }.foregroundStyle(lab.page == i ? leaf : muted).padding(12).background(
            lab.page == i ? leaf.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 9)
          ).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      Spacer()
      Divider()
      Button {
        NSWorkspace.shared.open(runsDirectory)
      } label: {
        Label("Run files", systemImage: "folder").note()
      }.buttonStyle(.plain).padding(10)
      HStack {
        Circle().fill(sage).frame(width: 7, height: 7)
        Text("Local  /  v1.0").note()
      }.padding(.horizontal, 10).padding(.bottom, 14)
    }.padding(.horizontal, 14).frame(width: 190).background(rail)
  }
  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Divider()
      VStack(spacing: 0) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(tabs[lab.page]).font(.system(size: 28, weight: .bold))
            Text(subtitles[lab.page]).note()
          }
          Spacer()
          if lab.page == 0 {
            Action(name: "Train candidate", icon: "play.fill", primary: true) { lab.start("train") }
              .disabled(lab.isRunning)
          } else if lab.page == 4 {
            Action(name: "New game", icon: "plus", primary: true) { match.showSetup = true }
              .keyboardShortcut("n", modifiers: .command)
          }
        }.padding(.horizontal, 26).padding(.vertical, 22)
        if lab.isRunning {
          HStack(spacing: 15) {
            if let r = lab.runs.first, r.state == "Running" {
              Text(r.title).bold()
              ProgressView(value: Double(r.played), total: Double(r.total)).tint(leaf)
              Text("\(r.played) / \(r.total)").monospacedDigit()
            } else {
              Text("Preparing run…")
              Spacer()
            }
            Button(lab.stopping ? "Stopping…" : "Stop") { lab.stop() }.disabled(lab.stopping)
          }.padding(14).background(leaf.opacity(0.08)).padding(.bottom, 12)
        }
        if lab.page == 4 {
          GeometryReader { proxy in
            let size = max(408, min(660, proxy.size.width - 372, proxy.size.height - 124))
            ScrollView {
              Play(match: match, boardSize: size).frame(maxWidth: .infinity).padding(.bottom, 16)
            }
          }
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 17) {
              switch lab.page {
              case 1: Training()
              case 2: Benchmarks()
              case 3: Gallery()
              default: Overview()
              }
            }.frame(maxWidth: 1150, alignment: .leading).padding(.horizontal, 26).padding(
              .bottom, 26
            )
            .frame(maxWidth: .infinity)
          }.id(lab.page)
        }
      }
    }.frame(minWidth: 1000, minHeight: 680).foregroundStyle(light).background(ink)
      .environmentObject(lab)
      .sheet(item: $lab.selected) { Detail(run: $0) }
      .sheet(item: $lab.replay) { Replay(game: $0) }
      .alert(
        "Ember",
        isPresented: Binding(
          get: { lab.errorMessage != nil }, set: { if !$0 { lab.errorMessage = nil } })
      ) {
        Button("OK") { lab.errorMessage = nil }
      } message: {
        Text(lab.errorMessage ?? "")
      }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in
      match.pause()
      lab.stop()
    }
      .preferredColorScheme(.dark).tint(leaf)
      #if PREVIEW
        .task {
          do {
            try await Task.sleep(for: .seconds(1))
            guard
              let window = NSApp.windows.first(where: { $0.contentView?.bounds.width ?? 0 >= 990 }),
              let content = window.contentView
            else { throw Failure(message: "Window missing") }
            @MainActor func capture(_ name: String) throws {
              content.layoutSubtreeIfNeeded()
              let rect = content.bounds
              if let bitmap = content.bitmapImageRepForCachingDisplay(in: rect) {
                content.cacheDisplay(in: rect, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(
                  to: appRoot.appendingPathComponent("build/\(name).png"))
              }
            }
            try capture("ready")
            match.settings.elo = 1320
            match.resume()
            try await Task.sleep(for: .seconds(5))
            guard match.moves.count >= 2, match.running, match.fault == nil,
              match.notation.count == match.moves.count
            else {
              throw Failure(message: match.fault ?? "Both engines must move")
            }
            try capture("live")
            match.pause()
            let paused = match.moves
            try await Task.sleep(for: .seconds(1.6))
            guard paused == match.moves else { throw Failure(message: "Move landed after pause") }
            match.flipped.toggle()
            match.settings.elo = 3190
            match.resume()
            try await Task.sleep(for: .seconds(2))
            guard match.moves.count > paused.count else {
              throw Failure(message: "No move after resume")
            }
            match.start(GameSettings(black: true, elo: 1800))
            try await Task.sleep(for: .seconds(3.8))
            guard
              match.moves.count >= 2 && match.flipped
                && match.settings.bot(black: false) == .stockfish
            else {
              throw Failure(message: match.fault ?? "Stockfish opening failed")
            }
            match.pause()
            try capture("black")
            print("Engine match", match.notation, "Paused", paused)
            lab.page = 0
            try await Task.sleep(for: .milliseconds(450))
            try capture("overview")
            lab.page = 2
            try await Task.sleep(for: .milliseconds(450))
            try capture("benchmarks")
            lab.page = 3
            try await Task.sleep(for: .milliseconds(450))
            try capture("gallery")
            lab.page = 1
            try await Task.sleep(for: .milliseconds(450))
            try capture("training")
            lab.page = 4
            match.start(GameSettings(pairing: .humanEmber))
            match.pick("e2")
            match.pick("e4")
            try await Task.sleep(for: .seconds(2))
            try capture("play")
            guard match.moves.count == 2, match.fault == nil, lab.errorMessage == nil else {
              throw Failure(message: "Human play failed")
            }
            NSApp.terminate(nil)
          } catch {
            print(error)
            exit(1)
          }
        }
      #endif
  }
}
@main struct Ember: App {
  var body: some Scene {
    Window("Ember  •  Chess Lab", id: "lab") { Dashboard() }.defaultSize(width: 1130, height: 835)
  }
}
