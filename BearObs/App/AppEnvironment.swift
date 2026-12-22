import Foundation
import Observation

#if SWIFT_PACKAGE
    import BearObsDomain
    import BearObsIndex
    import BearObsLibrary
    import BearObsLocalVault
    import BearObsUserState
#endif

enum AppEnvironmentError: Error, Sendable {
    case applicationSupportUnavailable
    case unavailable
    case vaultNotSelected
    case invalidSelectedVault
}

@MainActor
struct AppEnvironment {
    let libraryModel: LibraryFeatureModel
    let tagsModel: TagsFeatureModel
    let searchModel: SearchFeatureModel
    let recentModel: SearchFeatureModel
    let favoritesModel: FavoritesFeatureModel
    let cardFeedSource: CardFeedDataSource
    let reviewModel: ReviewSessionModel
    let readerSource: ReaderDataSource
    let editorSource: EditorDataSource?
    let vaultID: UUID?
    let vaultURL: URL?
    private let vaultScope: VaultScope?

    static func live() throws -> AppEnvironment {
        let directories = try AppDirectories.makeLive()
        let selectionStore = try VaultSelectionStore(directory: directories.root)
        guard let selection = try selectionStore.load() else {
            throw AppEnvironmentError.vaultNotSelected
        }

        let resolved: (url: URL, isStale: Bool)
        do {
            resolved = try selection.resolve()
        } catch {
            throw AppEnvironmentError.invalidSelectedVault
        }
        let scope = VaultScope(url: resolved.url)
        let currentSelection: VaultSelection
        if resolved.isStale {
            let refreshed = try VaultSelection.make(for: resolved.url)
            currentSelection = VaultSelection(
                id: selection.id,
                bookmarkData: refreshed.bookmarkData
            )
            try selectionStore.save(currentSelection)
        } else {
            currentSelection = selection
        }
        return try make(
            root: resolved.url,
            selection: currentSelection,
            directories: directories,
            scope: scope
        )
    }

    static func make(
        root: URL,
        selection: VaultSelection,
        directories: AppDirectories
    ) throws -> AppEnvironment {
        try make(
            root: root,
            selection: selection,
            directories: directories,
            scope: nil
        )
    }

