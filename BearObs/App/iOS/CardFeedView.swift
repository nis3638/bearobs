import SwiftUI

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsIndex
    import BearObsLibrary
#endif

/// iPhone 卡片流（REQ-005 FR-001 / FR-003 / FR-004）。
///
/// The view is a thin shell: projection, exact tag filtering and the offline
/// search all live in `CardFeedFeatureModel`, so the branches kept here are the
/// mutually exclusive view states required by T4. Every `CardFeedView` owns its
/// own model, which is what keeps the tag tab's pre-filtered feed independent
/// from the notes tab's home feed.
struct CardFeedView: View {
    @State private var model: CardFeedFeatureModel
    @State private var searchText = ""
    @State private var isInitialLoadRequested = false
    @State private var isInitialTagApplied = false
    @State private var selection: VaultPath?

    private let initialTag: String?
    private let title: String
    private let listIdentifier: String
    private let readerSource: ReaderDataSource
    private let favorites: FavoritesFeatureModel?
    private let openVault: () -> Void

    init(
        source: CardFeedDataSource,
        readerSource: ReaderDataSource,
        favorites: FavoritesFeatureModel?,
        initialTag: String? = nil,
        title: String = "笔记",
        listIdentifier: String = "workspace-note-list",
        openVault: @escaping () -> Void
    ) {
        _model = State(initialValue: CardFeedFeatureModel(source: source))
        self.initialTag = initialTag
        self.title = title
        self.listIdentifier = listIdentifier
        self.readerSource = readerSource
        self.favorites = favorites
        self.openVault = openVault
    }

    var body: some View {
        content
            .navigationTitle(title)
            .searchable(text: $searchText, prompt: "标题、正文或标签")
            .task { await loadIfNeeded() }
            .task(id: searchText) { await searchIfNeeded() }
            .refreshable { await model.refresh() }
            .toolbar { OpenVaultToolbar(openVault: openVault) }
            .navigationDestination(item: $selection) { path in
                ReaderView(
                    path: path,
                    source: readerSource,
                    favorites: favorites,
                    editorSource: nil
                )
            }
            .accessibilityIdentifier(listIdentifier)
    }

    /// `CardFeedFeatureModel.load()` resets the query, so the very first load is
    /// the only one this view may trigger. Returning from the reader re-runs
    /// `.task`; the guard keeps the current query, tag filter and scroll
    /// position intact.
    private func loadIfNeeded() async {
        if !isInitialLoadRequested {
            isInitialLoadRequested = true
            await model.load()
        }
        if let initialTag, !isInitialTagApplied {
            isInitialTagApplied = true
            model.filter(byNormalizedTag: initialTag)
        }
    }

    private func searchIfNeeded() async {
        guard searchText != model.query else { return }
        await model.search(searchText)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("正在加载笔记")
        case .indexing(let cards):
            cardList(cards, status: .indexing, retry: nil)
        case .content(let cards):
            cardList(cards, status: nil, retry: nil)
        case .empty:
            emptyState
        case .failure(let failure, let cards):
            if cards.isEmpty {
                WorkspaceFailureView(
                    title: Self.failureTitle(failure),
                    message: "请重试；如果问题持续，可在设置中重建索引。",
                    retry: { Task { await model.load() } }
                )
            } else {
                cardList(
                    cards,
                    status: .failure(
                        title: Self.failureTitle(failure),
                        message: "现有笔记仍可阅读。请稍后重试更新。"
                    ),
                    retry: { Task { await model.refresh() } }
                )
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.availability.unavailableCount > 0 {
            LibraryUnavailableSourcesView(
                count: model.availability.unavailableCount,
                retry: { Task { await model.refresh() } }
            )
        } else {
            ContentUnavailableView(
                "还没有笔记",
                systemImage: "doc.text",
                description: Text("这个 Vault 中还没有可读取的 Markdown 笔记。")
            )
            .accessibilityIdentifier("workspace-note-list-empty")
        }
    }

    private func cardList(
        _ cards: [Card],
        status: WorkspaceNoteListStatus?,
        retry: (() -> Void)?
    ) -> some View {
        List {
            if model.availability.unavailableCount > 0 {
                Section {
                    LibraryUnavailableSourcesRow(
                        count: model.availability.unavailableCount
                    )
                }
            }
            if let activeTag = model.activeNormalizedTag {
                Section {
                    CardFeedFilterChip(normalizedName: activeTag) {
                        model.clearTagFilter()
                    }
                }
            }
            if let status {
                Section {
                    WorkspaceNoteListStatusRow(status: status, retry: retry)
                }
            }
            Section("笔记") {
                ForEach(cards) { card in
                    CardRow(
                        card: card,
                        open: { selection = card.path },
                        selectTag: { model.filter(byNormalizedTag: $0.normalizedName) }
                    )
                }
            }
        }
        .listStyle(.plain)
    }

    private static func failureTitle(_ failure: LibraryFailure) -> String {
        failure == .loadFailed ? "无法加载笔记" : "索引更新失败"
    }
}

/// A card's visual body is one combined accessibility element, so the row is
/// still announced (and tappable) as a single note. Tag capsules stay separate
/// buttons: tapping one filters the current feed instead of opening the reader.
private struct CardRow: View {
    let card: Card
    let open: () -> Void
    let selectTag: (NoteTag) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cardBody
            tagRow
        }
        .padding(.vertical, 6)
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.title)
                .font(.headline)
                .lineLimit(2)
            Text(card.excerpt)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            HStack(spacing: 6) {
                Text("修改于")
                Text(card.modifiedAt, style: .relative)
                if !card.isReadable {
                    Label("无法读取", systemImage: "exclamationmark.triangle")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var tagRow: some View {
        if !card.visibleTags.isEmpty || card.extraTagCount > 0 {
            HStack(spacing: 6) {
                ForEach(card.visibleTags) { tag in
                    Button {
                        selectTag(tag)
                    } label: {
                        Text("#\(tag.displayName)")
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("card-tag-\(tag.normalizedName)")
                    .accessibilityLabel("标签 \(tag.displayName)")
                }
                if card.extraTagCount > 0 {
                    Text("+\(card.extraTagCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct CardFeedFilterChip: View {
    let normalizedName: String
    let clear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Label("#\(normalizedName)", systemImage: "number")
                .font(.subheadline)
            Spacer(minLength: 8)
            Button("清除", action: clear)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("card-feed-clear-filter")
        }
        .accessibilityIdentifier("card-feed-active-filter")
    }
}
