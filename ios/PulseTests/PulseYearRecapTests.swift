import XCTest
#if os(iOS)
@testable import Pulse
#else
@testable import PulseMac
#endif

final class PulseYearRecapTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 11 * 3600)!
        return value
    }
    private var now: Date { ISO8601DateFormatter().date(from: "2027-01-02T00:00:00Z")! }
    private func song(_ id: String, _ artist: String) -> PulseTrack {
        PulseTrack(id: id, title: id, artist: artist, album: nil, genres: nil, artwork: nil, audio: "https://test.invalid/audio")
    }
    func testCountsRecordedPlaysAndLocalDaysWithoutInventingUnavailableMetadata() {
        let history = [PulseHistory(id: "a", at: "2025-12-31T14:00:00Z"),
                       PulseHistory(id: "a", at: "2026-01-01T04:00:00.123Z"),
                       PulseHistory(id: "b", at: "2026-06-02T02:00:00Z"),
                       PulseHistory(id: "gone", at: "2026-06-02T03:00:00Z"),
                       PulseHistory(id: "a", at: "2026-12-31T14:00:00Z"),
                       PulseHistory(id: "a", at: "not-a-date"),
                       PulseHistory(id: "a", at: "2030-01-01T00:00:00Z")]
        let recap = PulseYearRecapStats.make(year: 2026, history: history, tracks: [song("a", "Artist"), song("b", "artist")], now: now, calendar: calendar)
        XCTAssertEqual(recap.plays, 4)
        XCTAssertEqual(recap.uniqueTracks, 3)
        XCTAssertEqual(recap.listeningDays, 2)
        XCTAssertEqual(recap.unavailablePlays, 1)
        XCTAssertEqual(recap.songs.map(\.id), ["a", "b"])
        XCTAssertEqual(recap.songs.first?.plays, 2)
        XCTAssertEqual(recap.artists.count, 1)
        XCTAssertEqual(recap.artists.first?.plays, 3)
        XCTAssertFalse(recap.isPartial)
        XCTAssertEqual(PulseYearRecapStats.years(history: history, now: now, calendar: calendar), [2027, 2026])
    }
    func testOldestSavedSongIsChronologicalAndNeverInventsAnUnavailableFirstTrack() {
        let history = [PulseHistory(id: "b", at: "2026-07-01T00:00:00Z"), PulseHistory(id: "a", at: "2026-01-03T00:00:00Z")]
        let recap = PulseYearRecapStats.make(year: 2026, history: history, tracks: [song("a", "A"), song("b", "B")], now: now, calendar: calendar)
        XCTAssertEqual(recap.firstSavedSong?.id, "a")
        XCTAssertEqual(recap.firstSavedAt, ISO8601DateFormatter().date(from: "2026-01-03T00:00:00Z"))
        XCTAssertTrue(PulseYearRecapSlide.available(for: recap).contains(.firstSong))
        let missing = PulseYearRecapStats.make(year: 2026, history: [PulseHistory(id: "gone", at: "2026-01-01T00:00:00Z")] + history, tracks: [song("a", "A"), song("b", "B")], now: now, calendar: calendar)
        XCTAssertNil(missing.firstSavedSong)
        XCTAssertFalse(PulseYearRecapSlide.available(for: missing).contains(.firstSong))
        let empty = PulseYearRecapStats.make(year: 2025, history: [], tracks: [], now: now, calendar: calendar)
        XCTAssertEqual(PulseYearRecapSlide.available(for: empty), [.intro, .empty])
    }
    func testHistoryLimitIsExplicitAndEmptyYearsHaveNoInventedFavorites() {
        let history = Array(repeating: PulseHistory(id: "a", at: "2026-07-01T00:00:00Z"), count: 500)
        let recap = PulseYearRecapStats.make(year: 2026, history: history, tracks: [song("a", "Artist")], now: now, calendar: calendar)
        XCTAssertTrue(recap.isPartial)
        XCTAssertEqual(recap.plays, 500)
        let empty = PulseYearRecapStats.make(year: 2025, history: history, tracks: [song("a", "Artist")], now: now, calendar: calendar)
        XCTAssertEqual(empty.plays, 0)
        XCTAssertTrue(empty.songs.isEmpty)
        XCTAssertTrue(empty.artists.isEmpty)
    }
}
