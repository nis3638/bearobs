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
final class CardFeedModelTests: XCTestCase {
    func testEmptyTitleFallsBackToFileNameWithoutMarkdownExtension() throws {
        let path = try makePath("Folder/Untitled Note.md")
        let card = Card.project(
            summary: try makeSummary(path: path, title: "   "),
            tags: []
        )

        XCTAssertEqual(card.title, "Untitled Note")
        XCTAssertEqual(card.id, path)
    }

    func testExcerptKeepsExactly140CharactersWithoutEllipsis() throws {
        let preview = String(repeating: "a", count: 140)

        let card = Card.project(
            summary: try makeSummary(preview: preview),
            tags: []
        )

        XCTAssertEqual(card.excerpt, preview)
        XCTAssertEqual(card.excerpt.count, 140)
        XCTAssertFalse(card.excerpt.hasSuffix("…"))
    }

    func testExcerptTruncates141CharactersTo140PlusEllipsis() throws {
        let preview = String(repeating: "a", count: 141)

        let card = Card.project(
            summary: try makeSummary(preview: preview),
            tags: []
        )

        XCTAssertEqual(card.excerpt, String(repeating: "a", count: 140) + "…")
        XCTAssertEqual(card.excerpt.count, 141)
    }

    func testExcerptPreservesMultiScalarGraphemeClustersAtTheBoundary() throws {
        let family = "👨‍👩‍👧‍👦"
        let preview = String(repeating: "a", count: 139) + family + "b"
        XCTAssertEqual(preview.count, 141)

        let card = Card.project(
            summary: try makeSummary(preview: preview),
            tags: []
        )

        XCTAssertEqual(card.excerpt, String(repeating: "a", count: 139) + family + "…")
        XCTAssertEqual(card.excerpt.count, 141)
        XCTAssertFalse(card.excerpt.contains("\u{FFFD}"))
    }

    func testExcerptTreatsCombiningSequencesAsSingleCharacters() throws {
        let combined = "e\u{301}"
        let preview = String(repeating: combined, count: 141)
        XCTAssertEqual(preview.count, 141)

        let card = Card.project(
            summary: try makeSummary(preview: preview),
            tags: []
        )

        XCTAssertEqual(card.excerpt, String(repeating: combined, count: 140) + "…")
        XCTAssertEqual(card.excerpt.count, 141)
    }

    func testFiveTagsExposeThreeAndCountTheRest() throws {
        let tags = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon"].map {
            makeTag($0.lowercased(), displayName: $0)
        }

        let card = Card.project(summary: try makeSummary(), tags: tags)

        XCTAssertEqual(card.visibleTags.map(\.displayName), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(card.visibleTags.map(\.normalizedName), ["alpha", "beta", "gamma"])
        XCTAssertEqual(card.extraTagCount, 2)
        XCTAssertEqual(
            card.allNormalizedTags,
            ["alpha", "beta", "gamma", "delta", "epsilon"]
        )
    }

    func testFailedParseStatusUsesFixedUnreadableExcerptAndStaysReadableFalse() throws {
        let card = Card.project(
            summary: try makeSummary(preview: "private body", status: .failed),
            tags: []
        )

        XCTAssertFalse(card.isReadable)
        XCTAssertEqual(card.excerpt, CardReviewCopy.unreadableNoteExcerpt)
        XCTAssertEqual(CardReviewCopy.unreadableNoteExcerpt, "这条笔记暂时无法读取")
    }

    func testTagFilterRequiresExactNormalizedIdentity() throws {
        let project = Card.project(
            summary: try makeSummary(path: makePath("Project.md")),
            tags: [makeTag("project")]
        )
        let mobile = Card.project(
            summary: try makeSummary(path: makePath("Mobile.md")),
            tags: [makeTag("project/mobile")]
        )

        XCTAssertEqual(
            Card.filtered([project, mobile], byNormalizedTag: "project").map(\.path),
            [project.path]
        )
        XCTAssertEqual(
            Card.filtered([project, mobile], byNormalizedTag: "project/mobile").map(\.path),
            [mobile.path]
        )
    }

    func testOrderedProjectionPreservesSearchHitOrder() throws {
        let first = try makeSummary(path: makePath("A.md"), title: "A")
        let second = try makeSummary(path: makePath("B.md"), title: "B")
        let third = try makeSummary(path: makePath("C.md"), title: "C")
        let summariesByPath = Dictionary(
            uniqueKeysWithValues: [first, second, third].map { ($0.path, $0) }
        )

        let cards = Card.cards(
            for: [third.path, first.path, second.path],
            summariesByPath: summariesByPath,
            tagsByPath: [:]
        )

        XCTAssertEqual(cards.map(\.path), [third.path, first.path, second.path])
    }

