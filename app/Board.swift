import SwiftUI

let leaf = Color(red: 0.59, green: 0.79, blue: 0.34)
let sage = Color(red: 0.78, green: 0.87, blue: 0.61)
let ink = Color(red: 0.19, green: 0.18, blue: 0.17)
let slate = Color(red: 0.15, green: 0.145, blue: 0.134)
let rail = Color(red: 0.126, green: 0.122, blue: 0.114)
let light = Color(red: 0.97, green: 0.966, blue: 0.94)
let muted = Color(red: 0.76, green: 0.75, blue: 0.72)
let stroke = Color.white.opacity(0.065)
let warning = Color(red: 1, green: 0.53, blue: 0.48)
let darkSquare = Color(red: 0.45, green: 0.59, blue: 0.33)
let paleSquare = Color(red: 0.93, green: 0.93, blue: 0.82)
extension View {
  func tile(_ padding: CGFloat = 18) -> some View {
    self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(
      slate, in: RoundedRectangle(cornerRadius: 11)
    ).overlay(RoundedRectangle(cornerRadius: 11).stroke(stroke))
  }
  func note() -> some View { self.font(.callout).foregroundStyle(muted) }
  func eyebrow() -> some View {
    self.font(.system(size: 10, weight: .bold)).tracking(1.3).foregroundStyle(muted)
  }
}
struct Action: View {
  let name, icon: String
  var primary: Bool = false
  var perform: () -> Void
  @Environment(\.isEnabled) var enabled
  var body: some View {
    Button(action: perform) {
      Label(name, systemImage: icon).font(.system(size: 13, weight: .semibold)).padding(
        .horizontal, 14
      ).frame(height: 34).background(
        primary ? leaf : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9)
      ).foregroundStyle(primary ? rail : light)
        .shadow(color: primary ? Color.black.opacity(0.15) : .clear, radius: 0.5, y: 1)
    }
    .buttonStyle(.plain).opacity(enabled ? 1 : 0.4)
  }
}
struct Chessboard: View {
  var fen: String
  var emphasis: String = ""
  var selected: String = ""
  var legal: [String] = []
  var flipped = false
  var onTap: ((String) -> Void)?
  private struct TravelingPiece: Identifiable {
    let id = UUID()
    let piece: Character
    let from, to: String
  }
  @State private var traveling: TravelingPiece?
  @State private var travelingToEnd = false
  static let glyphs: [Character: String] = [
    "p": "♟\u{FE0E}", "n": "♞", "b": "♝", "r": "♜", "q": "♛", "k": "♚",
  ]
  var cells: [Character] {
    Self.parse(fen)
  }
  static func parse(_ fen: String) -> [Character] {
    var result = [Character]()
    for c in fen.prefix(while: { $0 != " " }) {
      if let n = c.wholeNumberValue {
        result += Array(repeating: " ", count: n)
      } else if c != "/" {
        result.append(c)
      }
    }
    return result.count == 64 ? result : Array(repeating: " ", count: 64)
  }
  var body: some View {
    let layout = cells
    GeometryReader { proxy in
      let step = min(proxy.size.width, proxy.size.height) / 8
      ZStack(alignment: .topLeading) {
        VStack(spacing: 0) {
          ForEach(0..<8, id: \.self) { r in
            HStack(spacing: 0) {
              ForEach(0..<8, id: \.self) { f in
                let row = flipped ? 7 - r : r
                let file = flipped ? 7 - f : f
                let square = String(Array("abcdefgh")[file]) + String(8 - row)
                let piece = layout[row * 8 + file]
                let displayPiece = traveling?.to == square ? " " : piece
                let dark = (r + f) % 2 == 1
                let marked =
                  selected == square || emphasis.prefix(2) == square
                  || emphasis.dropFirst(2).prefix(2) == square
                ZStack {
                  (dark ? darkSquare : paleSquare)
                  if marked { Color.yellow.opacity(dark ? 0.56 : 0.43) }
                  if let glyph = Self.glyphs[Character(displayPiece.lowercased())] {
                    Text(glyph).font(.custom("Apple Symbols", size: step * 0.94)).foregroundStyle(
                      displayPiece.isUppercase ? .white : Color(white: 0.12)
                    )
                    .shadow(color: .black.opacity(0.86), radius: 0.75, y: 1.1)
                    .shadow(color: .black.opacity(0.6), radius: 0.55)
                    .id("\(square)-\(displayPiece)")
                    .transition(
                      .asymmetric(
                        insertion: .scale(scale: 0.72).combined(with: .opacity),
                        removal: .scale(scale: 0.8).combined(with: .opacity)))
                  }
                  if !selected.isEmpty && legal.contains(where: { $0.hasPrefix(selected + square) })
                  {
                    if displayPiece == " " {
                      Circle().fill(ink.opacity(0.33)).frame(width: step * 0.28)
                    } else {
                      Circle().strokeBorder(ink.opacity(0.32), lineWidth: step * 0.08)
                    }
                  }
                  if step > 32 {
                    if f == 0 {
                      Text(String(8 - row)).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                      ).padding(3)
                    }
                    if r == 7 {
                      Text(String(Array("abcdefgh")[file])).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing
                      ).padding(3)
                    }
                  }
                }.font(.system(size: step * 0.17, weight: .bold)).foregroundStyle(
                  dark ? paleSquare : darkSquare
                )
                .frame(width: step, height: step).clipped().contentShape(Rectangle()).onTapGesture {
                  onTap?(square)
                }
                .accessibilityLabel(square + " " + String(displayPiece))
              }
            }
          }
        }
      }
      .overlay {
        if let traveling, let glyph = Self.glyphs[Character(traveling.piece.lowercased())] {
          let from = Self.center(traveling.from, step: step, flipped: flipped)
          let to = Self.center(traveling.to, step: step, flipped: flipped)
          Text(glyph).font(.custom("Apple Symbols", size: step * 0.94))
            .foregroundStyle(traveling.piece.isUppercase ? .white : Color(white: 0.12))
            .shadow(color: .black.opacity(0.86), radius: 0.75, y: 1.1)
            .frame(width: step, height: step).position(from)
            .offset(x: travelingToEnd ? to.x - from.x : 0, y: travelingToEnd ? to.y - from.y : 0)
            .allowsHitTesting(false)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 10))
      .animation(.easeInOut(duration: 0.16), value: selected)
      .animation(.easeInOut(duration: 0.18), value: emphasis)
      .onChange(of: fen) { previous, _ in
        guard emphasis.count >= 4 else { return }
        let from = String(emphasis.prefix(2))
        let to = String(emphasis.dropFirst(2).prefix(2))
        let old = Self.parse(previous)
        guard let source = Self.index(from), old.indices.contains(source), old[source] != " " else {
          return
        }
        withTransaction(Transaction(animation: nil)) {
          traveling = TravelingPiece(piece: old[source], from: from, to: to)
          travelingToEnd = false
        }
      }
      .task(id: traveling?.id) {
        guard let active = traveling else { return }
        await Task.yield()
        withAnimation(.smooth(duration: 0.23)) { travelingToEnd = true }
        try? await Task.sleep(for: .milliseconds(250))
        if traveling?.id == active.id {
          withAnimation(.easeOut(duration: 0.08)) { traveling = nil }
        }
      }
    }.aspectRatio(1, contentMode: .fit)
  }
  private static func index(_ square: String) -> Int? {
    let chars = Array(square)
    guard chars.count == 2, let file = "abcdefgh".firstIndex(of: chars[0]),
      let rank = chars[1].wholeNumberValue, (1...8).contains(rank)
    else { return nil }
    return (8 - rank) * 8 + "abcdefgh".distance(from: "abcdefgh".startIndex, to: file)
  }
  private static func center(_ square: String, step: CGFloat, flipped: Bool) -> CGPoint {
    guard let index = index(square) else { return .zero }
    let row = index / 8
    let file = index % 8
    let screenRow = flipped ? 7 - row : row
    let screenFile = flipped ? 7 - file : file
    return CGPoint(x: (CGFloat(screenFile) + 0.5) * step, y: (CGFloat(screenRow) + 0.5) * step)
  }
}
struct EloControl: View {
  @Binding var elo: Int
  var body: some View {
    VStack(spacing: 6) {
      HStack {
        Text("Stockfish Elo").fontWeight(.semibold)
        Spacer()
        Text(elo.formatted()).monospacedDigit().font(.title3.bold()).foregroundStyle(leaf)
      }
      Slider(
        value: Binding(get: { Double(elo) }, set: { elo = Int($0.rounded()) }),
        in: 1320...3190, step: 10
      ) { Text("Stockfish Elo") }.labelsHidden().tint(leaf)
      HStack {
        Text("1,320")
        Spacer()
        Text("3,190")
      }.font(.caption).foregroundStyle(muted)
    }
  }
}

