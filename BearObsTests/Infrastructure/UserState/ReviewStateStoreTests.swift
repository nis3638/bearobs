import Foundation
import XCTest

#if SWIFT_PACKAGE
    import BearObsDomain
    @testable import BearObsUserState
#else
    @testable import BearObs
#endif

final class ReviewStateStoreTests: XCTestCase {
    private let vaultID = UUID(
        uuidString: "11111111-1111-1111-1111-111111111111"
    )!
    private let otherVaultID = UUID(
        uuidString: "22222222-2222-2222-2222-222222222222"
    )!

    // MARK: - Round trip

    func testMissingStateReturnsEmptyWithoutCreatingAFile() async throws {
        let metadata = try makeDirectory()
        let state = stateFile(in: metadata)
        let store = try ReviewStateStore(metadataDirectory: metadata)

        let loaded = try await store.load()

        XCTAssertEqual(loaded, PersistedReviewState())
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
    }

    func testRuleAndBatchRoundTripWhenTheStoreIsRecreated() async throws {
        let metadata = try makeDirectory()
        let rule = makeRule()
        let batch = try makeBatch()
        let firstStore = try ReviewStateStore(metadataDirectory: metadata)

        try await firstStore.save(rule: rule, batch: batch)
        let secondStore = try ReviewStateStore(metadataDirectory: metadata)
        let reloaded = try await secondStore.load()

        XCTAssertEqual(reloaded.rule, rule)
        XCTAssertEqual(reloaded.batch, batch)
        XCTAssertEqual(reloaded, PersistedReviewState(rule: rule, batch: batch))
    }

    func testSavingNilClearsPreviouslyPersistedState() async throws {
        let metadata = try makeDirectory()
        let store = try ReviewStateStore(metadataDirectory: metadata)
        try await store.save(rule: makeRule(), batch: try makeBatch())

        try await store.save(rule: nil, batch: nil)

        let reloaded = try await store.load()
        XCTAssertEqual(reloaded, PersistedReviewState())
    }

    func testSaveRuleAndSaveBatchPreserveEachOther() async throws {
        let metadata = try makeDirectory()
        let store = try ReviewStateStore(metadataDirectory: metadata)
        let rule = makeRule()
        let batch = try makeBatch()

        try await store.saveRule(rule)
        try await store.saveBatch(batch)

        let afterBatch = try await store.load()
        XCTAssertEqual(afterBatch.rule, rule)
        XCTAssertEqual(afterBatch.batch, batch)

        let updatedRule = ReviewRule(
            contentScope: .untagged,
            timeScope: .pastYear,
            dailyCount: 12
        )
        try await store.saveRule(updatedRule)

        let afterRule = try await store.load()
        XCTAssertEqual(afterRule.rule, updatedRule)
        XCTAssertEqual(afterRule.batch, batch)
    }

