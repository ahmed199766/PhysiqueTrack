import XCTest
@testable import PhysiqueTrack

final class CommercialProgressTests: XCTestCase {
    func testCustomRangeIncludesEntireDSTDayAndExcludesNextMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try date(2026, 3, 8, 0, in: calendar)
        let end = try date(2026, 3, 8, 18, in: calendar)
        let next = try date(2026, 3, 9, 0, in: calendar)
        let range = try XCTUnwrap(ProgressAnalyticsRange.custom.bounds(now: end, start: start, end: end, calendar: calendar))
        XCTAssertTrue(range.contains(start))
        XCTAssertTrue(range.contains(end))
        XCTAssertFalse(range.contains(next))
        XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), 23 * 3_600, accuracy: 0.1)
        XCTAssertNil(ProgressAnalyticsRange.custom.bounds(now: end, start: next, end: end, calendar: calendar))
    }

    func testSevenDayRangeUsesSevenLocalCalendarDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try date(2026, 3, 8, 16, in: calendar)
        let lower = try date(2026, 3, 2, 0, in: calendar)
        let upper = try date(2026, 3, 9, 0, in: calendar)
        let range = try XCTUnwrap(ProgressAnalyticsRange.week.bounds(now: now, start: now, end: now, calendar: calendar))
        XCTAssertEqual(range.lowerBound, lower)
        XCTAssertEqual(range.upperBound, upper)
    }

    func testWeeklySummaryAveragesEntriesButCountsUniquelyLoggedDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let morning = try date(2026, 3, 8, 9, in: calendar)
        let evening = try date(2026, 3, 8, 17, in: calendar)
        let entries = [
            ProgressEntry(date: morning, weightKg: 70, bodyFatPercent: nil),
            ProgressEntry(date: evening, weightKg: 72, bodyFatPercent: nil),
            ProgressEntry(date: evening, weightKg: 0, bodyFatPercent: nil)
        ]
        let buckets = ProgressAnalytics.buckets(entries, grouping: .weekOfYear, calendar: calendar)
        XCTAssertEqual(buckets.count, 1)
        let bucket = try XCTUnwrap(buckets.first)
        XCTAssertEqual(bucket.average, 71, accuracy: 0.0001)
        XCTAssertEqual(bucket.entries, 2)
        XCTAssertEqual(bucket.activeDays, 1)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, in calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }
}
