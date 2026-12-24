import AVFoundation
import AppKit
import CryptoKit
import SwiftUI

let appRoot = Bundle.main.bundleURL.deletingLastPathComponent()
let runsDirectory = appRoot.appendingPathComponent("Runs")
let bundledResources = Bundle.main.resourceURL!
let stockfishExecutable = appRoot.appendingPathComponent(
  "opponents/stockfish/stockfish-macos-m1-apple-silicon")
let stockfishSHA256 = "e2f919149c9e55f016c9338952fdab947842d6ab437c719b2beed9350e798704"
func fileSHA256(_ file: URL) throws -> String {
  SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map {
    String(format: "%02x", $0)
  }.joined()
}
let labels = [
  "train": "Self-play", "train-sf": "Stockfish training", "train-pgn": "PGN training",
  "validate": "Validation", "previous": "Null move experiment",
  "baseline": "Search comparison", "screen": "Quick check", "stockfish": "Stockfish 17",
  "pool": "Local pool", "torch": "Torch",
]
func readRunMarker(_ file: String) -> String {
  (try? String(contentsOf: runsDirectory.appendingPathComponent(file), encoding: .utf8))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}
func runBundledTool(_ name: String, _ args: [String], input: String = "") throws -> String {
  let p = Process()
  let inbound = Pipe()
  let outbound = Pipe()
  p.executableURL = bundledResources.appendingPathComponent(name)
  p.arguments = args
  p.standardInput = inbound
  p.standardOutput = outbound
  p.standardError = outbound
  try p.run()
  inbound.fileHandleForWriting.write(Data(input.utf8))
  inbound.fileHandleForWriting.closeFile()
  let text = String(decoding: outbound.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  p.waitUntilExit()
  if p.terminationStatus != 0 {
    throw Failure(message: text.isEmpty ? "The engine stopped unexpectedly." : text)
  }
  return text
}
struct Failure: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
struct AnchorResult: Decodable, Identifiable {
  let anchor, wins, losses, draws: Int
  var id: Int { anchor }
}
struct Run: Decodable, Identifiable {
  let id, mode, build, machine, player, champion, opponent, state: String
  let wins, losses, draws, total, budget, nodes, ms: Int
  let threads: Int?
  let anchors: [AnchorResult]?
  let rating, low, high, samples, heldOut: Int?
  let before, after: Double?
  let error: String?
  var played: Int { wins + losses + draws }
  var date: Date { Date(timeIntervalSince1970: (Double(id) ?? 0) / 1000) }
  var title: String { labels[mode] ?? mode }
  var score: String { "\(wins) W   \(draws) D   \(losses) L" }
  var summary: String {
    if ["train", "train-sf"].contains(mode) { return "\(played) games" }
    if mode == "train-pgn" { return "\(samples ?? 0) positions" }
    if mode == "pool" && state == "Complete", let rating { return "\(rating) local" }
    return score
  }
  var games: [GameLog] {
    guard let data = try? Data(contentsOf: runsDirectory.appendingPathComponent(id + ".jsonl"))
    else {
      return []
    }
    return data.split(separator: 10).compactMap {
      try? JSONDecoder().decode(GameLog.self, from: Data($0))
    }
  }
}
struct GameLog: Decodable, Identifiable {
  let id, mode: String
  let game, anchor, color, ply: Int
  let score: Double
  let moves, reason, highlight, move, reply, opponent, opening, position: String
  var key: String { "\(id)-\(game)" }
  var line: [String] { moves.split(separator: " ").map(String.init) }
  var result: String { score == 1 ? "Win" : score == 0 ? "Loss" : "Draw" }
  var against: String { anchor == 0 ? opponent : "SF 17 · \(anchor)" }
}
struct CommunityChampion: Decodable {
  let schema_version: Int
  let version: String
  let parent_version: String?
  let weights: [Double]
}
@MainActor final class Lab: ObservableObject {
  @Published var runs: [Run] = []
  @Published var isRunning = false
  @Published var errorMessage: String?
  @Published var championID = ""
  @Published var candidateID = ""
  @Published var screenedCandidateID = ""
  @Published var suite = "—"
  @Published var speed = "—"
  @Published var rules = "—"
  @Published var stopping = false
  @Published var selfPlayWorkers = min(15, max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
  @Published var autoTraining = false
  @Published var pgnPath = UserDefaults.standard.string(forKey: "TrainingPGNPath")
  @Published var communityChampion: CommunityChampion?
  @Published var communityStatus = "Checking the shared engine…"
  @Published var shareStatus = ""
  @Published var sharingChampion = false
  @Published var selected: Run?
  @Published var replay: GameLog?
  @Published var highlights: [GameLog] = []
  @Published var page = 4
  private var process: Process?
  private var timer: Timer?

  var pool: [Run] { runs.filter { $0.mode == "pool" && $0.state == "Complete" } }
  var hasCandidate: Bool {
    !candidateID.isEmpty && championID != candidateID
      && !runs.contains {
        $0.mode == "validate" && $0.state == "Champion retained" && $0.player == candidateID
      }
  }
  var communityUpdateAvailable: Bool {
    guard let communityChampion else { return false }
    return readRunMarker("community-version") != communityChampion.version
  }
  var canShareChampion: Bool {
    guard let communityChampion, championID != communityChampion.version else { return false }
    return runs.contains {
      $0.mode == "validate" && $0.state == "Promoted" && $0.player == championID
    }
  }
  init() {
    do {
      try FileManager.default.createDirectory(at: runsDirectory, withIntermediateDirectories: true)
      pruneGameArchive()
      try loadBundledCommunityChampion()
    } catch { errorMessage = error.localizedDescription }
    reload()
    check()
    Task { await refreshCommunityChampion() }
  }
  private func pruneGameArchive() {
    let maxSavedHighlights = 8
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: runsDirectory, includingPropertiesForKeys: nil
      ).filter({ $0.pathExtension == "jsonl" }).sorted(by: {
        $0.lastPathComponent > $1.lastPathComponent
      })
    else { return }
    var available = maxSavedHighlights
    for file in files {
      let summaryURL = runsDirectory.appendingPathComponent(
        file.deletingPathExtension().lastPathComponent + ".json")
      guard let data = try? Data(contentsOf: file),
        let summaryData = try? Data(contentsOf: summaryURL),
        var summary = try? JSONSerialization.jsonObject(with: summaryData) as? [String: Any],
        summary["state"] as? String != "Running"
      else { continue }

      var retained: [Data] = []
      var anchors: [Int: [Int]] = [:]
      for line in data.split(separator: 10) {
        guard let game = try? JSONDecoder().decode(GameLog.self, from: Data(line)) else { continue }
        if game.anchor > 0 {
          var result = anchors[game.anchor] ?? [0, 0, 0]
          let index = game.score == 1 ? 0 : game.score == 0.5 ? 1 : 2
          result[index] += 1
          anchors[game.anchor] = result
        }
        if available > 0 && game.score == 1 && !game.highlight.isEmpty {
          retained.append(Data(line))
          available -= 1
        }
      }
      if summary["mode"] as? String == "pool", summary["anchors"] == nil,
        !anchors.isEmpty
      {
        summary["anchors"] = anchors.keys.sorted().map { anchor in
          let counts = anchors[anchor]!
          return [
            "anchor": anchor, "wins": counts[0], "draws": counts[1], "losses": counts[2],
          ]
        }
        if let migrated = try? JSONSerialization.data(
          withJSONObject: summary, options: [.sortedKeys])
        {
          try? migrated.write(to: summaryURL, options: .atomic)
        }
      }

      if retained.isEmpty {
        try? FileManager.default.removeItem(at: file)
      } else {
        let compact = retained.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        try? Data((compact + "\n").utf8).write(to: file, options: .atomic)
      }
    }
  }
  private func writeMarker(_ name: String, _ value: String) throws {
    try Data((value + "\n").utf8).write(
      to: runsDirectory.appendingPathComponent(name), options: .atomic)
  }
  private func validateCommunityChampion(_ champion: CommunityChampion) throws {
    guard champion.schema_version == 1,
      !champion.version.isEmpty,
      champion.version.count <= 80,
      champion.version.allSatisfy({
        $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
      }),
      champion.weights.count == 13,
      champion.weights.allSatisfy({ $0.isFinite && abs($0) <= 3000 })
    else {
      throw Failure(message: "The community champion file is invalid.")
    }
  }
  private func applyCommunityChampion(_ champion: CommunityChampion, advanceLocalChampion: Bool)
    throws
  {
    try validateCommunityChampion(champion)
    let weightText = champion.weights.map { String($0) }.joined(separator: " ") + "\n"
    try Data(weightText.utf8).write(
      to: runsDirectory.appendingPathComponent(champion.version + ".weights"), options: .atomic)

    let oldCommunityVersion = readRunMarker("community-version")
    let currentChampion = readRunMarker("champion")
    if currentChampion.isEmpty {
      try writeMarker("champion", champion.version)
      try writeMarker("community-version", champion.version)
    } else if advanceLocalChampion && champion.version != oldCommunityVersion
      && champion.parent_version == oldCommunityVersion
      && !oldCommunityVersion.isEmpty && currentChampion == oldCommunityVersion
    {
      try writeMarker("champion", champion.version)
      try writeMarker("community-version", champion.version)
    }
    communityChampion = champion
    reload()
  }
  private func loadBundledCommunityChampion() throws {
    let file = bundledResources.appendingPathComponent("shared/champion.json")
    guard let data = try? Data(contentsOf: file) else { return }
    let champion = try JSONDecoder().decode(CommunityChampion.self, from: data)
    try applyCommunityChampion(champion, advanceLocalChampion: false)
  }
  func refreshCommunityChampion() async {
    communityStatus = "Checking the shared engine…"
    guard
      let url = URL(
        string: "https://raw.githubusercontent.com/MadhuPurusho/ember/main/shared/champion.json")
    else {
      communityStatus = "Shared engine URL is unavailable."
      return
    }
    do {
      var request = URLRequest(url: url)
      request.cachePolicy = .reloadIgnoringLocalCacheData
      request.timeoutInterval = 15
      let (data, response) = try await URLSession.shared.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw Failure(message: "GitHub did not return the community champion.")
      }
      let champion = try JSONDecoder().decode(CommunityChampion.self, from: data)
      try applyCommunityChampion(champion, advanceLocalChampion: true)
      communityStatus =
        communityUpdateAvailable
        ? "Community \(champion.version) is ready to test."
        : "Using community champion \(champion.version)."
    } catch {
      communityStatus = "Could not check GitHub. The last downloaded champion is still available."
    }
  }
  func importCommunityChampion() {
    guard let champion = communityChampion else { return }
    guard champion.version != championID else {
      communityStatus = "This community champion is already active."
      return
    }
    do {
      try Data((champion.weights.map { String($0) }.joined(separator: " ") + "\n").utf8).write(
        to: runsDirectory.appendingPathComponent(champion.version + ".weights"), options: .atomic)
      try writeMarker(champion.version + ".parent", championID)
      try writeMarker("candidate", champion.version)
      reload()
      communityStatus =
        "Community weights are a candidate. Run Quick check and Validate to adopt them locally."
    } catch {
      errorMessage = "Could not import the community champion. " + error.localizedDescription
    }
  }
  private func sharePromotedChampion(_ id: String) {
    guard !sharingChampion else { return }
    let script = bundledResources.appendingPathComponent("scripts/share-candidate.sh")
    guard FileManager.default.isExecutableFile(atPath: script.path) else {
      shareStatus = "Rebuild the app from the repository to enable GitHub sharing."
      return
    }
    sharingChampion = true
    shareStatus = "Submitting a reviewed candidate pull request…"
    Task {
      let result = await Task.detached(priority: .utility) { () -> (Int32, String) in
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, id, runsDirectory.path]
        process.standardOutput = output
        process.standardError = output
        do {
          try process.run()
          let message = String(
            decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
          process.waitUntilExit()
          return (
            process.terminationStatus, message.trimmingCharacters(in: .whitespacesAndNewlines)
          )
        } catch {
          return (1, error.localizedDescription)
        }
      }.value
      sharingChampion = false
      shareStatus =
        result.1.isEmpty
        ? (result.0 == 0 ? "Candidate sent to GitHub for review." : "GitHub sharing failed.")
        : result.1
    }
  }
  func shareCurrentChampion() {
    sharePromotedChampion(championID)
  }
  func reload() {
    do {
      let files = try FileManager.default.contentsOfDirectory(
        at: runsDirectory, includingPropertiesForKeys: nil
      ).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
      runs = try files.map { try JSONDecoder().decode(Run.self, from: Data(contentsOf: $0)) }
      championID = readRunMarker("champion")
      candidateID = readRunMarker("candidate")
      screenedCandidateID = readRunMarker("screened")
      if !isRunning {
        let tagged = runs.prefix(50).flatMap {
          $0.games.filter { !$0.highlight.isEmpty && $0.score == 1 }
        }
        let sacrifices = tagged.filter { $0.highlight.contains("Sacrifice") }
        var keep = Set<String>()
        for offset in stride(from: 0, to: sacrifices.count, by: 128) {
          let group = sacrifices.dropFirst(offset).prefix(128)
          let lines = group.map { "\($0.ply) \($0.moves)\n" }.joined()
          let results = try runBundledTool("ember", ["--review"], input: lines).split(
            separator: "\n")
          for (g, flag) in zip(group, results) where flag == "1" { keep.insert(g.key) }
        }
        highlights = tagged.filter { !$0.highlight.contains("Sacrifice") || keep.contains($0.key) }
      }
    } catch { errorMessage = "Could not read run history. " + error.localizedDescription }
  }
  func check() {
    Task {
      do {
        let output = try await Task.detached {
          let r = try runBundledTool("check", [])
          let s = try runBundledTool("ember", ["--suite"])
          return (r, s)
        }.value
        rules = output.0.contains("Rules passed") ? "6 / 6" : "Failed"
        let row = output.1.split(separator: "\n").last?.split(separator: " ") ?? []
        if row.count >= 5, let n = Double(row[3]), let ms = Double(row[4]) {
          suite = "\(row[1]) / \(row[2])"
          speed = String(format: "%.2f M", n / ms / 1000)
        }
      } catch { errorMessage = error.localizedDescription }
    }
  }
  func start(_ mode: String) {
    guard !isRunning else { return }
    var args = [runsDirectory.path, mode]
    if mode == "train" { args.append(String(selfPlayWorkers)) }
    do {
      if mode == "train-pgn" {
        if let saved = pgnPath, FileManager.default.fileExists(atPath: saved) {
          args.append(saved)
        } else {
          let picker = NSOpenPanel()
          picker.title = "Choose a public PGN game export"
          picker.allowsMultipleSelection = false
          guard picker.runModal() == .OK, let url = picker.url else { return }
          pgnPath = url.path
          UserDefaults.standard.set(url.path, forKey: "TrainingPGNPath")
          args.append(url.path)
        }
      }
      if ["pool", "stockfish", "torch", "train-sf"].contains(mode) {
        var file = stockfishExecutable
        if mode == "torch" {
          let picker = NSOpenPanel()
          picker.title = "Choose a trusted Torch UCI executable"
          picker.allowsMultipleSelection = false
          guard picker.runModal() == .OK, let url = picker.url else { return }
          file = url
        }
        let digest = try fileSHA256(file)
        if mode != "torch" && digest != stockfishSHA256 {
          throw Failure(message: "Stockfish differs from the pinned Mac build.")
        }
        if mode == "torch" {
          let key = "TorchFingerprint"
          if let pinned = UserDefaults.standard.string(forKey: key), pinned != digest {
            throw Failure(message: "This Torch binary differs from the saved version.")
          }
        }
        args += [file.path, digest]
      }
      let p = Process()
      let errors = Pipe()
      p.executableURL = bundledResources.appendingPathComponent("arena")
      p.arguments = args
      p.standardOutput = FileHandle.nullDevice
      p.standardError = errors
      p.terminationHandler = { task in
        let text = String(
          decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        Task { @MainActor [weak self] in
          guard let self else { return }
          self.timer?.invalidate()
          self.timer = nil
          self.process = nil
          self.isRunning = false
          self.stopping = false
          self.pruneGameArchive()
          self.reload()
          if task.terminationStatus != 0 {
            self.autoTraining = false
            self.errorMessage = text.isEmpty ? "Run interrupted" : text
          } else if mode == "torch", self.runs.first?.state == "Complete",
            let digest = task.arguments?.last
          {
            UserDefaults.standard.set(digest, forKey: "TorchFingerprint")
          }
          if task.terminationStatus == 0, mode == "validate",
            let result = self.runs.first(where: { $0.mode == "validate" }),
            result.state == "Promoted", result.player == self.championID
          {
            if self.communityChampion?.version == self.championID {
              try? self.writeMarker("community-version", self.championID)
              self.communityStatus =
                "Community champion \(self.championID) passed local validation."
            } else {
              self.sharePromotedChampion(self.championID)
            }
          }
          if task.terminationStatus == 0, self.autoTraining {
            switch mode {
            case "train", "train-pgn": self.start("screen")
            case "screen":
              if self.screenedCandidateID == self.candidateID {
                self.start("validate")
              } else {
                self.start(self.pgnPath == nil ? "train" : "train-pgn")
              }
            case "validate": self.start(self.pgnPath == nil ? "train" : "train-pgn")
            default: self.autoTraining = false
            }
          }
        }
      }
      try p.run()
      process = p
      isRunning = true
      timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.reload() }
      }
    } catch { errorMessage = error.localizedDescription }
  }
  func stop() {
    autoTraining = false
    guard let p = process, p.isRunning else { return }
    stopping = true
    p.terminate()
  }
}
let startFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
enum Bot: String, CaseIterable {
  case stockfish = "Stockfish 17"
  case ember = "Ember"
}