    func testOrderedProjectionSkipsPathsWithoutAnIndexedSummary() throws {
        let first = try makeSummary(path: makePath("A.md"), title: "A")
        let second = try makeSummary(path: makePath("B.md"), title: "B")
        let missing = try makePath("Gone.md")
        let summariesByPath = [
            first.path: first,
            second.path: second,
        ]

        let cards = Card.cards(
            for: [first.path, missing, second.path],
            summariesByPath: summariesByPath,
            tagsByPath: [:]
        )

        XCTAssertEqual(cards.map(\.path), [first.path, second.path])
    }

    func testLoadPublishesCardsInIndexOrderAndAvailability() async throws {
        let newer = try makeSummary(path: makePath("Newer.md"), title: "Newer")
        let older = try makeSummary(path: makePath("Older.md"), title: "Older")
        let tags = [newer.path: [makeTag("swift")]]
        let availability = IndexAvailabilityState(
            unavailableCount: 1,
            staleNotePaths: [older.path]
        )
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [newer, older] },
                loadTags: { tags },
                availability: { availability }
            )
        )

        await model.load()

        XCTAssertEqual(
            model.state,
            .content(Card.cards(from: [newer, older], tagsByPath: tags))
        )
        XCTAssertEqual(model.availability, availability)
    }

    func testSearchAndEmptyQuerySwitchBetweenSearchAndTimeOrder() async throws {
        let newer = try makeSummary(path: makePath("Newer.md"), title: "Newer")
        let older = try makeSummary(path: makePath("Older.md"), title: "Older")
        let source = SearchRecordingSource(
            notes: [newer, older],
            hits: [
                makeHit(from: older),
                makeHit(from: newer),
            ]
        )
        let model = CardFeedFeatureModel(source: await source.dataSource)

        await model.load()
        XCTAssertEqual(model.state.visibleCards.map(\.path), [newer.path, older.path])

        await model.search("alpha")
        XCTAssertEqual(model.query, "alpha")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [older.path, newer.path])

        await model.search("   ")
        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [newer.path, older.path])
        let searchCount = await source.searchCount
        XCTAssertEqual(searchCount, 1)
    }

    func testFailedSearchKeepsPreviouslyVisibleCards() async throws {
        let note = try makeSummary()
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [note] },
                search: { _ in throw PrivateFailure.sensitive("private search details") }
            )
        )
        await model.load()
        let visibleCards = model.state.visibleCards
        XCTAssertEqual(visibleCards.count, 1)

        await model.search("missing")

        XCTAssertEqual(model.state, .failure(.loadFailed, visibleCards: visibleCards))
        XCTAssertFalse(String(reflecting: model.state).contains("private search details"))
    }

    func testRefreshFailureKeepsPreviouslyVisibleCards() async throws {
        let note = try makeSummary()
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [note] },
                refresh: { throw PrivateFailure.sensitive("private refresh details") }
            )
        )
        await model.load()
        let visibleCards = model.state.visibleCards
        XCTAssertEqual(visibleCards.count, 1)

        await model.refresh()

        XCTAssertEqual(model.state, .failure(.refreshFailed, visibleCards: visibleCards))
    }

    func testTagFilterAppliesToCurrentCardsAndClears() async throws {
        let project = try makeSummary(path: makePath("Project.md"), title: "Project")
        let mobile = try makeSummary(path: makePath("Mobile.md"), title: "Mobile")
        let tags = [
            project.path: [makeTag("project")],
            mobile.path: [makeTag("project/mobile")],
        ]
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [project, mobile] },
                loadTags: { tags }
            )
        )
        await model.load()

        model.filter(byNormalizedTag: "project")
        XCTAssertEqual(model.activeNormalizedTag, "project")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [project.path])

        model.clearTagFilter()
        XCTAssertNil(model.activeNormalizedTag)
        XCTAssertEqual(model.state.visibleCards.map(\.path), [project.path, mobile.path])
    }

    func testFixedReviewCopyMatchesRequirement() {
        XCTAssertEqual(CardReviewCopy.unreadableNoteExcerpt, "这条笔记暂时无法读取")
        XCTAssertEqual(CardReviewCopy.insufficientCandidates(3), "符合规则的只有 3 条")
        XCTAssertEqual(CardReviewCopy.emptyCandidates, "没有符合规则的笔记")
        XCTAssertEqual(CardReviewCopy.confirmRedraw, "按新规则重新抽取今日回顾？")
        XCTAssertEqual(CardReviewCopy.persistenceFailedNotice, "本次回顾未能保存")
    }

    func testSearchBeforeLoadLoadsNotesAndTagsLazily() async throws {
        let note = try makeSummary()
        let tag = makeTag("swift")
        let hit = makeHit(from: note)
        let tags = [note.path: [tag]]
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [note] in [note] },
                loadTags: { tags },
                search: { [hit] _ in [hit] }
            )
        )

        await model.search("swift")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [note.path])
        XCTAssertEqual(model.state.visibleCards.first?.visibleTags, [NoteTag(summary: tag)])

        await model.search("")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [note.path])
    }

    func testSearchCancellationRestoresPreviousState() async throws {
        let note = try makeSummary()
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [note] },
                search: { _ in throw CancellationError() }
            )
        )
        await model.load()
        let previousState = model.state

        await model.search("alpha")

        XCTAssertEqual(model.state, previousState)
    }

    func testRefreshWithActiveQueryKeepsSearchOrder() async throws {
        let newer = try makeSummary(path: makePath("Newer.md"), title: "Newer")
        let older = try makeSummary(path: makePath("Older.md"), title: "Older")
        let newerHit = makeHit(from: newer)
        let olderHit = makeHit(from: older)
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [newer, older] },
                search: { [olderHit, newerHit] _ in [olderHit, newerHit] }
            )
        )

        await model.load()
        await model.search("alpha")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [older.path, newer.path])

        await model.refresh()

        XCTAssertEqual(model.query, "alpha")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [older.path, newer.path])
    }

    func testRefreshWithoutActiveQueryRecomputesTheTimeOrder() async throws {
        let newer = try makeSummary(path: makePath("Newer.md"), title: "Newer")
        let older = try makeSummary(path: makePath("Older.md"), title: "Older")
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(loadNotes: { [newer, older] })
        )

        await model.load()
        await model.refresh()

        XCTAssertEqual(model.query, "")
        XCTAssertEqual(model.state.visibleCards.map(\.path), [newer.path, older.path])
    }

    func testLoadCancellationRestoresThePreviousState() async throws {
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(loadNotes: { throw CancellationError() })
        )

        await model.load()

        XCTAssertEqual(model.state, .loading)
    }

    func testAvailabilityFailureDoesNotHideCards() async throws {
        let note = try makeSummary()
        let model = CardFeedFeatureModel(
            source: CardFeedDataSource(
                loadNotes: { [note] },
                availability: {
                    throw PrivateFailure.sensitive("private diagnostic details")
                }
            )
        )

        await model.load()

        XCTAssertEqual(model.state.visibleCards.map(\.path), [note.path])
        XCTAssertEqual(model.availability.unavailableCount, 0)
    }

    func testDisplayTagBadgesFormatsVisibleTagsAndOverflowSuffix() throws {
        let summary = try makeSummary()

        let untagged = Card.project(summary: summary, tags: [])
        XCTAssertEqual(untagged.displayTagBadges, [])

        let twoTags = Card.project(
            summary: summary,
            tags: [makeTag("alpha"), makeTag("beta", displayName: "Beta")]
        )
        XCTAssertEqual(twoTags.displayTagBadges, ["#alpha", "#Beta"])

        let fiveTags = Card.project(
            summary: summary,
            tags: ["t1", "t2", "t3", "t4", "t5"].map { makeTag($0) }
        )
        XCTAssertEqual(fiveTags.displayTagBadges, ["#t1", "#t2", "#t3", "+2"])
    }
}

