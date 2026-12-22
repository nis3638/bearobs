import Foundation
import Observation

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsIndex
#endif

/// Every fixed string the compact card feed and daily review UI renders.
public enum CardReviewCopy {
    public static let unreadableNoteExcerpt = "这条笔记暂时无法读取"
    public static let emptyCandidates = "没有符合规则的笔记"
    public static let confirmRedraw = "按新规则重新抽取今日回顾？"
    public static let persistenceFailedNotice = "本次回顾未能保存"

    public static func insufficientCandidates(_ count: Int) -> String {
        "符合规则的只有 \(count) 条"
    }
}

/// The lightweight label identity a card displays.
public struct NoteTag: Equatable, Identifiable, Sendable {
    public var id: String { normalizedName }

    public let normalizedName: String
    public let displayName: String

    public init(normalizedName: String, displayName: String) {
        self.normalizedName = normalizedName
        self.displayName = displayName
    }

    public init(summary: IndexedTagSummary) {
        self.init(
            normalizedName: summary.normalizedName,
            displayName: summary.displayName
        )
    }
}

/// A single note rendered as a card. Cards are projections and are never persisted.
public struct Card: Equatable, Identifiable, Sendable {
    public static let excerptCharacterLimit = 140
    public static let visibleTagLimit = 3

    public var id: VaultPath { path }

    public let path: VaultPath
    public let title: String
    public let excerpt: String
    public let visibleTags: [NoteTag]
    public let extraTagCount: Int
    public let allNormalizedTags: Set<String>
    public let modifiedAt: Date
    public let isReadable: Bool

    /// Formatted badge labels for read-only card display (up to 3 `#tag` badges plus `+N`).
    public var displayTagBadges: [String] {
        visibleTags.map { "#\($0.displayName)" }
            + (extraTagCount > 0 ? ["+\(extraTagCount)"] : [])
    }

    public init(
        path: VaultPath,
        title: String,
        excerpt: String,
        visibleTags: [NoteTag],
        extraTagCount: Int,
        allNormalizedTags: Set<String>,
        modifiedAt: Date,
        isReadable: Bool
    ) {
        self.path = path
        self.title = title
        self.excerpt = excerpt
        self.visibleTags = visibleTags
        self.extraTagCount = extraTagCount
        self.allNormalizedTags = allNormalizedTags
        self.modifiedAt = modifiedAt
        self.isReadable = isReadable
    }

    public static func project(
        summary: IndexedNoteSummary,
        tags: [IndexedTagSummary]
    ) -> Card {
        project(
            path: summary.path,
            title: summary.title,
            preview: summary.preview,
            modifiedAt: summary.modifiedAt,
            parseStatus: summary.parseStatus,
            tags: tags
        )
    }

    public static func project(hit: IndexSearchHit, tags: [IndexedTagSummary]) -> Card {
        project(
            path: hit.path,
            title: hit.title,
            preview: hit.preview,
            modifiedAt: hit.modifiedAt,
            parseStatus: hit.parseStatus,
            tags: tags
        )
    }

    public static func project(
        path: VaultPath,
        title: String,
        preview: String,
        modifiedAt: Date,
        parseStatus: IndexedNoteParseStatus,
        tags: [IndexedTagSummary]
    ) -> Card {
        let isReadable = parseStatus != .failed
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return Card(
            path: path,
            title: trimmedTitle.isEmpty ? path.fileNameWithoutExtension : title,
            excerpt: isReadable
                ? truncatedExcerpt(preview)
                : CardReviewCopy.unreadableNoteExcerpt,
            visibleTags: tags.prefix(visibleTagLimit).map(NoteTag.init(summary:)),
            extraTagCount: max(0, tags.count - visibleTagLimit),
            allNormalizedTags: Set(tags.map(\.normalizedName)),
            modifiedAt: modifiedAt,
            isReadable: isReadable
        )
    }

    /// Projects notes in their existing order, so `libraryNotes()` keeps its
    /// modification-time order and search hits keep their `bm25` order.
    public static func cards(
        from notes: [IndexedNoteSummary],
        tagsByPath: [VaultPath: [IndexedTagSummary]]
    ) -> [Card] {
        notes.map { project(summary: $0, tags: tagsByPath[$0.path] ?? []) }
    }

