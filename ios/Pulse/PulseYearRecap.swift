import Foundation
import SwiftUI
import Combine
import CoreGraphics

struct PulseYearRecapStats {
    struct Song: Identifiable {
        let track: PulseTrack
        let plays: Int
        var id: String { track.id }
    }
    struct Artist: Identifiable {
        let name: String
        let plays: Int
        let artworkTrack: PulseTrack
        var id: String { name }
    }
    let year: Int
    let plays: Int
    let uniqueTracks: Int
    let listeningDays: Int
    let unavailablePlays: Int
    let isPartial: Bool
    let songs: [Song]
    let artists: [Artist]
    let firstSavedSong: Song?
    let firstSavedAt: Date?

    static func years(history: [PulseHistory], now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        let parsers = dateParsers()
        let current = calendar.component(.year, from: now)
        let recorded = history.compactMap { parse($0.at, parsers: parsers) }.filter { $0 <= now }.map { calendar.component(.year, from: $0) }
        return Set(recorded + [current]).sorted(by: >)
    }
    static func make(year: Int, history: [PulseHistory], tracks: [PulseTrack], now: Date = Date(), calendar: Calendar = .current) -> Self {
        let parsers = dateParsers()
        let records: [(String, Date)] = history.compactMap { entry -> (String, Date)? in
            guard let date = parse(entry.at, parsers: parsers), date <= now, calendar.component(.year, from: date) == year else { return nil }
            return (entry.id, date)
        }
        let known: [String: PulseTrack] = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let counts: [String: Int] = Dictionary(records.map { ($0.0, 1) }, uniquingKeysWith: +)
        let songs: [Song] = counts.compactMap { id, plays -> Song? in known[id].map { Song(track: $0, plays: plays) } }.sorted { a, b in
            a.plays == b.plays ? a.track.id < b.track.id : a.plays > b.plays
        }
        var artistCounts: [String: (name: String, plays: Int, track: PulseTrack)] = [:]
        for song in songs {
            let name = song.track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
            if var artist = artistCounts[key] { artist.plays += song.plays; artistCounts[key] = artist }
            else { artistCounts[key] = (name, song.plays, song.track) }
        }
        let artists: [Artist] = artistCounts.values.map { Artist(name: $0.name, plays: $0.plays, artworkTrack: $0.track) }.sorted { a, b in
            a.plays == b.plays ? a.name < b.name : a.plays > b.plays
        }
        let oldest = records.min { a, b in a.1 == b.1 ? a.0 < b.0 : a.1 < b.1 }
        let first = oldest.flatMap { entry in known[entry.0].map { Song(track: $0, plays: counts[entry.0] ?? 0) } }
        return Self(year: year, plays: records.count, uniqueTracks: counts.count,
                    listeningDays: Set(records.map { calendar.startOfDay(for: $0.1) }).count,
                    unavailablePlays: records.filter { known[$0.0] == nil }.count,
                    // History is now stored without the old 500-entry ceiling.
                    isPartial: false, songs: songs, artists: artists, firstSavedSong: first, firstSavedAt: oldest?.1)
    }
    private static func dateParsers() -> [ISO8601DateFormatter] {
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [fractional, ISO8601DateFormatter()]
    }
    private static func parse(_ value: String, parsers: [ISO8601DateFormatter]) -> Date? {
        parsers.lazy.compactMap { $0.date(from: value) }.first
    }
}

enum PulseYearRecapSlide: String, Identifiable {
    case intro, firstSong, numbers, topSong, topArtist, topFive, summary, empty
    var id: String { rawValue }
    static func available(for recap: PulseYearRecapStats) -> [Self] {
        guard recap.plays > 0 else { return [.intro, .empty] }
        var result: [Self] = [.intro]
        if recap.firstSavedSong != nil { result.append(.firstSong) }
        result.append(.numbers)
        if !recap.songs.isEmpty { result.append(.topSong) }
        if !recap.artists.isEmpty { result.append(.topArtist) }
        if !recap.songs.isEmpty { result.append(.topFive) }
        result.append(.summary)
        return result
    }
}

private enum PulseRecapTone: Int {
    case lavender, lime, coral
    var color: Color {
        switch self {
        case .lavender: return Color(red: 175/255, green: 160/255, blue: 255/255)
        case .lime: return Color(red: 208/255, green: 240/255, blue: 112/255)
        case .coral: return Color(red: 255/255, green: 146/255, blue: 139/255)
        }
    }
    var companion: Color { self == .lime ? PulseRecapTone.lavender.color : PulseRecapTone.lime.color }
}