enum Pairing: String, CaseIterable {
  case engines = "Ember vs Stockfish"
  case humanEmber = "You vs Ember"
  case humanStockfish = "You vs Stockfish"
}

@MainActor enum GameSound {
  enum Cue: Hashable {
    case playerMove
    case opponentMove
    case capture
    case playerCheck
    case opponentCheck
  }
  static var enabled: Bool {
    get { UserDefaults.standard.object(forKey: "soundEffectsEnabled") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "soundEffectsEnabled") }
  }
  private static let files: [Cue: String] = [
    .playerMove: "move-self.mp3",
    .opponentMove: "move-opponent.mp3",
    .capture: "capture.mp3",
    .playerCheck: "move-self-check.mp3",
    .opponentCheck: "move-opponent-check.mp3",
  ]
  private static var players: [Cue: AVPlayer] = [:]

  static func play(_ cue: Cue) {
    guard enabled else { return }
    guard let file = files[cue],
      let url = URL(
        string: "https://images.chesscomfiles.com/chess-themes/sounds/_MP3_/default/\(file)"
      )
    else { return }

    players[cue]?.pause()
    let player = AVPlayer(url: url)
    player.volume = 0.55
    players[cue] = player
    player.play()
  }
}

struct GameSettings {
  var pairing: Pairing = .engines
  // This is Ember's color when watching, or the user's color when playing.
  var black = false
  var elo = 1800
  var watching: Bool { pairing == .engines }
  func bot(black side: Bool) -> Bot? {
    if side == black { return watching ? .ember : nil }
    return pairing == .humanEmber ? .ember : .stockfish
  }
  func name(black side: Bool) -> String { bot(black: side)?.rawValue ?? "You" }
}

