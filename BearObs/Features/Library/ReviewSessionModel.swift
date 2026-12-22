import Foundation
import Observation

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsIndex
#endif

/// The mutually exclusive states the daily review screen renders.
public enum ReviewSessionState: Equatable, Sendable {
    case loading
    case needsRuleSetup
    case ready(
        rule: ReviewRule,
        cards: [Card],
        totalMatchingCandidates: Int,
        persistenceFailed: Bool
    )
    case failure
}

/// Fixed review-only copy shared by the model, the views and their tests.
public enum ReviewRulePresentation {
    public static func contentScopeLabel(_ scope: ReviewContentScope) -> String {
        switch scope {
        case .all:
            return "全部"
        case .includingTag(let tag):
            return "含 #\(tag)"
        case .excludingTag(let tag):
            return "排除 #\(tag)"
        case .untagged:
            return "无标签"
        }
    }

    public static func timeScopeLabel(_ scope: ReviewTimeScope) -> String {
        switch scope {
        case .all:
            return "全部时间"
        case .pastYear:
            return "一年内"
        case .pastSixMonths:
            return "半年内"
        case .pastThreeMonths:
            return "三个月内"
        case .pastMonth:
            return "一个月内"
        }
    }

    public static func summary(for rule: ReviewRule) -> String {
        [
            contentScopeLabel(rule.contentScope),
            timeScopeLabel(rule.timeScope),
            "每天 \(rule.dailyCount) 条",
        ].joined(separator: " · ")
    }
}

/// Closures that decouple the review state machine from the index and the
/// sandbox store. The production composition lives in `AppEnvironment`.
public struct ReviewDataSource: Sendable {
    private let loadRuleOperation: @Sendable () async throws -> ReviewRule?
    private let loadBatchOperation: @Sendable () async throws -> ReviewBatch?
    private let saveOperation: @Sendable (ReviewRule?, ReviewBatch?) async throws -> Void
    private let loadNotesOperation: @Sendable () async throws -> [IndexedNoteSummary]
    private let loadTagsOperation: @Sendable () async throws -> [VaultPath: [IndexedTagSummary]]

    public init(
        loadRule: @escaping @Sendable () async throws -> ReviewRule?,
        loadBatch: @escaping @Sendable () async throws -> ReviewBatch?,
        save: @escaping @Sendable (ReviewRule?, ReviewBatch?) async throws -> Void,
        loadNotes: @escaping @Sendable () async throws -> [IndexedNoteSummary],
        loadTags: @escaping @Sendable () async throws -> [VaultPath: [IndexedTagSummary]]
    ) {
        loadRuleOperation = loadRule
        loadBatchOperation = loadBatch
        saveOperation = save
        loadNotesOperation = loadNotes
        loadTagsOperation = loadTags
    }

    public func loadRule() async throws -> ReviewRule? {
        try await loadRuleOperation()
    }

    public func loadBatch() async throws -> ReviewBatch? {
        try await loadBatchOperation()
    }

    public func save(rule: ReviewRule?, batch: ReviewBatch?) async throws {
        try await saveOperation(rule, batch)
    }

    public func loadNotes() async throws -> [IndexedNoteSummary] {
        try await loadNotesOperation()
    }

    public func loadTags() async throws -> [VaultPath: [IndexedTagSummary]] {
        try await loadTagsOperation()
    }
}

/// The daily review session state machine (REQ-005 FR-002 / §9.4).
@MainActor
@Observable
public final class ReviewSessionModel {
    public private(set) var state: ReviewSessionState = .loading
    public private(set) var availableTags: [NoteTag] = []

    private let vaultID: UUID
    private let source: ReviewDataSource
    private var loadedDay: ReviewDay?

    public init(vaultID: UUID, source: ReviewDataSource) {
        self.vaultID = vaultID
        self.source = source
    }

