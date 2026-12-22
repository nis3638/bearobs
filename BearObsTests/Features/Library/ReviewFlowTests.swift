import Foundation
import XCTest

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsIndex
    @testable import BearObsLibrary
#else
    @testable import BearObs
#endif

@MainActor
final class ReviewFlowTests: XCTestCase {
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

    func testInitialStateIsLoadingWithNoAvailableTags() {
        let model = makeModel(probe: ReviewSourceProbe())

        XCTAssertEqual(model.state, .loading)
        XCTAssertEqual(model.availableTags, [])
    }

    // MARK: - Rule setup

    func testOpenWithoutRuleRequestsSetupAndDoesNotReadNotesOrDraw() async throws {
        let probe = ReviewSourceProbe(
            tags: try tagsByPath([
                "Notes/Alpha.md": [tag("zeta"), tag("alpha")],
                "Notes/Beta.md": [tag("alpha")],
            ])
        )
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .needsRuleSetup)
        let notesReadCount = await probe.notesReadCount
        let saveCount = await probe.saveCount
        XCTAssertEqual(notesReadCount, 0)
        XCTAssertEqual(saveCount, 0)
        XCTAssertEqual(
            model.availableTags.map(\.normalizedName),
            ["alpha", "zeta"]
        )
    }

    func testOpenWithoutRuleStillRequestsSetupWhenTagLoadingFails() async {
        let probe = ReviewSourceProbe()
        await probe.setTagError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .needsRuleSetup)
        XCTAssertEqual(model.availableTags, [])
    }

    // MARK: - First run and daily stability

    func testFirstRuleDrawsReadableCardsAndPersistsTheBatch() async throws {
        let probe = try makePopulatedProbe()
        let model = makeModel(probe: probe)
        let rule = ReviewRule(dailyCount: 8)

        await model.applyRule(
            rule,
            today: day(2026, 11, 1),
            calendar: calendar
        )

        guard
            case .ready(
                let appliedRule,
                let cards,
                let total,
                let persistenceFailed
            ) = model.state
        else {
            return XCTFail("Expected a ready review, got \(model.state)")
        }
        XCTAssertEqual(appliedRule, rule)
        XCTAssertFalse(persistenceFailed)
        XCTAssertEqual(total, 3)
        XCTAssertEqual(Set(cards.map(\.path)), Set(try readablePaths()))
        XCTAssertEqual(cards.count, 3)
        XCTAssertFalse(
            cards.contains { $0.path == (try? path("Notes/Broken.md")) }
        )
        let saveCount = await probe.saveCount
        let savedRule = await probe.savedRule
        let savedBatch = await probe.savedBatch
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(savedRule, rule)
        XCTAssertEqual(savedBatch?.vaultID, vaultID)
        XCTAssertEqual(savedBatch?.day, ReviewDay(year: 2026, month: 11, day: 1))
        XCTAssertEqual(Set(savedBatch?.orderedPaths ?? []), Set(cards.map(\.path)))
        XCTAssertEqual(
            CardReviewCopy.insufficientCandidates(total),
            "符合规则的只有 3 条"
        )
    }

    func testSecondOpenOnTheSameDayAcrossRelaunchReusesTheStoredOrderWithoutRedrawing()
        async
        throws
    {
        let probe = try makePopulatedProbe()
        let firstSession = makeModel(probe: probe)
        await firstSession.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )
        let firstOrder = readyCards(from: firstSession).map(\.path)

        let relaunchedSession = makeModel(probe: probe)
        await relaunchedSession.open(today: day(2026, 11, 1), calendar: calendar)

        let saveCount = await probe.saveCount
        let notesReadCount = await probe.notesReadCount
        XCTAssertEqual(readyCards(from: relaunchedSession).map(\.path), firstOrder)
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(notesReadCount, 2)
    }

    func testSameSessionReopenOnTheSameDayPreservesUnpersistedBatchWithoutReloading()
        async
        throws
    {
        let probe = try makePopulatedProbe()
        await probe.setSaveError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )
        let drawnState = model.state
        let initialReads = await probe.notesReadCount

        // Navigating back from ReaderView or switching tabs re-triggers `open`.
        await model.open(today: day(2026, 11, 1), calendar: calendar)

        let afterReads = await probe.notesReadCount
        XCTAssertEqual(model.state, drawnState)
        XCTAssertEqual(afterReads, initialReads)
        guard case .ready(_, let cards, _, let persistenceFailed) = model.state else {
            return XCTFail("Expected unpersisted batch to stay visible, got \(model.state)")
        }
        XCTAssertEqual(cards.count, 3)
        XCTAssertTrue(persistenceFailed)
    }

    func testReadyStateReportsTotalMatchingCandidatesBeyondDailyCountAndSurvivingUpdates()
        async
        throws
    {
        let initialNotes =
            try (1...6).map { index in
                try note("Notes/N\(index).md", modifiedAt: day(2026, 11, 1))
            } + [
                try note("Notes/Broken.md", modifiedAt: day(2026, 11, 1), status: .failed)
            ]
        let probe = ReviewSourceProbe(notes: initialNotes)
        let firstSession = makeModel(probe: probe)

        await firstSession.applyRule(
            ReviewRule(dailyCount: 4),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        guard case .ready(_, let drawnCards, let drawnTotal, _) = firstSession.state else {
            return XCTFail("Expected ready state, got \(firstSession.state)")
        }
        XCTAssertEqual(drawnCards.count, 4)
        XCTAssertEqual(drawnTotal, 6)

        let relaunchedSession = makeModel(probe: probe)
        await relaunchedSession.open(today: day(2026, 11, 1), calendar: calendar)
        guard case .ready(_, let reusedCards, let reusedTotal, _) = relaunchedSession.state else {
            return XCTFail("Expected ready state, got \(relaunchedSession.state)")
        }
        XCTAssertEqual(reusedCards.count, 4)
        XCTAssertEqual(reusedTotal, 6)

        // When external sync removes notes so fewer than dailyCount remain,
        // a reused batch reflects the surviving matching candidate count.
        let surviving = Array(reusedCards.prefix(2)).map(\.path)
        await probe.setNotes(
            initialNotes.filter { surviving.contains($0.path) }
        )
        let postSyncSession = makeModel(probe: probe)
        await postSyncSession.open(today: day(2026, 11, 1), calendar: calendar)
        guard case .ready(_, let postSyncCards, let postSyncTotal, _) = postSyncSession.state else {
            return XCTFail("Expected ready state, got \(postSyncSession.state)")
        }
        XCTAssertEqual(postSyncCards.count, 2)
        XCTAssertEqual(postSyncTotal, 2)
    }

    func testOpenOnTheNextDayRedrawsAndPersistsTheNewDay() async throws {
        let probe = try makePopulatedProbe()
        let model = makeModel(probe: probe)
        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        await model.open(today: day(2026, 11, 2), calendar: calendar)

        let saveCount = await probe.saveCount
        let savedDay = await probe.savedBatch?.day
        XCTAssertEqual(saveCount, 2)
        XCTAssertEqual(
            savedDay,
            ReviewDay(year: 2026, month: 11, day: 2)
        )
        XCTAssertFalse(readyCards(from: model).isEmpty)
    }

    func testOpenIgnoresABatchPersistedForAnotherVault() async throws {
        let probe = try makePopulatedProbe()
        let rule = ReviewRule(dailyCount: 8)
        await probe.preset(rule: rule, batch: try batch(rule: rule, vaultID: otherVaultID))
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        let saveCount = await probe.saveCount
        let savedVaultID = await probe.savedBatch?.vaultID
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(savedVaultID, vaultID)
    }

    func testOpenIgnoresABatchWhoseRuleSnapshotNoLongerMatches() async throws {
        let probe = try makePopulatedProbe()
        let rule = ReviewRule(dailyCount: 8)
        await probe.preset(
            rule: rule,
            batch: try batch(
                rule: ReviewRule(dailyCount: 4),
                vaultID: vaultID
            )
        )
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        let saveCount = await probe.saveCount
        let savedRuleSnapshot = await probe.savedBatch?.ruleSnapshot
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(savedRuleSnapshot, rule)
    }

    // MARK: - Persistence failure

    func testPersistenceFailureLeavesTheDrawnCardsVisible() async throws {
        let probe = try makePopulatedProbe()
        await probe.preset(rule: ReviewRule(dailyCount: 8), batch: nil)
        await probe.setSaveError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        guard
            case .ready(_, let cards, let total, let persistenceFailed) =
                model.state
        else {
            return XCTFail("Expected a ready review, got \(model.state)")
        }
        XCTAssertEqual(cards.count, 3)
        XCTAssertEqual(total, 3)
        XCTAssertTrue(persistenceFailed)
    }

    func testApplyRulePersistenceFailureStillShowsTheRedrawnCards() async throws {
        let probe = try makePopulatedProbe()
        await probe.setSaveError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        guard
            case .ready(_, let cards, _, let persistenceFailed) = model.state
        else {
            return XCTFail("Expected a ready review, got \(model.state)")
        }
        XCTAssertEqual(cards.count, 3)
        XCTAssertTrue(persistenceFailed)
    }

    // MARK: - Boundaries

    func testInsufficientCandidatesAreAllShown() async throws {
        let probe = ReviewSourceProbe(
            notes: try [
                note("Notes/One.md", modifiedAt: day(2026, 11, 1)),
                note("Notes/Two.md", modifiedAt: day(2026, 11, 1)),
            ]
        )
        let model = makeModel(probe: probe)

        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        XCTAssertEqual(readyCards(from: model).count, 2)
        guard case .ready(_, _, let total, _) = model.state else {
            return XCTFail("Expected a ready review, got \(model.state)")
        }
        XCTAssertEqual(total, 2)
        XCTAssertEqual(
            CardReviewCopy.insufficientCandidates(total),
            "符合规则的只有 2 条"
        )
    }

    func testNoMatchingCandidatesProducesAnEmptyReadyState() async throws {
        let probe = ReviewSourceProbe(
            notes: try [
                note(
                    "Notes/Broken.md",
                    modifiedAt: day(2026, 11, 1),
                    status: .failed
                )
            ]
        )
        let model = makeModel(probe: probe)

        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        guard
            case .ready(_, let cards, let total, let persistenceFailed) =
                model.state
        else {
            return XCTFail("Expected a ready review, got \(model.state)")
        }
        let savedPaths = await probe.savedBatch?.orderedPaths
        XCTAssertTrue(cards.isEmpty)
        XCTAssertEqual(total, 0)
        XCTAssertFalse(persistenceFailed)
        XCTAssertEqual(savedPaths, [])
    }

    func testInvalidRuleIsIgnoredWithoutChangingStateOrPersisting() async throws {
        let probe = try makePopulatedProbe()
        let model = makeModel(probe: probe)
        await model.applyRule(
            ReviewRule(dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )
        let previousState = model.state

        await model.applyRule(
            ReviewRule(contentScope: .includingTag("   "), dailyCount: 8),
            today: day(2026, 11, 1),
            calendar: calendar
        )

        let saveCount = await probe.saveCount
        XCTAssertEqual(model.state, previousState)
        XCTAssertEqual(saveCount, 1)
    }

    // MARK: - Failure mapping

    func testRuleLoadFailurePublishesTheFixedFailureState() async {
        let probe = ReviewSourceProbe()
        await probe.setRuleError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .failure)
    }

    func testBatchLoadFailurePublishesTheFixedFailureState() async throws {
        let probe = try makePopulatedProbe()
        await probe.preset(rule: ReviewRule(dailyCount: 8), batch: nil)
        await probe.setBatchError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .failure)
    }

    func testNotesLoadFailurePublishesTheFixedFailureState() async throws {
        let probe = try makePopulatedProbe()
        await probe.preset(rule: ReviewRule(dailyCount: 8), batch: nil)
        await probe.setNotesError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .failure)
    }

    func testTagsLoadFailurePublishesTheFixedFailureState() async throws {
        let probe = try makePopulatedProbe()
        await probe.preset(rule: ReviewRule(dailyCount: 8), batch: nil)
        await probe.setTagError(ProbeFailure.unavailable)
        let model = makeModel(probe: probe)

        await model.open(today: day(2026, 11, 1), calendar: calendar)

        XCTAssertEqual(model.state, .failure)
    }

    // MARK: - Presentation copy

    func testRulePresentationLabelsCoverEveryScope() {
        XCTAssertEqual(
            ReviewRulePresentation.contentScopeLabel(.all),
            "全部"
        )
        XCTAssertEqual(
            ReviewRulePresentation.contentScopeLabel(.includingTag("project")),
            "含 #project"
        )
        XCTAssertEqual(
            ReviewRulePresentation.contentScopeLabel(.excludingTag("archive")),
            "排除 #archive"
        )
        XCTAssertEqual(
            ReviewRulePresentation.contentScopeLabel(.untagged),
            "无标签"
        )

        XCTAssertEqual(ReviewRulePresentation.timeScopeLabel(.all), "全部时间")
        XCTAssertEqual(ReviewRulePresentation.timeScopeLabel(.pastYear), "一年内")
        XCTAssertEqual(
            ReviewRulePresentation.timeScopeLabel(.pastSixMonths),
            "半年内"
        )
        XCTAssertEqual(
            ReviewRulePresentation.timeScopeLabel(.pastThreeMonths),
            "三个月内"
        )
        XCTAssertEqual(
            ReviewRulePresentation.timeScopeLabel(.pastMonth),
            "一个月内"
        )
        XCTAssertEqual(
            ReviewRulePresentation.summary(for: ReviewRule(dailyCount: 8)),
            "全部 · 全部时间 · 每天 8 条"
        )
    }

    // MARK: - Helpers

    private func makeModel(probe: ReviewSourceProbe) -> ReviewSessionModel {
        ReviewSessionModel(
            vaultID: vaultID,
            source: ReviewDataSource(
                loadRule: { try await probe.fetchRule() },
                loadBatch: { try await probe.fetchBatch() },
                save: { rule, batch in try await probe.save(rule: rule, batch: batch) },
                loadNotes: { try await probe.fetchNotes() },
                loadTags: { try await probe.fetchTags() }
            )
        )
    }

    private func makePopulatedProbe() throws -> ReviewSourceProbe {
        ReviewSourceProbe(
            notes: try [
                note(
                    "Notes/Alpha.md",
                    modifiedAt: day(2026, 11, 1)
                ),
                note(
                    "Notes/Beta.md",
                    modifiedAt: day(2026, 11, 1)
                ),
                note("Notes/Gamma.md", modifiedAt: day(2026, 10, 1)),
                note(
                    "Notes/Broken.md",
                    modifiedAt: day(2026, 11, 1),
                    status: .failed
                ),
            ],
            tags: try tagsByPath([
                "Notes/Alpha.md": [tag("review")],
                "Notes/Beta.md": [tag("review/mobile")],
            ])
        )
    }

    private func readablePaths() throws -> [VaultPath] {
        try [
            path("Notes/Alpha.md"),
            path("Notes/Beta.md"),
            path("Notes/Gamma.md"),
        ]
    }

    private func readyCards(from model: ReviewSessionModel) -> [Card] {
        guard case .ready(_, let cards, _, _) = model.state else {
            return []
        }
        return cards
    }

    private func batch(rule: ReviewRule, vaultID: UUID) throws -> ReviewBatch {
        ReviewBatch(
            vaultID: vaultID,
            day: ReviewDay(date: day(2026, 11, 1), calendar: calendar),
            ruleSnapshot: rule,
            orderedPaths: [try path("Notes/Alpha.md")]
        )
    }

    private func note(
        _ rawPath: String,
        modifiedAt: Date,
        status: IndexedNoteParseStatus = .complete
    ) throws -> IndexedNoteSummary {
        IndexedNoteSummary(
            path: try path(rawPath),
            title: rawPath,
            preview: "preview",
            modifiedAt: modifiedAt,
            parseStatus: status
        )
    }

    private func tagsByPath(
        _ entries: [String: [IndexedTagSummary]]
    ) throws -> [VaultPath: [IndexedTagSummary]] {
        Dictionary(
            uniqueKeysWithValues: try entries.map { rawPath, tags in
                (try path(rawPath), tags)
            }
        )
    }

    private func tag(_ normalizedName: String) -> IndexedTagSummary {
        IndexedTagSummary(
            normalizedName: normalizedName,
            displayName: normalizedName,
            noteCount: 1
        )
    }

    private func path(_ value: String) throws -> VaultPath {
        try VaultPath(decodedRelativePath: value)
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: 12)
        )!
    }
}