private struct BotReply {
  let move: String
  let detail: String

  // Keep stdin open until bestmove. Stockfish treats early EOF as a request to quit.
  static func calculate(_ bot: Bot, elo: Int, moves: [String], champion: String) async throws
    -> BotReply
  {
    let engine = Process()
    let input = Pipe()
    let output = Pipe()
    if bot == .stockfish {
      guard FileManager.default.isExecutableFile(atPath: stockfishExecutable.path) else {
        throw Failure(
          message: "Stockfish 17 is missing. Restore the opponents folder to play this match.")
      }
      guard try fileSHA256(stockfishExecutable) == stockfishSHA256 else {
        throw Failure(message: "Stockfish differs from the pinned Mac build.")
      }
      engine.executableURL = stockfishExecutable
    } else {
      engine.executableURL = bundledResources.appendingPathComponent("ember")
      if !champion.isEmpty {
        engine.arguments = [
          "--weights", runsDirectory.appendingPathComponent(champion + ".weights").path,
        ]
      }
    }
    engine.standardInput = input
    engine.standardOutput = output
    engine.standardError = output
    try Task.checkCancellation()
    try engine.run()
    defer {
      input.fileHandleForWriting.closeFile()
      if engine.isRunning { engine.terminate() }
    }
    func send(_ command: String) throws {
      try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }
    return try await withTaskCancellationHandler {
      try send("uci")
      var detail = ""
      for try await line in output.fileHandleForReading.bytes.lines {
        try Task.checkCancellation()
        if line == "uciok" {
          if bot == .stockfish {
            try send("setoption name UCI_LimitStrength value true")
            try send("setoption name UCI_Elo value \(elo)")
          }
          try send("ucinewgame")
          try send("isready")
        } else if line == "readyok" {
          let suffix = moves.isEmpty ? "" : " moves " + moves.joined(separator: " ")
          try send("position startpos" + suffix)
          try send("go movetime 1400")
        } else if line.hasPrefix("info depth ") {
          let fields = line.split(separator: " ")
          if let i = fields.firstIndex(of: "nodes"), fields.indices.contains(i + 1),
            let n = Int(fields[i + 1])
          {
            detail = "Depth \(fields[2])  ·  \(n.formatted()) nodes"
          }
        } else if line.hasPrefix("bestmove "),
          let move = line.split(separator: " ").dropFirst().first
        {
          return BotReply(move: String(move), detail: detail)
        }
      }
      throw Failure(message: "\(bot.rawValue) stopped before returning a move.")
    } onCancel: {
      if engine.isRunning { engine.terminate() }
    }
  }
}