    func testJSONIncludesSchemaVersionAndIsDeterministic() async throws {
        let firstMetadata = try makeDirectory()
        let secondMetadata = try makeDirectory()
        let firstStore = try ReviewStateStore(metadataDirectory: firstMetadata)
        let secondStore = try ReviewStateStore(metadataDirectory: secondMetadata)

        try await firstStore.save(rule: makeRule(), batch: try makeBatch())
        try await secondStore.save(rule: makeRule(), batch: try makeBatch())

        let firstBytes = try Data(contentsOf: stateFile(in: firstMetadata))
        let secondBytes = try Data(contentsOf: stateFile(in: secondMetadata))
        let json = String(decoding: firstBytes, as: UTF8.self)

        XCTAssertEqual(firstBytes, secondBytes)
        XCTAssertTrue(json.contains(#""schemaVersion":1"#))
    }

    // MARK: - Delete & overwrite hygiene

    func testDeleteIsIdempotentAndLeavesUserStateUntouched() async throws {
        let metadata = try makeDirectory()
        let userState = metadata.appendingPathComponent("user-state.json")
        let sentinel = Data(#"{"favorites":["stable.md"],"schemaVersion":1}"#.utf8)
        try write(sentinel, to: userState)
        let store = try ReviewStateStore(metadataDirectory: metadata)
        try await store.save(rule: makeRule(), batch: try makeBatch())

        try await store.delete()
        let afterDelete = try await store.load()
        try await store.delete()

        XCTAssertEqual(afterDelete, PersistedReviewState())
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: stateFile(in: metadata).path
            )
        )
        XCTAssertEqual(try Data(contentsOf: userState), sentinel)
    }

    func testOverwriteLeavesNoTemporaryFilesAndUsesOwnerOnlyPermissions()
        async throws
    {
        let metadata = try makeDirectory()
        let store = try ReviewStateStore(metadataDirectory: metadata)

        try await store.save(rule: makeRule(), batch: try makeBatch())
        try await store.save(
            rule: ReviewRule(
                contentScope: .excludingTag("archive"),
                timeScope: .pastMonth,
                dailyCount: 4
            ),
            batch: nil
        )

        let entries = try FileManager.default.contentsOfDirectory(
            atPath: metadata.path
        )
        XCTAssertEqual(entries, ["review-state.json"])

        let file = stateFile(in: metadata)
        var information = stat()
        XCTAssertEqual(lstat(file.path, &information), 0)
        XCTAssertEqual(information.st_mode & 0o777, 0o600)
    }

    // MARK: - Isolation & vault safety

    func testTwoVaultsAreIsolated() async throws {
        let firstMetadata = try makeDirectory()
        let secondMetadata = try makeDirectory()
        let firstStore = try ReviewStateStore(metadataDirectory: firstMetadata)
        let secondStore = try ReviewStateStore(metadataDirectory: secondMetadata)
        let rule = makeRule()

        try await firstStore.save(rule: rule, batch: try makeBatch())

        let secondState = try await secondStore.load()
        let firstState = try await firstStore.load()

        XCTAssertEqual(secondState, PersistedReviewState())
        XCTAssertEqual(firstState.rule, rule)
        XCTAssertEqual(firstState.batch, try makeBatch())
    }

    func testSavingLeavesSimulatedVaultBytesUnchanged() async throws {
        let root = try makeDirectory()
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let metadata = root.appendingPathComponent("Metadata", isDirectory: true)
        try createDirectory(vault)
        try createDirectory(metadata)
        let note = vault.appendingPathComponent("Note.md")
        let noteBytes = Data("# Note\n\nStable vault content.\n".utf8)
        try write(noteBytes, to: note)
        let store = try ReviewStateStore(metadataDirectory: metadata)

        try await store.save(rule: makeRule(), batch: try makeBatch())

        XCTAssertEqual(try Data(contentsOf: note), noteBytes)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: vault.path),
            ["Note.md"]
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: stateFile(in: metadata).path
            )
        )
    }

    // MARK: - Directory validation

    func testRejectsANonFileMetadataURL() throws {
        let metadata = try XCTUnwrap(
            URL(string: "https://example.invalid/Metadata")
        )

        XCTAssertThrowsError(
            try ReviewStateStore(metadataDirectory: metadata)
        ) {
            XCTAssertEqual(
                $0 as? ReviewStateStoreError,
                .invalidMetadataDirectory
            )
        }
    }

    func testRejectsAMissingMetadataDirectory() throws {
        let parent = try makeDirectory()
        let missing = parent.appendingPathComponent(
            "MissingMetadata",
            isDirectory: true
        )

        XCTAssertThrowsError(
            try ReviewStateStore(metadataDirectory: missing)
        ) {
            XCTAssertEqual(
                $0 as? ReviewStateStoreError,
                .unavailableMetadataDirectory
            )
        }
    }

    func testRejectsARegularFileAsTheMetadataDirectory() throws {
        let parent = try makeDirectory()
        let file = parent.appendingPathComponent("Metadata")
        try write(Data(), to: file)

        XCTAssertThrowsError(
            try ReviewStateStore(metadataDirectory: file)
        ) {
            XCTAssertEqual(
                $0 as? ReviewStateStoreError,
                .metadataDirectoryIsNotDirectory
            )
        }
    }

    func testRejectsASymbolicLinkAsTheMetadataDirectory() throws {
        let parent = try makeDirectory()
        let actual = parent.appendingPathComponent("Actual", isDirectory: true)
        let link = parent.appendingPathComponent("Metadata", isDirectory: true)
        try createDirectory(actual)
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: actual
        )

        XCTAssertThrowsError(
            try ReviewStateStore(metadataDirectory: link)
        ) {
            XCTAssertEqual(
                $0 as? ReviewStateStoreError,
                .metadataDirectoryIsSymbolicLink
            )
        }
    }

    func testRejectsAReplacementDirectoryAtTheSameMetadataPath() async throws {
        let parent = try makeDirectory()
        let metadata = parent.appendingPathComponent("Metadata", isDirectory: true)
        let original = parent.appendingPathComponent(
            "OriginalMetadata",
            isDirectory: true
        )
        try createDirectory(metadata)
        let store = try ReviewStateStore(metadataDirectory: metadata)
        try FileManager.default.moveItem(at: metadata, to: original)
        try createDirectory(metadata)

        await assertThrows(.metadataDirectoryChanged) {
            _ = try await store.load()
        }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: stateFile(in: metadata).path)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: stateFile(in: original).path)
        )
    }

    // MARK: - State file safety

    func testStateFileSymbolicLinkIsNeverReadOrOverwritten() async throws {
        let parent = try makeDirectory()
        let metadata = parent.appendingPathComponent("Metadata", isDirectory: true)
        try createDirectory(metadata)
        let target = parent.appendingPathComponent("stable-target.json")
        let stable = Data(
            #"{"favorites":["stable.md"],"schemaVersion":1}"#.utf8
        )
        try write(stable, to: target)
        let store = try ReviewStateStore(metadataDirectory: metadata)
        try FileManager.default.createSymbolicLink(
            at: stateFile(in: metadata),
            withDestinationURL: target
        )

        await assertThrows(.stateFileIsNotRegular) {
            _ = try await store.load()
        }
        await assertThrows(.stateFileIsNotRegular) {
            try await store.save(rule: makeRule(), batch: nil)
        }

        XCTAssertEqual(try Data(contentsOf: target), stable)
    }

    func testDirectoryAtStateFilePathFailsClosed() async throws {
        let metadata = try makeDirectory()
        let store = try ReviewStateStore(metadataDirectory: metadata)
        let state = stateFile(in: metadata)
        try createDirectory(state)

        await assertThrows(.stateFileIsNotRegular) {
            _ = try await store.load()
        }
        await assertThrows(.stateFileIsNotRegular) {
            try await store.save(rule: makeRule(), batch: nil)
        }

        var isDirectory: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: state.path,
                isDirectory: &isDirectory
            )
        )
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testDeleteRejectsSymbolicLinkStateWithoutTouchingItsTarget()
        async throws
    {
        let parent = try makeDirectory()
        let metadata = parent.appendingPathComponent(
            "Metadata",
            isDirectory: true
        )
        try createDirectory(metadata)
        let target = parent.appendingPathComponent("stable-target.json")
        let stable = Data(
            #"{"schemaVersion":1,"rule":null,"batch":null}"#.utf8
        )
        try write(stable, to: target)
        let store = try ReviewStateStore(metadataDirectory: metadata)
        let link = stateFile(in: metadata)
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: target
        )

        await assertThrows(.stateFileIsNotRegular) {
            try await store.delete()
        }

        var information = stat()
        XCTAssertEqual(lstat(link.path, &information), 0)
        XCTAssertEqual(information.st_mode & S_IFMT, S_IFLNK)
        XCTAssertEqual(try Data(contentsOf: target), stable)
    }

    func testDeleteRejectsDirectoryAtStateFilePath() async throws {
        let metadata = try makeDirectory()
        let store = try ReviewStateStore(metadataDirectory: metadata)
        let state = stateFile(in: metadata)
        try createDirectory(state)

        await assertThrows(.stateFileIsNotRegular) {
            try await store.delete()
        }

        var isDirectory: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: state.path,
                isDirectory: &isDirectory
            )
        )
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testCorruptJSONFailsClosedAndSaveDoesNotReplaceIt() async throws {
        let metadata = try makeDirectory()
        let state = stateFile(in: metadata)
        let original = Data(#"{"schemaVersion":1,"rule":"#.utf8)
        try write(original, to: state)
        let store = try ReviewStateStore(metadataDirectory: metadata)

        await assertThrows(.invalidState) {
            _ = try await store.load()
        }
        await assertThrows(.invalidState) {
            try await store.save(rule: makeRule(), batch: nil)
        }

        XCTAssertEqual(try Data(contentsOf: state), original)
    }

    func testUnknownSchemaFailsClosedWithoutBeingDowngraded() async throws {
        let metadata = try makeDirectory()
        let state = stateFile(in: metadata)
        let original = Data(
            #"{"schemaVersion":2,"rule":null,"batch":null}"#.utf8
        )
        try write(original, to: state)
        let store = try ReviewStateStore(metadataDirectory: metadata)

        await assertThrows(.unsupportedSchemaVersion) {
            _ = try await store.load()
        }
        await assertThrows(.unsupportedSchemaVersion) {
            try await store.save(rule: makeRule(), batch: nil)
        }

        XCTAssertEqual(try Data(contentsOf: state), original)
    }

    func testInvalidRuleInJSONFailsClosed() async throws {
        let metadata = try makeDirectory()
        try write(
            Data(
                #"{"schemaVersion":1,"rule":{"contentScope":{"kind":"all"},"timeScope":"all","dailyCount":6},"batch":null}"#
                    .utf8
            ),
            to: stateFile(in: metadata)
        )
        let store = try ReviewStateStore(metadataDirectory: metadata)

        await assertThrows(.invalidState) {
            _ = try await store.load()
        }
    }

    func testStateLargerThanOneMiBFailsBeforeJSONDecoding() async throws {
        let metadata = try makeDirectory()
        let state = stateFile(in: metadata)
        let maximumStateBytes = 1_048_576
        var oversized = Data(
            #"{"schemaVersion":1,"rule":null,"batch":null}"#.utf8
        )
        oversized.append(
            Data(repeating: 0x20, count: maximumStateBytes + 1 - oversized.count)
        )
        try write(oversized, to: state)
        let store = try ReviewStateStore(metadataDirectory: metadata)

        await assertThrows(.stateFileTooLarge) {
            _ = try await store.load()
        }

        XCTAssertEqual(try Data(contentsOf: state), oversized)
    }
}

extension ReviewStateStoreTests {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try createDirectory(directory)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    private func createDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
    }

    private func stateFile(in metadataDirectory: URL) -> URL {
        metadataDirectory.appendingPathComponent("review-state.json")
    }

    private func makeRule() -> ReviewRule {
        ReviewRule(
            contentScope: .includingTag("project"),
            timeScope: .pastThreeMonths,
            dailyCount: 8
        )
    }

    private func makeBatch() throws -> ReviewBatch {
        ReviewBatch(
            vaultID: vaultID,
            day: ReviewDay(year: 2026, month: 11, day: 1),
            ruleSnapshot: makeRule(),
            orderedPaths: [
                try VaultPath(decodedRelativePath: "a.md"),
                try VaultPath(decodedRelativePath: "folder/b.md"),
            ]
        )
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url)
    }

    private func assertThrows(
        _ expected: ReviewStateStoreError,
        file: StaticString = #filePath,
        line: UInt = #line,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(
                error as? ReviewStateStoreError,
                expected,
                file: file,
                line: line
            )
        }
    }
}