struct ColorChoice: View {
  @Binding var black: Bool
  var title: String
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title.uppercased()).eyebrow()
      HStack(spacing: 8) {
        ForEach([false, true], id: \.self) { side in
          Button {
            black = side
          } label: {
            HStack {
              PieceColor(black: side)
              Text(side ? "Black" : "White").fontWeight(.semibold)
            }.frame(maxWidth: .infinity).frame(height: 34)
              .background(
                black == side ? leaf.opacity(0.15) : Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 7)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 7).stroke(
                  black == side ? leaf : stroke, lineWidth: 1.5))
          }.buttonStyle(.plain).accessibilityAddTraits(black == side ? .isSelected : [])
        }
      }
    }
  }
}

struct NewGame: View {
  @State var draft: GameSettings
  @ObservedObject var match: Match
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("New game").font(.title.bold())
      Picker("Matchup", selection: $draft.pairing) {
        ForEach(Pairing.allCases, id: \.self) { pair in Text(pair.rawValue).tag(pair) }
      }.controlSize(.large)
      if draft.pairing != .humanEmber { EloControl(elo: $draft.elo).tile(14) }
      ColorChoice(black: $draft.black, title: draft.watching ? "Ember plays" : "Play as")
      Text("\(draft.name(black:false)) as White   ·   \(draft.name(black:true)) as Black").note()
      Divider()
      HStack {
        Spacer()
        Action(name: "Cancel", icon: "xmark") { match.showSetup = false }.keyboardShortcut(
          .cancelAction)
        Action(name: "Start game", icon: "play.fill", primary: true) { match.start(draft) }
          .keyboardShortcut(.defaultAction)
      }
    }.padding(26).frame(width: 410).background(ink).foregroundStyle(light).tint(leaf)
  }
}