extension CardFeedModelTests {
    private enum PrivateFailure: Error, Sendable {
        case sensitive(String)
    }

    private func makePath(_ rawPath: String) throws -> VaultPath {
        try VaultPath(decodedRelativePath: rawPath)
    }

    private func makeSummary(
        path: VaultPath? = nil,
        title: String = "Title",
        preview: String = "Preview",
        modifiedAt: Date = Date(timeIntervalSince1970: 10),
        status: IndexedNoteParseStatus = .complete
    ) throws -> IndexedNoteSummary {
        IndexedNoteSummary(
            path: try path ?? VaultPath(decodedRelativePath: "note.md"),
            title: title,
            preview: preview,
            modifiedAt: modifiedAt,
            parseStatus: status
        )
    }

    private func makeHit(from summary: IndexedNoteSummary) -> IndexSearchHit {
        IndexSearchHit(
            path: summary.path,
            title: summary.title,
            preview: summary.preview,
            parseStatus: summary.parseStatus,
            modifiedAt: summary.modifiedAt
        )
    }

    private func makeTag(
        _ normalizedName: String,
        displayName: String? = nil
    ) -> IndexedTagSummary {
        IndexedTagSummary(
            normalizedName: normalizedName,
            displayName: displayName ?? normalizedName,
            noteCount: 1
        )
    }
}

private actor SearchRecordingSource {
    private let notes: [IndexedNoteSummary]
    private let hits: [IndexSearchHit]
    private(set) var searchCount = 0

    init(notes: [IndexedNoteSummary], hits: [IndexSearchHit]) {
        self.notes = notes
        self.hits = hits
    }

    var dataSource: CardFeedDataSource {
        CardFeedDataSource(
            loadNotes: { [notes] in notes },
            search: { [self] _ in await nextHits() }
        )
    }

    private func nextHits() -> [IndexSearchHit] {
        searchCount += 1
        return hits
    }
}