// MARK: - Test doubles

private enum ProbeFailure: Error, Sendable {
    case unavailable
}

private actor ReviewSourceProbe {
    private var rule: ReviewRule?
    private var batch: ReviewBatch?
    private var notes: [IndexedNoteSummary]
    private var tags: [VaultPath: [IndexedTagSummary]]

    private var ruleError: (any Error)?
    private var batchError: (any Error)?
    private var notesError: (any Error)?
    private var tagsError: (any Error)?
    private var saveError: (any Error)?

    private(set) var notesReadCount = 0
    private(set) var saveCount = 0
    private(set) var savedRule: ReviewRule?
    private(set) var savedBatch: ReviewBatch?

    init(
        notes: [IndexedNoteSummary] = [],
        tags: [VaultPath: [IndexedTagSummary]] = [:]
    ) {
        self.notes = notes
        self.tags = tags
    }

    func preset(rule: ReviewRule?, batch: ReviewBatch?) {
        self.rule = rule
        self.batch = batch
    }

    func setRuleError(_ error: any Error) {
        ruleError = error
    }

    func setBatchError(_ error: any Error) {
        batchError = error
    }

    func setNotesError(_ error: any Error) {
        notesError = error
    }

    func setTagError(_ error: any Error) {
        tagsError = error
    }

    func setSaveError(_ error: any Error) {
        saveError = error
    }

    func setNotes(_ notes: [IndexedNoteSummary]) {
        self.notes = notes
    }

    func fetchRule() throws -> ReviewRule? {
        if let ruleError { throw ruleError }
        return rule
    }

    func fetchBatch() throws -> ReviewBatch? {
        if let batchError { throw batchError }
        return batch
    }

    func fetchNotes() throws -> [IndexedNoteSummary] {
        notesReadCount += 1
        if let notesError { throw notesError }
        return notes
    }

    func fetchTags() throws -> [VaultPath: [IndexedTagSummary]] {
        if let tagsError { throw tagsError }
        return tags
    }

    func save(rule: ReviewRule?, batch: ReviewBatch?) throws {
        if let saveError { throw saveError }
        saveCount += 1
        self.rule = rule
        self.batch = batch
        savedRule = rule
        savedBatch = batch
    }
}