@MainActor final class Match: ObservableObject {
  @Published var settings = GameSettings()
  @Published var flipped = false
  @Published var showSetup = false
  @Published private(set) var fen = startFen
  @Published private(set) var state = "Playing"
  @Published private(set) var selected = ""
  @Published private(set) var detail = ""
  @Published private(set) var moves = [String]()
  @Published private(set) var legal = [String]()
  @Published private(set) var thinking = false
  @Published private(set) var promotion = [String]()
  @Published private(set) var fault: String?
  private var request: Task<Void, Never>?
  private var champion = readRunMarker("champion")
  @Published private(set) var running = false
  @Published private(set) var notation = [String]()
  @Published private(set) var copiedPGN = false
  private var startedAt = Date()
  var ended: Bool { !["Playing", "Check"].contains(state) }
  var blackToMove: Bool { moves.count % 2 == 1 }
  var humanTurn: Bool { settings.bot(black: blackToMove) == nil }
  var canUndo: Bool { !settings.watching && moves.count > (settings.black ? 1 : 0) }
  var status: String {
    if fault != nil { return "Match paused" }
    if state == "Checkmate" { return "\(settings.name(black:!blackToMove)) won by checkmate" }
    if ended { return "Draw · " + (state == "Stalemate" ? "Stalemate" : "Game over") }
    if !promotion.isEmpty { return "Choose a piece" }
    if humanTurn { return state == "Check" ? "You're in check" : "Your move" }
    if !running { return moves.isEmpty ? "Ready to start" : "Paused" }
    return "\(settings.name(black:blackToMove)) to move" + (state == "Check" ? " · Check" : "")
  }
  init() { refresh() }