    public static func cards(
        for paths: [VaultPath],
        summariesByPath: [VaultPath: IndexedNoteSummary],
        tagsByPath: [VaultPath: [IndexedTagSummary]]
    ) -> [Card] {
        paths.compactMap { path in
            guard let summary = summariesByPath[path] else { return nil }
            return project(summary: summary, tags: tagsByPath[path] ?? [])
        }
    }

    public static func filtered(
        _ cards: [Card],
        byNormalizedTag tag: String
    ) -> [Card] {
        cards.filter { $0.allNormalizedTags.contains(tag) }
    }

    public static func truncatedExcerpt(
        _ preview: String,
        limit: Int = excerptCharacterLimit
    ) -> String {
        guard preview.count > limit else { return preview }
        return String(preview.prefix(limit)) + "…"
    }
}

public enum CardFeedViewState: Equatable, Sendable {
    case loading
    case indexing([Card])
    case content([Card])
    case empty
    case failure(LibraryFailure, visibleCards: [Card])

    public var visibleCards: [Card] {
        switch self {
        case .indexing(let cards), .content(let cards), .failure(_, let cards):
            cards
        case .loading, .empty:
            []
        }
    }
}

public struct CardFeedDataSource: Sendable {
    private let loadNotesOperation: @Sendable () async throws -> [IndexedNoteSummary]
    private let loadTagsOperation: @Sendable () async throws -> [VaultPath: [IndexedTagSummary]]
    private let searchOperation: @Sendable (String) async throws -> [IndexSearchHit]
    private let refreshOperation: @Sendable () async throws -> Void
    private let requiresInitialIndexOperation: @Sendable () async -> Bool
    private let availabilityOperation: @Sendable () async throws -> IndexAvailabilityState

    public init(
        loadNotes: @escaping @Sendable () async throws -> [IndexedNoteSummary],
        loadTags: @escaping @Sendable () async throws -> [VaultPath: [IndexedTagSummary]] = {
            [VaultPath: [IndexedTagSummary]]()
        },
        search: @escaping @Sendable (String) async throws -> [IndexSearchHit] = { _ in
            []
        },
        refresh: @escaping @Sendable () async throws -> Void = {},
        requiresInitialIndex: @escaping @Sendable () async -> Bool = { false },
        availability: @escaping @Sendable () async throws -> IndexAvailabilityState = {
            IndexAvailabilityState(unavailableCount: 0, staleNotePaths: [])
        }
    ) {
        loadNotesOperation = loadNotes
        loadTagsOperation = loadTags
        searchOperation = search
        refreshOperation = refresh
        requiresInitialIndexOperation = requiresInitialIndex
        availabilityOperation = availability
    }

    public func loadNotes() async throws -> [IndexedNoteSummary] {
        try await loadNotesOperation()
    }

    public func loadTags() async throws -> [VaultPath: [IndexedTagSummary]] {
        try await loadTagsOperation()
    }

    public func search(_ query: String) async throws -> [IndexSearchHit] {
        try await searchOperation(query)
    }

    public func refresh() async throws {
        try await refreshOperation()
    }

    public func requiresInitialIndex() async -> Bool {
        await requiresInitialIndexOperation()
    }

    public func availability() async throws -> IndexAvailabilityState {
        try await availabilityOperation()
    }

    public static let empty = CardFeedDataSource(loadNotes: { [] })
}

@MainActor
@Observable
public final class CardFeedFeatureModel {
    public private(set) var state: CardFeedViewState = .loading
    public private(set) var availability = IndexAvailabilityState(
        unavailableCount: 0,
        staleNotePaths: []
    )
    public private(set) var query = ""
    public private(set) var activeNormalizedTag: String?

    private let source: CardFeedDataSource
    private var operationID = UUID()
    private var tagsByPath: [VaultPath: [IndexedTagSummary]] = [:]
    private var hasLoadedTags = false
    private var timeOrderedCards: [Card] = []
    private var resultCards: [Card] = []

    public init(source: CardFeedDataSource) {
        self.source = source
    }