    private static func make(
        root: URL,
        selection: VaultSelection,
        directories: AppDirectories,
        scope retainedScope: VaultScope?
    ) throws -> AppEnvironment {
        let scope = retainedScope ?? VaultScope(url: root)
        let vault = try LocalVaultStore(root: root)
        let metadata = try directories.metadata(for: selection.id)
        let repository = try SQLiteIndexRepository(
            path: metadata.appendingPathComponent("index.sqlite").path
        )
        #if os(iOS)
            let readerSnapshots = try? IndexedSourceSnapshotStore(
                directory: metadata.appendingPathComponent("ReaderSnapshots", isDirectory: true)
            )
        #else
            let readerSnapshots: IndexedSourceSnapshotStore? = nil
        #endif
        let scanner = try IncrementalIndexScanner(
            root: root,
            repository: repository,
            snapshots: readerSnapshots
        )
        let indexReadiness = IndexReadiness(scanner: scanner)
        let userState = try FileUserStateStore(metadataDirectory: metadata)

        let librarySource = LibraryDataSource(
            load: {
                try await indexReadiness.ensureReady()
                return try await repository.libraryNotes()
            },
            refresh: {
                try await indexReadiness.refresh()
            },
            requiresInitialIndex: {
                await indexReadiness.requiresInitialIndex()
            },
            availability: {
                try await repository.availabilityState()
            }
        )
        let tagSource = TagLibraryDataSource(
            loadTags: {
                try await indexReadiness.ensureReady()
                return try await repository.libraryTags()
            },
            loadNotes: { tag in
                try await indexReadiness.ensureReady()
                return try await repository.libraryNotes(taggedWith: tag)
            }
        )
        let searchSource = SearchDataSource { query in
            try await indexReadiness.ensureReady()
            return try await repository.search(query)
        }
        let favoriteSource = FavoriteDataSource(
            loadNotes: {
                try await indexReadiness.ensureReady()
                return try await repository.libraryNotes()
            },
            loadFavoritePaths: { try await userState.favoritePaths() },
            setFavorite: { path, isFavorite in
                try await userState.setFavorite(path, isFavorite: isFavorite)
            }
        )
        let favoritesModel = FavoritesFeatureModel(source: favoriteSource)
        let libraryModel = LibraryFeatureModel(source: librarySource)
        let tagsModel = TagsFeatureModel(source: tagSource)
        let searchModel = SearchFeatureModel(source: searchSource)
        let recentModel = SearchFeatureModel(source: searchSource)
        let cardFeedSource = CardFeedDataSource(
            loadNotes: {
                try await indexReadiness.ensureReady()
                return try await repository.libraryNotes()
            },
            loadTags: {
                try await indexReadiness.ensureReady()
                return try await repository.libraryTagsByNotePath()
            },
            search: { query in
                try await indexReadiness.ensureReady()
                return try await repository.search(query)
            },
            refresh: {
                try await indexReadiness.refresh()
            },
            requiresInitialIndex: {
                await indexReadiness.requiresInitialIndex()
            },
            availability: {
                try await repository.availabilityState()
            }
        )
        let reviewStateStore = try ReviewStateStore(metadataDirectory: metadata)
        let reviewModel = ReviewSessionModel(
            vaultID: selection.id,
            source: ReviewDataSource(
                loadRule: { try await reviewStateStore.load().rule },
                loadBatch: { try await reviewStateStore.load().batch },
                save: { rule, batch in
                    try await reviewStateStore.save(rule: rule, batch: batch)
                },
                loadNotes: {
                    try await indexReadiness.ensureReady()
                    return try await repository.libraryNotes()
                },
                loadTags: {
                    try await indexReadiness.ensureReady()
                    return try await repository.libraryTagsByNotePath()
                }
            )
        )
        // Recorded platform seam (REQ-004 §7, ADR-010): the iOS app is
        // read-only and never receives an editing source, so its reader is
        // constructed with `editorSource == nil` and the editing UI stays
        // compiled out (see ReaderView / ReaderInlineEditor).
        #if os(macOS)
            let editorSource: EditorDataSource? = EditorDataSource.localVault(vault) { path in
                try await indexReadiness.refresh(path)
                async let library: Void = libraryModel.load()
                async let tags: Void = tagsModel.load()
                async let favorites: Void = favoritesModel.reload()
                async let recent: Void = recentModel.search("")
                let query = await searchModel.query
                async let search: Void = searchModel.search(query)
                _ = await (library, tags, favorites, recent, search)
            }
        #else
            let editorSource: EditorDataSource? = nil
        #endif

        return AppEnvironment(
            libraryModel: libraryModel,
            tagsModel: tagsModel,
            searchModel: searchModel,
            recentModel: recentModel,
            favoritesModel: favoritesModel,
            cardFeedSource: cardFeedSource,
            reviewModel: reviewModel,
            readerSource: .localVault(
                vault,
                wikiLinks: .index(repository),
                indexedFallback: readerSnapshots.map {
                    ReaderIndexedFallback(repository: repository, snapshots: $0)
                }
            ),
            editorSource: editorSource,
            vaultID: selection.id,
            vaultURL: root,
            vaultScope: scope
        )
    }

    static let unavailable = AppEnvironment(
        libraryModel: LibraryFeatureModel(
            source: LibraryDataSource(
                load: { throw AppEnvironmentError.unavailable },
                refresh: { throw AppEnvironmentError.unavailable }
            )
        ),
        tagsModel: TagsFeatureModel(
            source: TagLibraryDataSource(
                loadTags: { throw AppEnvironmentError.unavailable },
                loadNotes: { _ in throw AppEnvironmentError.unavailable }
            )
        ),
        searchModel: SearchFeatureModel(
            source: SearchDataSource { _ in throw AppEnvironmentError.unavailable }
        ),
        recentModel: SearchFeatureModel(
            source: SearchDataSource { _ in throw AppEnvironmentError.unavailable }
        ),
        favoritesModel: FavoritesFeatureModel(
            source: FavoriteDataSource(
                loadNotes: { throw AppEnvironmentError.unavailable },
                loadFavoritePaths: { throw AppEnvironmentError.unavailable },
                setFavorite: { _, _ in throw AppEnvironmentError.unavailable }
            )
        ),
        cardFeedSource: CardFeedDataSource(
            loadNotes: { throw AppEnvironmentError.unavailable },
            loadTags: { throw AppEnvironmentError.unavailable },
            search: { _ in throw AppEnvironmentError.unavailable },
            refresh: { throw AppEnvironmentError.unavailable },
            availability: { throw AppEnvironmentError.unavailable }
        ),
        reviewModel: ReviewSessionModel(
            vaultID: UUID(),
            source: ReviewDataSource(
                loadRule: { throw AppEnvironmentError.unavailable },
                loadBatch: { throw AppEnvironmentError.unavailable },
                save: { _, _ in throw AppEnvironmentError.unavailable },
                loadNotes: { throw AppEnvironmentError.unavailable },
                loadTags: { throw AppEnvironmentError.unavailable }
            )
        ),
        readerSource: .unavailable,
        editorSource: nil,
        vaultID: nil,
        vaultURL: nil,
        vaultScope: nil
    )
}