  private var result: String {
    if state == "Checkmate" { return blackToMove ? "1-0" : "0-1" }
    return ended ? "1/2-1/2" : "*"
  }
  var pgn: String {
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy.MM.dd"
    func safe(_ value: String) -> String {
      value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: " ")
    }
    let headers = [
      "[Event \"Ember Live Match\"]", "[Site \"Local\"]",
      "[Date \"\(date.string(from: startedAt))\"]", "[Round \"1\"]",
      "[White \"\(safe(settings.name(black: false)))\"]",
      "[Black \"\(safe(settings.name(black: true)))\"]",
      "[Result \"\(result)\"]", "[TimeControl \"?\"]",
    ]
    var text = ""
    for (i, move) in notation.enumerated() {
      if i > 0 && i % 12 == 0 { text += "\n" }
      if i % 2 == 0 { text += "\(i / 2 + 1). " }
      text += move + " "
    }
    return headers.joined(separator: "\n") + "\n\n" + text + result + "\n"
  }
  func copyPGN() {
    guard ended else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(pgn, forType: .string)
    copiedPGN = true
  }

  func pause() {
    request?.cancel()
    request = nil
    thinking = false
    running = false
  }
  func start(_ options: GameSettings) {
    pause()
    settings = options
    startedAt = Date()
    copiedPGN = false
    flipped = options.black
    champion = readRunMarker("champion")
    moves = []
    detail = ""
    showSetup = false
    refresh()
    resume()
  }
  func resume() {
    guard !ended && !thinking else { return }
    if moves.isEmpty { champion = readRunMarker("champion") }
    if fault != nil { refresh() }
    running = fault == nil
    replyIfNeeded()
  }
  func setEmberBlack(_ black: Bool) {
    guard settings.watching && moves.isEmpty && !running else { return }
    settings.black = black
    flipped = black
  }
  private func refresh() {
    selected = ""
    promotion = []
    fault = nil
    legal = []
    do {
      let parts = try runBundledTool("ember", ["--board"] + moves).components(separatedBy: "\n")
      guard parts.count >= 3 else { throw Failure(message: "Incomplete board response") }
      fen = parts[0]
      state = parts[1]
      legal = parts[2].split(separator: " ").map(String.init)
      notation =
        moves.isEmpty
        ? []
        : try runBundledTool("ember", ["--notation"] + moves).split(whereSeparator: \.isWhitespace)
          .map(
            String.init)
      if ended { running = false }
    } catch {
      fault = error.localizedDescription
      running = false
    }
  }
  func pick(_ square: String) {
    guard humanTurn && !thinking && !ended && promotion.isEmpty && fault == nil else { return }
    let options = legal.filter { $0.hasPrefix(selected + square) }
    if !selected.isEmpty && !options.isEmpty {
      if options.count > 1 { promotion = options } else { play(options[0]) }
    } else {
      selected = selected != square && legal.contains { $0.hasPrefix(square) } ? square : ""
    }
  }
  func play(_ move: String) {
    guard humanTurn && !thinking && !ended && legal.contains(move) else { return }
    let capture = isCapture(move, in: fen)
    moves.append(move)
    refresh()
    playSound(capture: capture, wasPlayerMove: true)
    resume()
  }
  private func replyIfNeeded() {
    guard running && !ended && fault == nil && !thinking,
      let bot = settings.bot(black: blackToMove)
    else { return }
    thinking = true
    request = Task { [settings, moves, champion] in
      do {
        let reply = try await BotReply.calculate(
          bot, elo: settings.elo, moves: moves, champion: champion)
        guard !Task.isCancelled else { return }
        guard legal.contains(reply.move) else { throw Failure(message: "No legal reply") }
        detail = "\(bot.rawValue)  ·  \(reply.detail)"
        let capture = isCapture(reply.move, in: fen)
        self.moves.append(reply.move)
        refresh()
        playSound(capture: capture, wasPlayerMove: false)
      } catch {
        guard !Task.isCancelled else { return }
        fault = error.localizedDescription
        running = false
      }
      thinking = false
      request = nil
      // Re-read side, Elo, and game status after each completed position.
      replyIfNeeded()
    }
  }
  func undo() {
    if !promotion.isEmpty {
      promotion = []
      selected = ""
      return
    }
    guard canUndo else { return }
    pause()
    moves.removeLast(humanTurn ? 2 : 1)
    detail = ""
    refresh()
  }
  private func isCapture(_ move: String, in position: String) -> Bool {
    let uci = Array(move)
    guard uci.count >= 4 else { return false }
    let target = String(uci[2...3])
    let ranks = position.split(separator: " ").first?.split(separator: "/") ?? []
    guard ranks.count == 8, target.count == 2,
      let file = "abcdefgh".firstIndex(of: target.first!),
      let rank = target.last?.wholeNumberValue, (1...8).contains(rank)
    else { return false }
    let row = ranks[8 - rank]
    var expanded = [Character]()
    for item in row {
      if let count = item.wholeNumberValue {
        expanded += repeatElement(" ", count: count)
      } else {
        expanded.append(item)
      }
    }
    let fileIndex = "abcdefgh".distance(from: "abcdefgh".startIndex, to: file)
    if expanded.indices.contains(fileIndex), expanded[fileIndex] != " " { return true }
    // A pawn that moves diagonally to an empty destination has captured en passant.
    let source = String(uci[0...1])
    guard source.count == 2, let sourceFile = source.first,
      let movingFile = "abcdefgh".firstIndex(of: sourceFile),
      let movingRank = source.last?.wholeNumberValue, (1...8).contains(movingRank),
      let fromRow = ranks[safe: 8 - movingRank]
    else { return false }
    var sourcePieces = [Character]()
    for item in fromRow {
      if let count = item.wholeNumberValue {
        sourcePieces += repeatElement(" ", count: count)
      } else {
        sourcePieces.append(item)
      }
    }
    let movingFileIndex = "abcdefgh".distance(from: "abcdefgh".startIndex, to: movingFile)
    return sourcePieces.indices.contains(movingFileIndex)
      && sourcePieces[movingFileIndex].lowercased() == "p"
      && movingFileIndex != fileIndex
  }
  private func playSound(capture: Bool, wasPlayerMove: Bool) {
    let isCheck = state == "Check" || state == "Checkmate"
    let cue: GameSound.Cue
    if isCheck {
      cue = wasPlayerMove ? .playerCheck : .opponentCheck
    } else if capture {
      cue = .capture
    } else {
      cue = wasPlayerMove ? .playerMove : .opponentMove
    }
    GameSound.play(cue)
  }
}

extension Collection {
  fileprivate subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