// One small, deterministic texture, shared by every story. No animated noise.
private enum PulseRecapGrain {
    static let image: CGImage? = {
        let width = 96
        var seed: UInt32 = 2026
        let pixels: [UInt8] = (0..<(width * width)).map { _ in
            seed = 1664525 &* seed &+ 1013904223
            return UInt8(truncatingIfNeeded: seed >> 24)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

private struct PulseRecapBackdrop: View, Equatable {
    let tone: PulseRecapTone
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("pulse_reduce_motion") private var appReduceMotion = false
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.tone == rhs.tone }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(white: 0.065)
                // One lightweight canvas drives both the home banner and the recap stories.
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: phase != .active || reduceMotion || appReduceMotion)) { timeline in
                    let time = (reduceMotion || appReduceMotion) ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    Canvas(rendersAsynchronously: true) { context, size in
                        context.addFilter(.blur(radius: 24))
                        for index in 0..<3 {
                            let angle = time * 0.26 + Double(index) * 2.094
                            let center = CGPoint(x: size.width * (0.5 + 0.38 * sin(angle)),
                                                 y: size.height * (0.5 + 0.42 * cos(angle * 0.83)))
                            let radius = max(size.width, 240) * (0.30 + 0.04 * sin(angle))
                            let rect = CGRect(x: center.x - radius, y: center.y - radius * 0.65,
                                              width: radius * 2, height: radius * 1.3)
                            let color = index.isMultiple(of: 2) ? tone.color : tone.companion
                            let opacity = 0.24 + 0.32 * (0.5 + 0.5 * sin(angle * 1.3))
                            context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(opacity)), lineWidth: 32)
                            context.fill(Path(ellipseIn: rect.insetBy(dx: radius * 0.3, dy: radius * 0.15)), with: .color(color.opacity(opacity * 0.22)))
                        }
                    }
                }
                LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.58), .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                if let grain = PulseRecapGrain.image {
                    Image(decorative: grain, scale: 1).resizable(resizingMode: .tile)
                        .frame(width: geometry.size.width, height: geometry.size.height).opacity(0.055).blendMode(.screen)
                }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PulseYearRecapEntry: View {
    let open: () -> Void
    private var year: Int { Calendar.current.component(.year, from: Date()) }
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Pulse").font(PulseTheme.heading(20)).foregroundStyle(.white)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Твой").font(PulseTheme.display(34))
                        Text(String(year)).font(PulseTheme.display(67)).minimumScaleFactor(0.7).lineLimit(1)
                    }.foregroundStyle(PulseRecapTone.lavender.color)
                    Spacer(minLength: 0)
                }
                HStack {
                    Text("Год, который звучал по-твоему").font(PulseTheme.body(13)).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
                    Spacer(minLength: 12)
                    Text("Смотреть итоги").font(PulseTheme.body(12, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 15).padding(.vertical, 12).background(.white, in: Capsule()).fixedSize()
                }
            }.padding(24).frame(maxWidth: .infinity, minHeight: 250, alignment: .leading)
                .background(PulseRecapBackdrop(tone: .lavender).equatable()).clipShape(RoundedRectangle(cornerRadius: 22))
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Открыть итоги \(String(year)) года")
    }
}