    /// Opens today's review. A missing rule asks for setup without drawing; a
    /// matching batch is reused verbatim; anything else is redrawn and saved.
    /// Returning from the reader on the same local day keeps the in-memory
    /// state (including an unpersisted batch) without resetting to `.loading`.
    public func open(today: Date = Date(), calendar: Calendar = .current) async {
        let day = ReviewDay(date: today, calendar: calendar)
        if case .ready = state, loadedDay == day {
            return
        }
        state = .loading
        do {
            guard let rule = try await source.loadRule() else {
                await refreshAvailableTags()
                loadedDay = nil
                state = .needsRuleSetup
                return
            }
            let notes = try await source.loadNotes()
            let tagsByPath = try await source.loadTags()
            setAvailableTags(tagsByPath)
            if let batch = try await source.loadBatch(),
                batchMatches(batch, day: day, rule: rule)
            {
                let candidateList = makeCandidates(from: notes, tagsByPath: tagsByPath)
                let totalMatching = ReviewDrawing.matchingCount(
                    candidates: candidateList,
                    rule: rule,
                    now: today,
                    calendar: calendar
                )
                loadedDay = day
                state = .ready(
                    rule: rule,
                    cards: Card.cards(
                        for: batch.orderedPaths,
                        summariesByPath: summariesByPath(from: notes),
                        tagsByPath: tagsByPath
                    ),
                    totalMatchingCandidates: totalMatching,
                    persistenceFailed: false
                )
                return
            }
            await drawAndPublish(
                rule: rule,
                today: today,
                calendar: calendar,
                notes: notes,
                tagsByPath: tagsByPath
            )
        } catch {
            loadedDay = nil
            state = .failure
        }
    }

    /// Applies a validated rule immediately, replacing the current batch.
    /// A persistence failure still publishes the freshly drawn cards.
    public func applyRule(
        _ newRule: ReviewRule,
        today: Date = Date(),
        calendar: Calendar = .current
    ) async {
        guard newRule.isSubmittable else { return }
        state = .loading
        do {
            let notes = try await source.loadNotes()
            let tagsByPath = try await source.loadTags()
            setAvailableTags(tagsByPath)
            await drawAndPublish(
                rule: newRule,
                today: today,
                calendar: calendar,
                notes: notes,
                tagsByPath: tagsByPath
            )
        } catch {
            loadedDay = nil
            state = .failure
        }
    }

    private func drawAndPublish(
        rule: ReviewRule,
        today: Date,
        calendar: Calendar,
        notes: [IndexedNoteSummary],
        tagsByPath: [VaultPath: [IndexedTagSummary]]
    ) async {
        let day = ReviewDay(date: today, calendar: calendar)
        let seed = ReviewDrawing.seed(vaultID: vaultID, day: day, rule: rule)
        let candidateList = makeCandidates(from: notes, tagsByPath: tagsByPath)
        let totalMatching = ReviewDrawing.matchingCount(
            candidates: candidateList,
            rule: rule,
            now: today,
            calendar: calendar
        )
        let paths = ReviewDrawing.draw(
            candidates: candidateList,
            rule: rule,
            now: today,
            calendar: calendar,
            seed: seed
        )
        let batch = ReviewBatch(
            vaultID: vaultID,
            day: day,
            ruleSnapshot: rule,
            orderedPaths: paths
        )
        var persistenceFailed = false
        do {
            try await source.save(rule: rule, batch: batch)
        } catch {
            persistenceFailed = true
        }
        loadedDay = day
        state = .ready(
            rule: rule,
            cards: Card.cards(
                for: paths,
                summariesByPath: summariesByPath(from: notes),
                tagsByPath: tagsByPath
            ),
            totalMatchingCandidates: totalMatching,
            persistenceFailed: persistenceFailed
        )
    }

    private func makeCandidates(
        from notes: [IndexedNoteSummary],
        tagsByPath: [VaultPath: [IndexedTagSummary]]
    ) -> [ReviewCandidate] {
        notes.map { note in
            ReviewCandidate(
                path: note.path,
                modifiedAt: note.modifiedAt,
                normalizedTags: Set(
                    (tagsByPath[note.path] ?? []).map(\.normalizedName)
                ),
                isReadable: note.parseStatus != .failed
            )
        }
    }

    private func batchMatches(
        _ batch: ReviewBatch,
        day: ReviewDay,
        rule: ReviewRule
    ) -> Bool {
        batch.vaultID == vaultID
            && batch.day == day
            && batch.ruleSnapshot == rule
    }

    private func summariesByPath(
        from notes: [IndexedNoteSummary]
    ) -> [VaultPath: IndexedNoteSummary] {
        Dictionary(uniqueKeysWithValues: notes.map { ($0.path, $0) })
    }

    private func refreshAvailableTags() async {
        guard let tagsByPath = try? await source.loadTags() else {
            availableTags = []
            return
        }
        setAvailableTags(tagsByPath)
    }

    private func setAvailableTags(
        _ tagsByPath: [VaultPath: [IndexedTagSummary]]
    ) {
        var tagsByName: [String: NoteTag] = [:]
        for tag in tagsByPath.values.flatMap({ $0 }) {
            tagsByName[tag.normalizedName] = NoteTag(summary: tag)
        }
        availableTags = tagsByName.values.sorted {
            if $0.displayName == $1.displayName {
                return $0.normalizedName < $1.normalizedName
            }
            return $0.displayName < $1.displayName
        }
    }
}
