import Foundation
import SwiftUI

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
        return Self(year: year, plays: records.count, uniqueTracks: counts.count,
                    listeningDays: Set(records.map { calendar.startOfDay(for: $0.1) }).count,
                    unavailablePlays: records.filter { known[$0.0] == nil }.count,
                    isPartial: history.count >= 500, songs: songs, artists: artists)
    }
    private static func dateParsers() -> [ISO8601DateFormatter] {
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [fractional, ISO8601DateFormatter()]
    }
    private static func parse(_ value: String, parsers: [ISO8601DateFormatter]) -> Date? {
        parsers.lazy.compactMap { $0.date(from: value) }.first
    }
}

struct PulseYearRecapEntry: View {
    let open: () -> Void
    private var year: Int { Calendar.current.component(.year, from: Date()) }
    var body: some View {
        Button(action: open) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Твой \(String(year))").font(PulseTheme.display(27))
                    Text("Музыка, к которой ты возвращался").font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
                }
                Spacer(minLength: 4)
                Image(systemName: "sparkles").font(.system(size: 26, weight: .light)).foregroundStyle(PulseTheme.accent)
            }
            .padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 24).fill(PulseTheme.panel)
                    .overlay(alignment: .trailing) { Circle().fill(PulseTheme.accent.opacity(0.11)).frame(width: 160, height: 160).blur(radius: 30).offset(x: 40) }
                    .clipShape(RoundedRectangle(cornerRadius: 24))
            }
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(PulseTheme.accent.opacity(0.18), lineWidth: 1))
        }.buttonStyle(PulseTactileButton()).accessibilityLabel("Итоги года, \(String(year))")
    }
}

struct PulseYearRecapView: View {
    @ObservedObject var store: PulseStore
    @Environment(\.dismiss) private var dismiss
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var years: [Int] = []
    @State private var recap: PulseYearRecapStats?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack {
                    Text("Итоги года").font(PulseTheme.body(15, weight: .medium)).foregroundStyle(PulseTheme.muted)
                    Spacer()
                    if years.count > 1 {
                        Menu { ForEach(years, id: \.self) { value in Button(String(value)) { year = value } } } label: {
                            HStack(spacing: 6) { Text(String(year)); Image(systemName: "chevron.down").font(.caption2) }.font(PulseTheme.body(14, weight: .medium))
                        }.fixedSize()
                    }
                    Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }.buttonStyle(PulseTactileButton()).accessibilityLabel("Закрыть итоги года")
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(year)).font(PulseTheme.display(76)).foregroundStyle(PulseTheme.gradient).minimumScaleFactor(0.6).lineLimit(1)
                    Text("Твой год в музыке").font(PulseTheme.display(27))
                    Text("По сохранённой истории Pulse").font(PulseTheme.body(14)).foregroundStyle(PulseTheme.muted)
                }.padding(.vertical, 12)
                if let recap, recap.plays > 0 {
                    HStack(spacing: 10) {
                        metric(recap.plays, "Прослушиваний")
                        metric(recap.uniqueTracks, "Разных треков")
                        metric(recap.listeningDays, "Дней с музыкой")
                    }
                    if let artist = recap.artists.first {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Исполнитель года").font(PulseTheme.body(13, weight: .medium)).foregroundStyle(PulseTheme.muted)
                            HStack(spacing: 18) {
                                PulseArtworkView(track: artist.artworkTrack, size: 96, radius: 48)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(artist.name).font(PulseTheme.body(25, weight: .bold)).lineLimit(3)
                                    Text("\(artist.plays) в сохранённой истории").font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted)
                                }
                            }
                        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 25))
                    }
                    if !recap.songs.isEmpty {
                        VStack(alignment: .leading, spacing: 15) {
                            HStack {
                                Text("Твои главные треки").font(PulseTheme.body(20, weight: .bold))
                                Spacer()
                                Button {
                                    let songs = recap.songs.map(\.track)
                                    if let first = songs.first { store.play(first, within: songs) }
                                } label: { Image(systemName: "play.fill").frame(width: 40, height: 40).background(PulseTheme.accent, in: Circle()).foregroundStyle(.black) }.buttonStyle(PulseTactileButton()).accessibilityLabel("Слушать главные треки года")
                            }
                            ForEach(Array(recap.songs.prefix(5).enumerated()), id: \.element.id) { index, song in
                                Button { store.play(song.track, within: recap.songs.map(\.track)) } label: {
                                    HStack(spacing: 12) {
                                        Text(String(index + 1)).font(PulseTheme.body(13, weight: .medium).monospacedDigit()).foregroundStyle(PulseTheme.muted).frame(width: 18)
                                        PulseArtworkView(track: song.track, size: 48, radius: 12)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(song.track.title).font(PulseTheme.body(15, weight: .medium)).lineLimit(1)
                                            Text(song.track.artist).font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text(String(song.plays)).font(PulseTheme.body(14).monospacedDigit()).foregroundStyle(PulseTheme.accent)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(PulseTactileButton()).accessibilityLabel("\(song.track.artist), \(song.track.title), записей в истории: \(song.plays)")
                            }
                        }
                    }
                    if recap.artists.count > 1 {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("На повторе").font(PulseTheme.body(20, weight: .bold))
                            ForEach(Array(recap.artists.prefix(5).enumerated()), id: \.element.id) { index, artist in
                                HStack(spacing: 12) {
                                    Text(String(index + 1)).font(PulseTheme.body(13)).foregroundStyle(PulseTheme.muted).frame(width: 18)
                                    Text(artist.name).font(PulseTheme.body(15, weight: .medium)).lineLimit(2)
                                    Spacer()
                                    Text(String(artist.plays)).font(PulseTheme.body(14).monospacedDigit()).foregroundStyle(PulseTheme.accent)
                                }
                            }
                        }.padding(22).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 25))
                    }
                    if recap.isPartial {
                        Text("История содержит последние 500 прослушиваний. Здесь показаны сохранившиеся записи за \(String(year)), а не вся активность за год.").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                    if recap.unavailablePlays > 0 {
                        Text("Записей о треках, которых уже нет в каталоге: \(recap.unavailablePlays). Они учтены в общих числах.").font(PulseTheme.body(12)).foregroundStyle(PulseTheme.muted)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "music.note").font(.system(size: 30)).foregroundStyle(PulseTheme.accent)
                        Text("У этого года ещё нет истории").font(PulseTheme.body(22, weight: .bold))
                        Text("Слушай музыку в Pulse — здесь появятся треки и исполнители, к которым ты возвращаешься.").font(PulseTheme.body(15)).foregroundStyle(PulseTheme.muted)
                    }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 25))
                }
            }.padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(PulseAmbientBackground()).preferredColorScheme(.dark).tint(PulseTheme.accent)
        .onAppear(perform: rebuild)
        .onChange(of: year) { _, _ in rebuild() }
        .onChange(of: store.state.history) { _, _ in rebuild() }
        .onChange(of: store.tracks) { _, _ in rebuild() }
        #if os(macOS)
        .frame(width: 680, height: 800)
        #endif
    }
    private func rebuild() {
        years = PulseYearRecapStats.years(history: store.state.history)
        recap = PulseYearRecapStats.make(year: year, history: store.state.history, tracks: store.tracks)
    }
    private func metric(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(value)).font(PulseTheme.body(28, weight: .bold).monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(PulseTheme.body(10)).foregroundStyle(PulseTheme.muted).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(PulseTheme.panel, in: RoundedRectangle(cornerRadius: 20))
    }
}