struct PulseYearRecapView: View {
    @ObservedObject var store: PulseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var years: [Int] = []
    @State private var recap: PulseYearRecapStats?
    @State private var index = 0
    @State private var progress = 0.0
    @State private var paused = false
    @State private var holding = false
    @State private var touchBegan: Date?
    @State private var lastTick = Date()
    private let ticker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    private let duration = 7.0
    private var slides: [PulseYearRecapSlide] { recap.map(PulseYearRecapSlide.available) ?? [.intro] }
    private var slide: PulseYearRecapSlide { slides[min(index, slides.count - 1)] }
    private var tone: PulseRecapTone {
        switch slide {
        case .firstSong, .topFive: return .coral
        case .numbers, .topArtist: return .lime
        default: return .lavender
        }
    }
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 700
            VStack(spacing: compact ? 12 : 20) {
                chrome
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    if let recap {
                        story(recap, compact: compact, width: geometry.size.width)
                            .id(slide).transition(.opacity).allowsHitTesting(false)
                    } else { ProgressView().tint(.white) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(storyGesture(width: geometry.size.width))
                .accessibilityAction(named: "Следующий экран") { advance(1) }
                .accessibilityAction(named: "Предыдущий экран") { advance(-1) }
                footer
            }
            .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 12)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(PulseRecapBackdrop(tone: tone).equatable())
        .preferredColorScheme(.dark).tint(.white)
        .onAppear(perform: rebuild)
        .onDisappear { paused = true; holding = false }
        .onChange(of: year) { _, _ in index = 0; rebuild(); restartProgress() }
        .onChange(of: store.state.history) { _, _ in rebuild() }
        .onChange(of: store.tracks) { _, _ in rebuild() }
        .onChange(of: phase) { _, _ in lastTick = Date(); holding = false; touchBegan = nil }
        .onReceive(ticker) { now in
            guard phase == .active, !paused, !holding, !reduceMotion, index < slides.count - 1 else { return }
            let delta = min(0.25, max(0, now.timeIntervalSince(lastTick)))
            lastTick = now
            progress += delta / duration
            if progress >= 1 { advance(1) }
        }
        #if os(macOS)
        .frame(width: 520, height: 850)
        #endif
    }
    private var chrome: some View {
        VStack(spacing: 17) {
            HStack(spacing: 4) {
                ForEach(slides.indices, id: \.self) { position in
                    GeometryReader { geometry in
                        Capsule().fill(.white.opacity(0.23))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white).frame(width: geometry.size.width * (position < index ? 1 : position == index ? min(1, progress) : 0))
                            }
                    }.frame(height: 3)
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Экран \(index + 1) из \(slides.count)")
            HStack(spacing: 8) {
                Text("Pulse").font(PulseTheme.heading(22))
                Spacer()
                if years.count > 1 {
                    Menu { ForEach(years, id: \.self) { value in Button(String(value)) { year = value } } } label: {
                        HStack(spacing: 5) { Text(String(year)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                            .font(PulseTheme.body(13, weight: .bold)).frame(height: 40)
                    }.fixedSize().accessibilityLabel("Выбрать год")
                }
                Button { paused.toggle(); lastTick = Date() } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 40)
                }.buttonStyle(.plain).accessibilityLabel(paused ? "Продолжить истории" : "Приостановить истории")
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).frame(width: 40, height: 40) }
                    .buttonStyle(.plain).accessibilityLabel("Закрыть итоги года")
            }.foregroundStyle(.white)
        }
    }
    @ViewBuilder private func story(_ recap: PulseYearRecapStats, compact: Bool, width: CGFloat) -> some View {
        switch slide {
        case .intro:
            VStack(alignment: .leading, spacing: 22) {
                Spacer(minLength: 0)
                Text("Твой\n\(String(year))").font(PulseTheme.display(compact ? 76 : 94)).foregroundStyle(PulseRecapTone.lavender.color).lineSpacing(-8).minimumScaleFactor(0.6).lineLimit(2)
                Text("Всё, что\nзвучало с тобой.").font(PulseTheme.body(compact ? 30 : 38, weight: .heavy)).foregroundStyle(PulseRecapTone.lime.color).fixedSize(horizontal: false, vertical: true)
                Text("Вспомним музыку из твоей истории Pulse.").font(PulseTheme.body(15)).foregroundStyle(.white.opacity(0.72)).frame(maxWidth: 270, alignment: .leading)
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .firstSong:
            if let song = recap.firstSavedSong {
                songStory(song, heading: "С этой записи начинается\nтвоя сохранившаяся история.", compact: compact, width: width,
                          detail: "Первый трек в сохранённой истории \(String(year))" + (recap.firstSavedAt.map { " · " + $0.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU"))) } ?? ""))
            }
        case .numbers:
            VStack(alignment: .leading, spacing: compact ? 14 : 22) {
                Text("Музыка\nбыла рядом.").font(PulseTheme.display(compact ? 39 : 48)).foregroundStyle(tone.color).lineLimit(2)
                Spacer(minLength: 0)
                Text(String(recap.plays)).font(PulseTheme.display(compact ? 92 : 116)).foregroundStyle(tone.color).minimumScaleFactor(0.6).lineLimit(1)
                Text("прослушиваний\nв сохранённой истории").font(PulseTheme.body(23, weight: .bold)).foregroundStyle(.white)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 28) {
                    number(recap.uniqueTracks, caption: "разных треков")
                    number(recap.listeningDays, caption: "дней с музыкой")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
        case .topSong:
            if let song = recap.songs.first { songStory(song, heading: "Этот трек\nхотелось повторять.", compact: compact, width: width, detail: "В сохранённой истории: \(song.plays)") }
        case .topArtist:
            if let artist = recap.artists.first {
                VStack(spacing: compact ? 16 : 24) {
                    Text("Твой главный\nисполнитель").font(PulseTheme.display(compact ? 35 : 44)).foregroundStyle(tone.color).multilineTextAlignment(.center).lineLimit(2)
                    Spacer(minLength: 0)
                    PulseArtistPortrait(artist: artist.name, tracks: [artist.artworkTrack], size: compact ? 180 : 230)
                    Text(artist.name).font(PulseTheme.body(compact ? 38 : 48, weight: .heavy)).foregroundStyle(tone.color).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.55)
                    Text("В сохранённой истории: \(artist.plays)").font(PulseTheme.body(15)).foregroundStyle(.white.opacity(0.75))
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity)
            }
        case .topFive:
            VStack(alignment: .leading, spacing: compact ? 18 : 28) {
                Text("Твои главные\nтреки").font(PulseTheme.display(compact ? 37 : 47)).foregroundStyle(tone.color).lineLimit(2)
                Spacer(minLength: 0)
                ForEach(Array(recap.songs.prefix(5).enumerated()), id: \.element.id) { position, song in
                    HStack(spacing: 12) {
                        Text(String(position + 1)).font(PulseTheme.body(26, weight: .heavy)).foregroundStyle(tone.color).frame(width: 27)
                        PulseArtworkView(track: song.track, size: compact ? 43 : 54, radius: 5)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(song.track.title).font(PulseTheme.body(compact ? 17 : 20, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                            Text(song.track.artist).font(PulseTheme.body(12)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(String(song.plays)).font(PulseTheme.body(13, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .summary:
            VStack(alignment: .leading, spacing: compact ? 16 : 24) {
                Text("Вот так\nзвучал твой\n\(String(year)).").font(PulseTheme.display(compact ? 43 : 55)).foregroundStyle(tone.color).lineLimit(3).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                if let song = recap.songs.first {
                    HStack(spacing: 16) {
                        PulseArtworkView(track: song.track, size: compact ? 86 : 110, radius: 9)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Трек на повторе").font(PulseTheme.body(12)).foregroundStyle(.white.opacity(0.65))
                            Text(song.track.title).font(PulseTheme.body(22, weight: .heavy)).foregroundStyle(.white).lineLimit(2)
                            Text(song.track.artist).font(PulseTheme.body(14)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                }
                if let artist = recap.artists.first {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Главный исполнитель").font(PulseTheme.body(12)).foregroundStyle(.white.opacity(0.65))
                        Text(artist.name).font(PulseTheme.body(27, weight: .heavy)).foregroundStyle(PulseRecapTone.lime.color).lineLimit(2)
                    }
                }
                HStack(spacing: 24) { number(recap.plays, caption: "прослушиваний"); number(recap.uniqueTracks, caption: "разных треков") }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .empty:
            VStack(alignment: .leading, spacing: 22) {
                Text("Этот год\nещё зазвучит.").font(PulseTheme.display(compact ? 40 : 52)).foregroundStyle(tone.color).lineLimit(3)
                Text("В истории за \(String(year)) пока нет записей. Слушай музыку в Pulse — и здесь появятся твои треки и исполнители.").font(PulseTheme.body(18)).foregroundStyle(.white.opacity(0.8))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func songStory(_ song: PulseYearRecapStats.Song, heading: String, compact: Bool, width: CGFloat, detail: String) -> some View {
        VStack(spacing: compact ? 16 : 23) {
            Text(heading).font(PulseTheme.body(compact ? 24 : 30, weight: .heavy)).foregroundStyle(tone.color).multilineTextAlignment(.center).lineLimit(3)
            Spacer(minLength: 0)
            PulseArtworkView(track: song.track, size: min(width - 96, compact ? 210 : 270), radius: 9).rotationEffect(.degrees(-3))
            VStack(spacing: 8) {
                Text(song.track.title).font(PulseTheme.body(compact ? 31 : 39, weight: .heavy)).foregroundStyle(tone.color).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.65)
                Text(song.track.artist).font(PulseTheme.body(17)).foregroundStyle(.white.opacity(0.82)).multilineTextAlignment(.center).lineLimit(2)
                Text(detail).font(PulseTheme.body(12)).foregroundStyle(.white.opacity(0.62)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity)
    }
    private func number(_ value: Int, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(value)).font(PulseTheme.body(35, weight: .heavy)).foregroundStyle(tone.color).minimumScaleFactor(0.6).lineLimit(1)
            Text(caption).font(PulseTheme.body(12)).foregroundStyle(.white.opacity(0.73)).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button { advance(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 44) }.buttonStyle(.plain).disabled(index == 0).opacity(index == 0 ? 0.3 : 1).accessibilityLabel("Предыдущий экран")
                Spacer(minLength: 0)
                if slide == .summary, let recap {
                    ShareLink(item: shareText(recap)) { Text("Поделиться итогами").font(PulseTheme.body(14, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 46).background(tone.color, in: Capsule()) }
                } else if let songs = playableSongs, let first = songs.first {
                    Button { paused = true; store.play(first, within: songs) } label: {
                        HStack(spacing: 8) { Image(systemName: "play.fill"); Text(slide == .topFive ? "Слушать топ" : "Слушать") }.font(PulseTheme.body(14, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 22).frame(height: 46).background(tone.color, in: Capsule())
                    }.buttonStyle(.plain)
                } else {
                    Button { if index == slides.count - 1 { dismiss() } else { advance(1) } } label: { Text(index == slides.count - 1 ? "Закрыть" : "Дальше").font(PulseTheme.body(14, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 24).frame(height: 46).background(tone.color, in: Capsule()) }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button { advance(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 44) }.buttonStyle(.plain).disabled(index == slides.count - 1).opacity(index == slides.count - 1 ? 0.3 : 1).accessibilityLabel("Следующий экран")
            }.foregroundStyle(.white)
            Text(recap?.isPartial == true ? "По последним 500 записям истории Pulse" : "По сохранённой истории Pulse")
                .font(PulseTheme.body(11)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center)
        }
    }
    private var playableSongs: [PulseTrack]? {
        guard let recap else { return nil }
        switch slide {
        case .firstSong: return recap.firstSavedSong.map { [$0.track] }
        case .topSong: return recap.songs.first.map { [$0.track] }
        case .topFive: return recap.songs.map(\.track)
        case .topArtist: return recap.artists.first.map { artist in recap.songs.filter { $0.track.artist.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU")) == artist.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU")) }.map(\.track) }
        default: return nil
        }
    }
    private func storyGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in if touchBegan == nil { touchBegan = Date() }; holding = true }
            .onEnded { value in
                let elapsed = touchBegan.map { Date().timeIntervalSince($0) } ?? 0
                holding = false; touchBegan = nil; lastTick = Date()
                let x = value.translation.width, y = value.translation.height
                if abs(x) > 45 && abs(x) > abs(y) { advance(x < 0 ? 1 : -1) }
                else if abs(x) < 15 && abs(y) < 15 && elapsed < 0.3 { advance(value.startLocation.x < width * 0.32 ? -1 : 1) }
            }
    }
    private func advance(_ direction: Int) {
        let next = max(0, min(slides.count - 1, index + direction))
        guard next != index else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { index = next; restartProgress() }
    }
    private func restartProgress() { progress = index == slides.count - 1 ? 1 : 0; lastTick = Date() }
    private func rebuild() {
        years = PulseYearRecapStats.years(history: store.state.history)
        recap = PulseYearRecapStats.make(year: year, history: store.state.history, tracks: store.tracks)
        index = min(index, slides.count - 1)
        lastTick = Date()
    }
    private func shareText(_ recap: PulseYearRecapStats) -> String {
        var lines = ["Мой \(String(year)) в Pulse", "\(recap.plays) прослушиваний · \(recap.uniqueTracks) разных треков · \(recap.listeningDays) дней с музыкой"]
        if let artist = recap.artists.first { lines.append("Главный исполнитель: " + artist.name) }
        if let song = recap.songs.first { lines.append("Трек на повторе: " + song.track.artist + " — " + song.track.title) }
        lines.append("По всей сохранённой истории Pulse.")
        return lines.joined(separator: "\n")
    }
}
