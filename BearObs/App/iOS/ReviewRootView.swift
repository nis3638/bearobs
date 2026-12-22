import SwiftUI

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsLibrary
#endif

/// 「回顾」tab（REQ-005 FR-002）。The view is a thin shell: rule evaluation,
/// daily batch stability and persistence all live in `ReviewSessionModel`.
/// It deliberately contains no statistics, heatmap or drawer chrome.
struct ReviewRootView: View {
    let model: ReviewSessionModel
    let readerSource: ReaderDataSource
    let favorites: FavoritesFeatureModel?
    let openVault: () -> Void

    @State private var isEditorPresented = false
    @State private var editingRule: ReviewRule?
    @State private var pendingRule: ReviewRule?
    @State private var isRedrawConfirmationPresented = false
    @State private var selection: VaultPath?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("回顾")
                .task { await model.open(today: Date(), calendar: .current) }
                .toolbar { OpenVaultToolbar(openVault: openVault) }
                .navigationDestination(item: $selection) { path in
                    ReaderView(
                        path: path,
                        source: readerSource,
                        favorites: favorites,
                        editorSource: nil
                    )
                }
        }
        .sheet(
            isPresented: $isEditorPresented,
            onDismiss: presentPendingConfirmation
        ) {
            ReviewRuleEditor(
                initialRule: editingRule ?? ReviewRule(),
                isEditing: editingRule != nil,
                availableTags: model.availableTags,
                onSave: save
            )
        }
        .alert(
            CardReviewCopy.confirmRedraw,
            isPresented: $isRedrawConfirmationPresented
        ) {
            Button("取消", role: .cancel) { pendingRule = nil }
            Button("重新抽取") { applyPendingRule() }
        }
        .tabItem {
            Label("回顾", systemImage: "calendar")
                .accessibilityIdentifier("ios-tab-review")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("正在抽取今日回顾")
                .accessibilityIdentifier("review-loading")
        case .needsRuleSetup:
            ContentUnavailableView {
                Label("设置每日回顾", systemImage: "calendar")
            } description: {
                Text("选择内容范围、时间范围和每天的数量。")
            } actions: {
                Button("设置规则") { presentEditor(nil) }
                    .accessibilityIdentifier("review-setup-rule")
            }
        case .ready(let rule, let cards, let total, let persistenceFailed):
            readyContent(
                rule: rule,
                cards: cards,
                total: total,
                persistenceFailed: persistenceFailed
            )
        case .failure:
            WorkspaceFailureView(
                title: "无法加载今日回顾",
                message: "请重试。回顾规则和笔记内容不会因此改变。",
                retry: {
                    Task { await model.open(today: Date(), calendar: .current) }
                }
            )
            .accessibilityIdentifier("review-error")
        }
    }

    private func readyContent(
        rule: ReviewRule,
        cards: [Card],
        total: Int,
        persistenceFailed: Bool
    ) -> some View {
        List {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text(ReviewRulePresentation.summary(for: rule))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("review-rule-summary")
                    Spacer(minLength: 8)
                    Button("调整规则") { presentEditor(rule) }
                        .accessibilityIdentifier("review-adjust-rule")
                }
                if persistenceFailed {
                    Label(
                        CardReviewCopy.persistenceFailedNotice,
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review-persistence-notice")
                }
            }
            if cards.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label(
                            CardReviewCopy.emptyCandidates,
                            systemImage: "tray"
                        )
                    } description: {
                        Text("换一个内容范围或时间范围再试试。")
                    } actions: {
                        Button("调整规则") { presentEditor(rule) }
                            .accessibilityIdentifier("review-empty-adjust-rule")
                    }
                }
            } else {
                Section("今日回顾") {
                    ForEach(cards) { card in
                        Button {
                            selection = card.path
                        } label: {
                            ReviewCardRow(card: card)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("review-card-\(card.path)")
                    }
                    if total < rule.dailyCount, total > 0 {
                        Text(CardReviewCopy.insufficientCandidates(total))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("review-insufficient-candidates")
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func presentEditor(_ rule: ReviewRule?) {
        editingRule = rule
        isEditorPresented = true
    }

    private func save(_ rule: ReviewRule) {
        guard editingRule != nil else {
            Task {
                await model.applyRule(
                    rule,
                    today: Date(),
                    calendar: .current
                )
            }
            return
        }
        pendingRule = rule
    }

    private func presentPendingConfirmation() {
        guard pendingRule != nil else { return }
        isRedrawConfirmationPresented = true
    }

    private func applyPendingRule() {
        guard let pendingRule else { return }
        self.pendingRule = nil
        Task {
            await model.applyRule(
                pendingRule,
                today: Date(),
                calendar: .current
            )
        }
    }
}

private struct ReviewCardRow: View {
    let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.title)
                .font(.headline)
                .lineLimit(2)
            Text(card.excerpt)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            if !card.displayTagBadges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(card.displayTagBadges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
                }
            }
            Text(card.modifiedAt, style: .relative)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
