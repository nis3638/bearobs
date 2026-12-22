import Foundation
import XCTest

#if SWIFT_PACKAGE
    @testable import BearObsDomain
#else
    @testable import BearObs
#endif

final class ReviewDrawingTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let vaultID = UUID(
        uuidString: "11111111-1111-1111-1111-111111111111"
    )!
    private let otherVaultID = UUID(
        uuidString: "22222222-2222-2222-2222-222222222222"
    )!

    // MARK: - ReviewRule

    func testDefaultRuleHasEightCardsAndIsSubmittable() {
        let rule = ReviewRule()

        XCTAssertEqual(rule.contentScope, .all)
        XCTAssertEqual(rule.timeScope, .all)
        XCTAssertEqual(rule.dailyCount, 8)
        XCTAssertTrue(rule.isSubmittable)
    }

    func testTagScopesWithBlankTagsAreNotSubmittable() {
        XCTAssertFalse(
            ReviewRule(contentScope: .includingTag("")).isSubmittable
        )
        XCTAssertFalse(
            ReviewRule(contentScope: .excludingTag("   ")).isSubmittable
        )
        XCTAssertTrue(
            ReviewRule(contentScope: .includingTag("project")).isSubmittable
        )
        XCTAssertTrue(
            ReviewRule(contentScope: .excludingTag("project")).isSubmittable
        )
    }

    func testRuleWithIllegalDailyCountIsNotSubmittable() {
        XCTAssertFalse(ReviewRule(dailyCount: 0).isSubmittable)
        XCTAssertFalse(ReviewRule(dailyCount: 6).isSubmittable)
        XCTAssertFalse(ReviewRule(dailyCount: 28).isSubmittable)
        XCTAssertTrue(ReviewRule(dailyCount: 24).isSubmittable)
    }

    func testRuleJSONRoundTrip() throws {
        let rules: [ReviewRule] = [
            ReviewRule(),
            ReviewRule(
                contentScope: .includingTag("project"),
                timeScope: .pastThreeMonths,
                dailyCount: 12
            ),
            ReviewRule(
                contentScope: .excludingTag("archive"),
                timeScope: .pastYear,
                dailyCount: 4
            ),
            ReviewRule(
                contentScope: .untagged,
                timeScope: .pastMonth,
                dailyCount: 24
            ),
        ]

        for rule in rules {
            let data = try JSONEncoder().encode(rule)
            let decoded = try JSONDecoder().decode(
                ReviewRule.self,
                from: data
            )
            XCTAssertEqual(decoded, rule)
        }
    }

    func testRuleDecodingRejectsIllegalDailyCount() throws {
        let json = """
            {
              "contentScope": { "kind": "all" },
              "timeScope": "all",
              "dailyCount": 6
            }
            """

        XCTAssertThrowsError(
            try JSONDecoder().decode(ReviewRule.self, from: Data(json.utf8))
        )
    }

    // MARK: - ReviewDay & ReviewBatch

    func testReviewDayUsesLocalCalendarComponents() {
        // 2026-11-01 23:30 UTC is already 2026-11-02 in UTC+8.
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let instant = Date(timeIntervalSince1970: 1_793_571_000)

        let day = ReviewDay(date: instant, calendar: localCalendar)

        XCTAssertEqual(day, ReviewDay(year: 2026, month: 11, day: 2))
    }

    func testBatchJSONRoundTrip() throws {
        let batch = ReviewBatch(
            vaultID: vaultID,
            day: ReviewDay(year: 2026, month: 11, day: 1),
            ruleSnapshot: ReviewRule(
                contentScope: .includingTag("project"),
                timeScope: .pastSixMonths,
                dailyCount: 8
            ),
            orderedPaths: [
                try VaultPath(decodedRelativePath: "a.md"),
                try VaultPath(decodedRelativePath: "b/c.md"),
            ]
        )

        let data = try JSONEncoder().encode(batch)
        let decoded = try JSONDecoder().decode(ReviewBatch.self, from: data)

        XCTAssertEqual(decoded, batch)
    }

    // MARK: - Time scope

    func testTimeScopeCutoffs() {
        let now = date(2026, 11, 1)

        XCTAssertNil(
            ReviewTimeScope.all.cutoff(from: now, calendar: calendar)
        )
        XCTAssertEqual(
            ReviewTimeScope.pastYear.cutoff(from: now, calendar: calendar),
            date(2025, 11, 1)
        )
        XCTAssertEqual(
            ReviewTimeScope.pastSixMonths.cutoff(
                from: now,
                calendar: calendar
            ),
            date(2026, 5, 1)
        )
        XCTAssertEqual(
            ReviewTimeScope.pastThreeMonths.cutoff(
                from: now,
                calendar: calendar
            ),
            date(2026, 8, 1)
        )
        XCTAssertEqual(
            ReviewTimeScope.pastMonth.cutoff(from: now, calendar: calendar),
            date(2026, 10, 1)
        )
    }

    func testPastMonthExcludesCandidatesBeforeCutoffAndKeepsBoundary() throws {
        let now = date(2026, 11, 1)
        let rule = ReviewRule(timeScope: .pastMonth, dailyCount: 8)
        let candidates = [
            candidate("old.md", modifiedAt: date(2026, 9, 30)),
            candidate("boundary.md", modifiedAt: date(2026, 10, 1)),
            candidate("recent.md", modifiedAt: date(2026, 10, 20)),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: now,
            calendar: calendar,
            seed: 42
        )

        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.contains(path("boundary.md")))
        XCTAssertTrue(result.contains(path("recent.md")))
        XCTAssertFalse(result.contains(path("old.md")))
    }

    // MARK: - Content scope

    func testIncludingTagRequiresExactNormalizedTagIdentity() throws {
        let rule = ReviewRule(
            contentScope: .includingTag("project"),
            dailyCount: 8
        )
        let candidates = [
            candidate("exact.md", normalizedTags: ["project"]),
            candidate("nested.md", normalizedTags: ["project/mobile"]),
            candidate("other.md", normalizedTags: ["journal"]),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 1
        )

        XCTAssertEqual(result, [path("exact.md")])
    }

    func testExcludingTagRemovesOnlyExactTagIdentity() {
        let rule = ReviewRule(
            contentScope: .excludingTag("project"),
            dailyCount: 8
        )
        let candidates = [
            candidate("exact.md", normalizedTags: ["project"]),
            candidate("nested.md", normalizedTags: ["project/mobile"]),
            candidate("other.md", normalizedTags: ["journal"]),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 1
        )

        XCTAssertEqual(Set(result), Set([path("nested.md"), path("other.md")]))
        XCTAssertFalse(result.contains(path("exact.md")))
    }

    func testUntaggedKeepsOnlyCandidatesWithoutTags() {
        let rule = ReviewRule(contentScope: .untagged, dailyCount: 8)
        let candidates = [
            candidate("plain.md", normalizedTags: []),
            candidate("tagged.md", normalizedTags: ["project"]),
            candidate("nested.md", normalizedTags: ["project/mobile"]),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 1
        )

        XCTAssertEqual(result, [path("plain.md")])
    }

    // MARK: - Filtering & count

    func testUnreadableCandidatesNeverEnterTheResult() {
        let rule = ReviewRule(dailyCount: 8)
        let candidates = [
            candidate("readable.md", isReadable: true),
            candidate("broken.md", isReadable: false),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 7
        )

        XCTAssertEqual(result, [path("readable.md")])
    }

    func testFewerCandidatesThanDailyCountReturnsAllFilteredCandidates() {
        let rule = ReviewRule(dailyCount: 8)
        let candidates = [
            candidate("a.md"),
            candidate("b.md"),
            candidate("c.md"),
            candidate("broken.md", isReadable: false),
        ]

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 3
        )

        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(Set(result), Set([path("a.md"), path("b.md"), path("c.md")]))
    }

    func testDrawReturnsAtMostDailyCountCandidates() {
        let rule = ReviewRule(dailyCount: 4)
        let candidates = (0..<10).map { candidate("note-\($0).md") }

        let result = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: 99
        )

        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(Set(result).count, 4)
    }

    func testMatchingCountReportsAllFilteredCandidatesBeyondDailyCount() {
        let rule = ReviewRule(dailyCount: 4)
        let candidates =
            (0..<10).map { candidate("note-\($0).md") }
            + [
                candidate("broken-1.md", isReadable: false),
                candidate("broken-2.md", isReadable: false),
            ]

        let total = ReviewDrawing.matchingCount(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar
        )

        XCTAssertEqual(total, 10)
    }

    // MARK: - Deterministic seed & shuffle

    func testSeedIsStableForSameVaultDayAndRule() {
        let day = ReviewDay(year: 2026, month: 11, day: 1)
        let rule = ReviewRule(
            contentScope: .includingTag("project"),
            timeScope: .pastThreeMonths,
            dailyCount: 8
        )

        let first = ReviewDrawing.seed(
            vaultID: vaultID,
            day: day,
            rule: rule
        )
        let second = ReviewDrawing.seed(
            vaultID: vaultID,
            day: day,
            rule: rule
        )

        XCTAssertEqual(first, second)
    }

    func testSeedChangesWithVaultDayOrRule() {
        let day = ReviewDay(year: 2026, month: 11, day: 1)
        let rule = ReviewRule(dailyCount: 8)
        let base = ReviewDrawing.seed(vaultID: vaultID, day: day, rule: rule)

        XCTAssertNotEqual(
            base,
            ReviewDrawing.seed(vaultID: otherVaultID, day: day, rule: rule)
        )
        XCTAssertNotEqual(
            base,
            ReviewDrawing.seed(
                vaultID: vaultID,
                day: ReviewDay(year: 2026, month: 11, day: 2),
                rule: rule
            )
        )
        XCTAssertNotEqual(
            base,
            ReviewDrawing.seed(
                vaultID: vaultID,
                day: day,
                rule: ReviewRule(dailyCount: 12)
            )
        )
        XCTAssertNotEqual(
            base,
            ReviewDrawing.seed(
                vaultID: vaultID,
                day: day,
                rule: ReviewRule(timeScope: .pastYear, dailyCount: 8)
            )
        )
    }

    func testSameInputsProduceIdenticalOrderedPaths() {
        let day = ReviewDay(year: 2026, month: 11, day: 1)
        let rule = ReviewRule(timeScope: .all, dailyCount: 4)
        let candidates = (0..<12).map {
            candidate("note-\($0).md", modifiedAt: date(2026, 10, 1 + $0))
        }
        let seed = ReviewDrawing.seed(
            vaultID: vaultID,
            day: day,
            rule: rule
        )

        let first = ReviewDrawing.draw(
            candidates: candidates,
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: seed
        )
        let second = ReviewDrawing.draw(
            candidates: candidates.reversed(),
            rule: rule,
            now: date(2026, 11, 1),
            calendar: calendar,
            seed: seed
        )

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 4)
    }

    // MARK: - Helpers

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day)
        )!
    }

    private func path(_ value: String) -> VaultPath {
        try! VaultPath(decodedRelativePath: value)
    }

    private func candidate(
        _ value: String,
        modifiedAt: Date? = nil,
        normalizedTags: Set<String> = [],
        isReadable: Bool = true
    ) -> ReviewCandidate {
        ReviewCandidate(
            path: path(value),
            modifiedAt: modifiedAt ?? date(2026, 10, 1),
            normalizedTags: normalizedTags,
            isReadable: isReadable
        )
    }
}