struct PieceColor: View {
  let black: Bool
  var body: some View {
    RoundedRectangle(cornerRadius: 3).fill(black ? Color(white: 0.06) : Color.white)
      .frame(width: 14, height: 14).overlay(
        RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.36)))
  }
}

struct PlayerBar: View {
  let name: String
  let black: Bool
  let active: Bool
  var subtitle = ""
  var status = ""
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: name == "Ember" ? "flame.fill" : name == "You" ? "person.fill" : "cpu.fill")
        .font(.system(size: 21, weight: .bold))
        .foregroundStyle(name == "Ember" ? rail : light).frame(width: 40, height: 40)
        .background(
          name == "Ember" ? leaf : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 7) {
          Text(name).font(.system(size: 16, weight: .bold)).lineLimit(1)
          if !subtitle.isEmpty { Text(subtitle).monospacedDigit().note() }
        }
        HStack(spacing: 5) {
          PieceColor(black: black)
          Text(black ? "Black" : "White").font(.callout).foregroundStyle(muted)
        }
      }
      Spacer(minLength: 2)
      if !status.isEmpty {
        HStack(spacing: 6) {
          if active { Circle().fill(leaf).frame(width: 7, height: 7) }
          Text(status).font(.system(size: 12, weight: .bold))
        }.foregroundStyle(active ? leaf : muted).padding(.horizontal, 12).padding(.vertical, 7)
          .background(active ? leaf.opacity(0.11) : Color.clear, in: Capsule())
      }
    }.frame(height: 44)
      .animation(.easeInOut(duration: 0.18), value: active)
      .animation(.easeInOut(duration: 0.18), value: status)
  }
}

struct ScoreSheet: View {
  @ObservedObject var match: Match
  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Text("#").frame(width: 32)
        Text("WHITE").frame(maxWidth: .infinity, alignment: .leading)
        Text("BLACK").frame(maxWidth: .infinity, alignment: .leading)
      }.eyebrow()
      Divider()
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(0..<((match.notation.count + 1) / 2), id: \.self) { i in
              HStack {
                Text("\(i+1).").foregroundStyle(muted).frame(width: 32)
                ForEach(0..<2, id: \.self) { j in
                  let k = i * 2 + j
                  Text(k < match.notation.count ? match.notation[k] : "")
                    .foregroundStyle(k == match.notation.count - 1 ? leaf : light)
                    .fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                }
              }.monospacedDigit().padding(.vertical, 5)
                .background(
                  i % 2 == 0 ? Color.white.opacity(0.04) : .clear,
                  in: RoundedRectangle(cornerRadius: 4)
                ).id(i)
            }
          }
        }.overlay {
          if match.moves.isEmpty { Text("Moves appear here").note() }
        }.onChange(of: match.notation.count, initial: true) { _, n in
          if n > 0 { reader.scrollTo((n - 1) / 2, anchor: .bottom) }
        }
      }
    }
  }
}