@MainActor
@Observable
final class AppWorkspaceModel {
    private(set) var environment: AppEnvironment
    private(set) var vaultURL: URL?
    private(set) var errorMessage: String?

    private let directories: AppDirectories?
    private let selectionStore: VaultSelectionStore?

    init(
        environment: AppEnvironment,
        vaultURL: URL? = nil,
        errorMessage: String? = nil,
        directories: AppDirectories? = nil,
        selectionStore: VaultSelectionStore? = nil
    ) {
        self.environment = environment
        self.vaultURL = vaultURL
        self.errorMessage = errorMessage
        self.directories = directories
        self.selectionStore = selectionStore
    }

    convenience init() {
        let directories = try? AppDirectories.makeLive()
        let selectionStore = directories.flatMap { try? VaultSelectionStore(directory: $0.root) }
        do {
            let environment = try AppEnvironment.live()
            self.init(
                environment: environment,
                vaultURL: environment.vaultURL,
                directories: directories,
                selectionStore: selectionStore
            )
        } catch {
            self.init(
                environment: .unavailable,
                errorMessage: Self.vaultRecoveryMessage(for: error),
                directories: directories,
                selectionStore: selectionStore
            )
        }
        if let autoOpenVault {
            openVault(autoOpenVault)
        }
    }

    /// UI 测试通过该环境变量在启动时直接打开测试自建的临时 Vault，
    /// 不驱动打开面板，也不读取开发者机器上一次选择的 Vault（REQ-002 P6）。
    private var autoOpenVault: URL? {
        guard
            let raw = ProcessInfo.processInfo.environment[
                AppDirectories.autoOpenVaultEnvironmentKey
            ],
            !raw.isEmpty
        else { return nil }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    func openVault(_ root: URL) {
        errorMessage = nil
        if vaultURL?.standardizedFileURL == root.standardizedFileURL {
            return
        }
        guard let directories, let selectionStore else {
            errorMessage = "无法准备本地数据目录。"
            return
        }
        var pendingID: UUID?
        var pendingEnvironment: AppEnvironment?
        do {
            let selection = try VaultSelection.make(for: root)
            pendingID = selection.id
            pendingEnvironment = try AppEnvironment.make(
                root: root,
                selection: selection,
                directories: directories
            )
            try selectionStore.save(selection)
            guard let nextEnvironment = pendingEnvironment else {
                throw AppEnvironmentError.unavailable
            }
            environment = nextEnvironment
            vaultURL = root
            pendingID = nil
        } catch {
            pendingEnvironment = nil
            if let pendingID {
                try? directories.removeVaultData(for: pendingID)
            }
            errorMessage = "无法打开此 Vault，请确认它是可访问的文件夹。"
        }
    }

    #if DEBUG
        /// XCTest cannot reliably navigate UIDocumentPicker to the test runner's
        /// temporary directory. Keep the seam narrow: it substitutes only the
        /// successful picker result while the real picker remains covered by a
        /// separate UI test.
        func openUITestVaultIfConfigured(
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> Bool {
            guard
                environment[AppDirectories.appSupportOverrideEnvironmentKey] != nil,
                let raw = environment[AppDirectories.uiTestImportVaultEnvironmentKey],
                !raw.isEmpty
            else { return false }
            handleVaultImport(
                .success([URL(fileURLWithPath: raw, isDirectory: true)])
            )
            return true
        }
    #endif

    func handleVaultImport(_ result: Result<[URL], any Error>) {
        switch Self.vaultImportDecision(for: result) {
        case .selected(let url):
            openVault(url)
        case .cancelled:
            break
        case .failed:
            errorMessage = "无法完成文件夹选择，请稍后重试。"
        }
    }

    func dismissErrorMessage() {
        errorMessage = nil
    }

    static func vaultRecoveryMessage(for error: any Error) -> String? {
        if let environmentError = error as? AppEnvironmentError {
            switch environmentError {
            case .vaultNotSelected:
                return nil
            case .invalidSelectedVault:
                return "之前选择的 Vault 已失效或无权访问，请重新选择。"
            case .applicationSupportUnavailable, .unavailable:
                return "无法准备本地数据，请稍后重试。"
            }
        }
        if error is VaultSelectionStoreError {
            return "无法恢复之前选择的 Vault，请重新选择。"
        }
        return "之前选择的 Vault 已失效或无权访问，请重新选择。"
    }

    static func vaultImportDecision(
        for result: Result<[URL], any Error>
    ) -> VaultImportDecision {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return .failed }
            return .selected(url)
        case .failure(let error):
            if error is CancellationError { return .cancelled }
            let cocoaError = error as NSError
            if cocoaError.domain == NSCocoaErrorDomain,
                cocoaError.code == NSUserCancelledError
            {
                return .cancelled
            }
            return .failed
        }
    }
}