    public func load() async {
        let operationID = beginOperation()
        let previous = state
        let requiresInitialIndex = await source.requiresInitialIndex()
        guard self.operationID == operationID else { return }
        if previous.visibleCards.isEmpty {
            state = requiresInitialIndex ? .indexing([]) : .loading
        }
        do {
            let notes = try await source.loadNotes()
            let tags = try await source.loadTags()
            guard self.operationID == operationID else { return }
            tagsByPath = tags
            hasLoadedTags = true
            timeOrderedCards = Card.cards(from: notes, tagsByPath: tags)
            resultCards = timeOrderedCards
            query = ""
            publish(resultCards)
            await updateAvailability(for: operationID)
        } catch is CancellationError {
            guard self.operationID == operationID else { return }
            state = previous
        } catch {
            guard self.operationID == operationID else { return }
            state = .failure(.loadFailed, visibleCards: previous.visibleCards)
        }
    }

    public func refresh() async {
        let operationID = beginOperation()
        let visibleCards = state.visibleCards
        state = .indexing(visibleCards)
        do {
            try await source.refresh()
            let notes = try await source.loadNotes()
            let tags = try await source.loadTags()
            guard self.operationID == operationID else { return }
            tagsByPath = tags
            hasLoadedTags = true
            timeOrderedCards = Card.cards(from: notes, tagsByPath: tags)
            if query.isEmpty {
                resultCards = timeOrderedCards
            } else {
                let hits = try await source.search(query)
                guard self.operationID == operationID else { return }
                resultCards = hits.map {
                    Card.project(hit: $0, tags: tags[$0.path] ?? [])
                }
            }
            publish(resultCards)
            await updateAvailability(for: operationID)
        } catch is CancellationError {
            guard self.operationID == operationID else { return }
            state = Self.loadedState(visibleCards)
        } catch {
            guard self.operationID == operationID else { return }
            state = .failure(.refreshFailed, visibleCards: visibleCards)
        }
    }

    public func search(_ rawQuery: String) async {
        let trimmedQuery = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let operationID = beginOperation(query: trimmedQuery)
        let previous = state
        if previous.visibleCards.isEmpty {
            state = .loading
        }
        do {
            if trimmedQuery.isEmpty {
                try await ensureTimeOrderedCards(for: operationID)
                resultCards = timeOrderedCards
            } else {
                try await ensureTags(for: operationID)
                let hits = try await source.search(trimmedQuery)
                guard self.operationID == operationID else { return }
                resultCards = hits.map {
                    Card.project(hit: $0, tags: tagsByPath[$0.path] ?? [])
                }
            }
            guard self.operationID == operationID else { return }
            publish(resultCards)
        } catch is CancellationError {
            guard self.operationID == operationID else { return }
            state = previous
        } catch {
            guard self.operationID == operationID else { return }
            state = .failure(.loadFailed, visibleCards: previous.visibleCards)
        }
    }

    public func filter(byNormalizedTag tag: String) {
        activeNormalizedTag = tag
        publish(resultCards)
    }

    public func clearTagFilter() {
        activeNormalizedTag = nil
        publish(resultCards)
    }

    private func ensureTimeOrderedCards(for operationID: UUID) async throws {
        guard timeOrderedCards.isEmpty else { return }
        let notes = try await source.loadNotes()
        let tags = try await ensureTags(for: operationID)
        guard self.operationID == operationID else { return }
        tagsByPath = tags
        hasLoadedTags = true
        timeOrderedCards = Card.cards(from: notes, tagsByPath: tags)
    }

    @discardableResult
    private func ensureTags(for operationID: UUID) async throws
        -> [VaultPath: [IndexedTagSummary]]
    {
        guard !hasLoadedTags else { return tagsByPath }
        let tags = try await source.loadTags()
        guard self.operationID == operationID else { return [:] }
        tagsByPath = tags
        hasLoadedTags = true
        return tags
    }

    private func beginOperation(query: String? = nil) -> UUID {
        let operationID = UUID()
        self.operationID = operationID
        if let query {
            self.query = query
        }
        return operationID
    }

    private func publish(_ cards: [Card]) {
        let visibleCards =
            activeNormalizedTag.map {
                Card.filtered(cards, byNormalizedTag: $0)
            } ?? cards
        state = Self.loadedState(visibleCards)
    }

    private func updateAvailability(for operationID: UUID) async {
        do {
            let availability = try await source.availability()
            guard self.operationID == operationID else { return }
            self.availability = availability
        } catch {
            // Availability is advisory metadata. A damaged diagnostic row must
            // never hide cards that were read successfully.
        }
    }

    private static func loadedState(_ cards: [Card]) -> CardFeedViewState {
        cards.isEmpty ? .empty : .content(cards)
    }
}