struct Play: View {
  @ObservedObject var match: Match
  @AppStorage("soundEffectsEnabled") private var soundEffectsEnabled = true
  let boardSize: CGFloat
  var ready: Bool { match.settings.watching && !match.running && match.moves.isEmpty }
  func bar(_ black: Bool) -> some View {
    let active = match.blackToMove == black && !match.ended
    let bot = match.settings.bot(black: black)
    let status =
      match.ended
      ? (match.state == "Checkmate" && match.blackToMove != black ? "Winner" : "")
      : !active ? "" : match.thinking ? "Thinking…" : ready ? "Moves first" : "To move"
    return PlayerBar(
      name: match.settings.name(black: black), black: black, active: active,
      subtitle: bot == .stockfish ? "\(match.settings.elo.formatted()) Elo" : "", status: status)
  }
  var body: some View {
    HStack(alignment: .top, spacing: 20) {
      VStack(spacing: 8) {
        bar(!match.flipped)
        Chessboard(
          fen: match.fen, emphasis: match.moves.last ?? "", selected: match.selected,
          legal: match.legal, flipped: match.flipped, onTap: match.pick
        )
        .frame(width: boardSize, height: boardSize)
        bar(match.flipped)
      }.frame(width: boardSize)
      VStack(alignment: .leading, spacing: 12) {
        if match.settings.pairing != .humanEmber {
          VStack(alignment: .leading, spacing: 14) {
            if ready {
              ColorChoice(
                black: Binding(get: { match.settings.black }, set: { match.setEmberBlack($0) }),
                title: "Ember plays")
            }
            EloControl(elo: $match.settings.elo)
            if !ready { Text("Applies on Stockfish’s next turn.").note() }
          }.tile(16)
        }
        VStack(alignment: .leading, spacing: 14) {
          HStack {
            Text(match.status).font(.title3.bold())
            Spacer(minLength: 2)
            Button {
              soundEffectsEnabled.toggle()
            } label: {
              Image(systemName: soundEffectsEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 30)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).help(
              soundEffectsEnabled ? "Mute move sounds" : "Enable move sounds"
            )
            .accessibilityLabel(soundEffectsEnabled ? "Mute move sounds" : "Enable move sounds")
          }
          if let fault = match.fault { Text(fault).foregroundStyle(warning) }
          if !match.detail.isEmpty {
            Text(match.detail).note().lineLimit(1).minimumScaleFactor(0.75)
          }
          if !match.promotion.isEmpty {
            HStack {
              ForEach(match.promotion, id: \.self) { m in
                Button(
                  ["q": "Queen", "r": "Rook", "b": "Bishop", "n": "Knight"][String(m.suffix(1))]
                    ?? m
                ) { match.play(m) }.controlSize(.small)
              }
            }
          }
          if match.settings.watching || match.fault != nil || match.ended {
            Button {
              if match.ended {
                match.showSetup = true
              } else if match.running {
                match.pause()
              } else {
                match.resume()
              }
            } label: {
              Label(
                match.ended
                  ? "New game"
                  : match.fault != nil
                    ? "Retry"
                    : match.running ? "Pause match" : ready ? "Start match" : "Resume match",
                systemImage: match.ended ? "plus" : match.running ? "pause.fill" : "play.fill"
              )
              .font(.system(size: 16, weight: .bold)).frame(maxWidth: .infinity).frame(height: 43)
              .foregroundStyle(match.running ? light : rail)
              .background(
                match.running ? Color.white.opacity(0.12) : leaf,
                in: RoundedRectangle(cornerRadius: 8)
              )
              .shadow(color: .black.opacity(0.2), radius: 1, y: 2)
            }.buttonStyle(.plain)
          }
          if match.ended {
            Action(
              name: match.copiedPGN ? "PGN copied" : "Copy PGN",
              icon: match.copiedPGN ? "checkmark" : "doc.on.doc",
              primary: true
            ) { match.copyPGN() }.frame(maxWidth: .infinity)
          }
          ScoreSheet(match: match)
          HStack {
            if !match.settings.watching {
              Action(name: "Undo", icon: "arrow.uturn.backward") { match.undo() }.disabled(
                !match.canUndo && match.promotion.isEmpty)
            }
            Spacer()
            Action(name: "Flip board", icon: "arrow.triangle.2.circlepath") {
              match.flipped.toggle()
            }.keyboardShortcut("f", modifiers: [])
          }
        }.tile(16)
      }.frame(width: 300, height: boardSize + 104)
    }.sheet(isPresented: $match.showSetup) { NewGame(draft: match.settings, match: match) }
  }
}
struct Replay: View {
  let game: GameLog
  @State var flipped = false
  @State var index = 0
  @State var fen = startFen
  @State var error = ""
  @State var notation = [String]()
  @Environment(\.dismiss) var dismiss
  func player(_ black: Bool) -> some View {
    let ours = (game.color < 0) == black
    return PlayerBar(
      name: ours ? "Ember" : game.against, black: black,
      active: index < game.line.count && (index % 2 == 1) == black,
      status: index < game.line.count && (index % 2 == 1) == black ? "To move" : "")
  }
  func export() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Ember-\(game.id)-\(game.game).pgn"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let rival = game.against.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(
      of: "\\", with: "/")
    let score =
      game.score == 0.5 ? "1/2-1/2" : (game.color == 1) == (game.score == 1) ? "1-0" : "0-1"
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy.MM.dd"
    let day = date.string(from: Date(timeIntervalSince1970: (Double(game.id) ?? 0) / 1000))
    var text = """
      [Event "Ember \(game.mode)"]
      [Site "Local"]
      [Date "\(day)"]
      [Round "\(game.game)"]
      [White "\(game.color>0 ? "Ember":rival)"]
      [Black "\(game.color<0 ? "Ember":rival)"]
      [Result "\(score)"]

      """
    text += "\n"
    for (i, m) in notation.enumerated() {
      if i % 12 == 0 && i > 0 { text += "\n" }
      if i % 2 == 0 { text += "\(i/2+1). " }
      text += m + " "
    }
    do { try (text + score + "\n").write(to: url, atomically: true, encoding: .utf8) } catch {
      self.error = error.localizedDescription
    }
  }
  func show(_ i: Int) {
    index = max(0, min(i, game.line.count))
    do {
      fen = try runBundledTool("ember", ["--board"] + game.line.prefix(index)).components(
        separatedBy: "\n")[0]
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    VStack(spacing: 16) {
      HStack {
        Text("Game \(game.game)  ·  \(game.against)").font(.title2.bold())
        Spacer()
        Button("Export PGN") { export() }.disabled(notation.count != game.line.count)
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      VStack(spacing: 8) {
        player(!flipped)
        Chessboard(fen: fen, emphasis: index == 0 ? "" : game.line[index - 1], flipped: flipped)
          .frame(width: 382, height: 382)
        player(flipped)
      }.frame(width: 382)
      HStack {
        Button {
          flipped.toggle()
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
        }.help("Flip board").accessibilityLabel("Flip board")
        Button {
          show(0)
        } label: {
          Image(systemName: "backward.end.fill")
        }
        Button {
          show(index - 1)
        } label: {
          Image(systemName: "chevron.left")
        }.keyboardShortcut(.leftArrow, modifiers: [])
        Text(
          index == 0
            ? "Starting position"
            : "\(index) / \(game.line.count)    \(notation.count>=index ? notation[index-1]:game.line[index-1])"
        ).monospacedDigit().frame(width: 155)
        Button {
          show(index + 1)
        } label: {
          Image(systemName: "chevron.right")
        }.keyboardShortcut(.rightArrow, modifiers: [])
        Button {
          show(game.line.count)
        } label: {
          Image(systemName: "forward.end.fill")
        }
      }
      if !game.highlight.isEmpty {
        Button("\(game.highlight)  ·  \(game.move)") { show(game.ply) }.tint(leaf)
      }
      Text(
        error.isEmpty
          ? "\(game.color==1 ? "White":"Black")  ·  \(game.result)  ·  \(game.reason)" : error
      ).note()
    }.padding(26).frame(width: 520).background(ink).onAppear {
      do {
        notation = try runBundledTool("ember", ["--notation"] + game.line).split(whereSeparator: {
          $0.isWhitespace
        }).map(String.init)
      } catch { self.error = error.localizedDescription }
      show(game.ply > 0 ? game.ply : game.line.count)
    }
  }
}