enum VaultImportDecision: Equatable {
    case selected(URL)
    case cancelled
    case failed
}

private final class VaultScope {
    let url: URL
    private let hasSecurityScopedAccess: Bool

    init(url: URL) {
        self.url = url
        hasSecurityScopedAccess = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if hasSecurityScopedAccess {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

actor IndexReadiness {
    private let scanner: IncrementalIndexScanner
    private var isReady = false
    private var readinessTask: Task<IncrementalIndexReport, Error>?
    private var lastReport: IncrementalIndexReport?

    init(scanner: IncrementalIndexScanner) {
        self.scanner = scanner
    }

    func ensureReady() async throws {
        guard !isReady else { return }
        if let readinessTask {
            lastReport = try await readinessTask.value
            return
        }

        let readinessTask = Task { try await scanner.scan() }
        self.readinessTask = readinessTask
        do {
            lastReport = try await readinessTask.value
            isReady = true
            self.readinessTask = nil
        } catch {
            self.readinessTask = nil
            throw error
        }
    }

    func requiresInitialIndex() -> Bool {
        !isReady
    }

    func refresh() async throws {
        lastReport = try await scanner.scan()
        isReady = true
    }

    func refresh(_ path: VaultPath) async throws {
        try await scanner.refresh(path)
        isReady = true
    }

    func latestReport() -> IncrementalIndexReport? {
        lastReport
    }
}

struct AppDirectories {
    let root: URL
    let vaults: URL

    /// UI 测试通过该环境变量把全部本地状态重定向到临时目录，
    /// 不读取也不写入开发者机器上真实选择的 Vault。
    static let appSupportOverrideEnvironmentKey = "BEAROBS_APP_SUPPORT_ROOT"
    /// UI 测试通过该环境变量指定启动时直接打开的 Vault 目录。
    static let autoOpenVaultEnvironmentKey = "BEAROBS_AUTOPEN_VAULT"
    #if DEBUG
        /// UI-test-only replacement for a successful document-picker result.
        static let uiTestImportVaultEnvironmentKey = "BEAROBS_UI_TEST_IMPORT_VAULT"
    #endif

    static func makeLive(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> AppDirectories {
        let root: URL
        if let override = environment[Self.appSupportOverrideEnvironmentKey], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            guard
                let applicationSupport = FileManager.default.urls(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask
                ).first
            else {
                throw AppEnvironmentError.applicationSupportUnavailable
            }
            root = applicationSupport.appendingPathComponent("BearObs", isDirectory: true)
        }
        let vaults = root.appendingPathComponent("Vaults", isDirectory: true)
        try FileManager.default.createDirectory(
            at: vaults,
            withIntermediateDirectories: true,
            attributes: nil
        )
        return AppDirectories(root: root, vaults: vaults)
    }

    func metadata(for id: UUID) throws -> URL {
        let metadata =
            vaults
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("Metadata", isDirectory: true)
        try FileManager.default.createDirectory(
            at: metadata,
            withIntermediateDirectories: true,
            attributes: nil
        )
        return metadata
    }

    func removeVaultData(for id: UUID) throws {
        let vaultData = vaults.appendingPathComponent(id.uuidString, isDirectory: true)
        guard FileManager.default.fileExists(atPath: vaultData.path) else { return }
        try FileManager.default.removeItem(at: vaultData)
    }
}
