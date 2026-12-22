import SwiftUI

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsLibrary
#endif

/// 回顾规则编辑器（REQ-005 FR-002.2 / FR-002.6）。Presentational only: the
/// already-validated draft is handed back to `ReviewRootView`, which owns the
/// confirmation and persistence flow.
struct ReviewRuleEditor: View {
    @Environment(\.dismiss) private var dismiss

    private let isEditing: Bool
    private let availableTags: [NoteTag]
    private let onSave: (ReviewRule) -> Void

    @State private var draftRule: ReviewRule

    init(
        initialRule: ReviewRule,
        isEditing: Bool,
        availableTags: [NoteTag],
        onSave: @escaping (ReviewRule) -> Void
    ) {
        _draftRule = State(initialValue: initialRule)
        self.isEditing = isEditing
        self.availableTags = availableTags
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("内容范围") {
                    Picker("内容范围", selection: contentScopeKind) {
                        ForEach(ContentScopeKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    if contentScopeKind.wrappedValue.usesTag {
                        tagPicker
                    }
                }
                Section("时间范围") {
                    Picker("时间范围", selection: $draftRule.timeScope) {
                        ForEach(ReviewTimeScope.allCases, id: \.self) { scope in
                            Text(ReviewRulePresentation.timeScopeLabel(scope))
                                .tag(scope)
                        }
                    }
                }
                Section("每日数量") {
                    Picker("每日数量", selection: $draftRule.dailyCount) {
                        ForEach(ReviewRule.validDailyCounts, id: \.self) { count in
                            Text("\(count) 条").tag(count)
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "调整回顾规则" : "设置回顾规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("review-rule-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        onSave(draftRule)
                        dismiss()
                    }
                    .disabled(!draftRule.isSubmittable)
                    .accessibilityIdentifier("review-rule-done")
                }
            }
        }
    }

    @ViewBuilder
    private var tagPicker: some View {
        if availableTags.isEmpty {
            Text("还没有可选标签")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("review-rule-no-tags")
        } else {
            Picker("标签", selection: tag) {
                Text("请选择标签").tag("")
                ForEach(availableTags) { tag in
                    Text(tag.displayName).tag(tag.normalizedName)
                }
            }
            .accessibilityIdentifier("review-rule-tag-picker")
        }
    }

    private var contentScopeKind: Binding<ContentScopeKind> {
        Binding(
            get: { ContentScopeKind(scope: draftRule.contentScope) },
            set: { kind in
                let selectedTag = currentTag
                switch kind {
                case .all:
                    draftRule.contentScope = .all
                case .includingTag:
                    draftRule.contentScope = .includingTag(selectedTag)
                case .excludingTag:
                    draftRule.contentScope = .excludingTag(selectedTag)
                case .untagged:
                    draftRule.contentScope = .untagged
                }
            }
        )
    }

    private var tag: Binding<String> {
        Binding(
            get: { currentTag },
            set: { newTag in
                switch ContentScopeKind(scope: draftRule.contentScope) {
                case .includingTag:
                    draftRule.contentScope = .includingTag(newTag)
                case .excludingTag:
                    draftRule.contentScope = .excludingTag(newTag)
                case .all, .untagged:
                    break
                }
            }
        )
    }

    private var currentTag: String {
        switch draftRule.contentScope {
        case .includingTag(let tag), .excludingTag(let tag):
            return tag
        case .all, .untagged:
            return ""
        }
    }
}

private enum ContentScopeKind: String, CaseIterable, Identifiable {
    case all
    case includingTag
    case excludingTag
    case untagged

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all:
            return "全部"
        case .includingTag:
            return "含指定标签"
        case .excludingTag:
            return "排除指定标签"
        case .untagged:
            return "无标签"
        }
    }

    var usesTag: Bool {
        self == .includingTag || self == .excludingTag
    }

    init(scope: ReviewContentScope) {
        switch scope {
        case .all:
            self = .all
        case .includingTag:
            self = .includingTag
        case .excludingTag:
            self = .excludingTag
        case .untagged:
            self = .untagged
        }
    }
}
