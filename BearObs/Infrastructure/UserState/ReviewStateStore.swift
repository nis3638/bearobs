import Darwin
import Foundation

#if SWIFT_PACKAGE
    import BearObsDomain
#endif

public enum ReviewStateStoreError: Error, Equatable, Sendable {
    case invalidMetadataDirectory
    case unavailableMetadataDirectory
    case metadataDirectoryIsNotDirectory
    case metadataDirectoryIsSymbolicLink
    case metadataDirectoryChanged
    case stateFileIsNotRegular
    case stateFileTooLarge
    case invalidState
    case unsupportedSchemaVersion
    case stateReadFailed
    case stateWriteFailed
    case stateDeleteFailed
}

public struct PersistedReviewState: Equatable, Sendable {
    public var rule: ReviewRule?
    public var batch: ReviewBatch?

    public init(rule: ReviewRule? = nil, batch: ReviewBatch? = nil) {
        self.rule = rule
        self.batch = batch
    }
}

public actor ReviewStateStore {
    private static let stateFileName = "review-state.json"
    private static let maximumStateBytes = 1_048_576

    private let metadataPath: String
    private let metadataDevice: dev_t
    private let metadataInode: ino_t

    public init(metadataDirectory: URL) throws {
        guard metadataDirectory.isFileURL else {
            throw ReviewStateStoreError.invalidMetadataDirectory
        }

        var information = stat()
        guard lstat(metadataDirectory.path, &information) == 0 else {
            throw ReviewStateStoreError.unavailableMetadataDirectory
        }
        switch information.st_mode & S_IFMT {
        case S_IFLNK:
            throw ReviewStateStoreError.metadataDirectoryIsSymbolicLink
        case S_IFDIR:
            metadataPath = metadataDirectory.path
            metadataDevice = information.st_dev
            metadataInode = information.st_ino
        default:
            throw ReviewStateStoreError.metadataDirectoryIsNotDirectory
        }
    }

    public func load() throws -> PersistedReviewState {
        let directory = try openMetadataDirectory()
        defer { _ = Darwin.close(directory) }
        let state = try readState(from: directory)
        return PersistedReviewState(rule: state.rule, batch: state.batch)
    }

    public func save(rule: ReviewRule?, batch: ReviewBatch?) throws {
        let directory = try openMetadataDirectory()
        defer { _ = Darwin.close(directory) }
        _ = try readState(from: directory)
        try writeState(
            PersistedState(rule: rule, batch: batch),
            to: directory
        )
    }

    public func saveRule(_ rule: ReviewRule?) throws {
        let directory = try openMetadataDirectory()
        defer { _ = Darwin.close(directory) }
        var state = try readState(from: directory)
        state.rule = rule
        try writeState(state, to: directory)
    }

    public func saveBatch(_ batch: ReviewBatch?) throws {
        let directory = try openMetadataDirectory()
        defer { _ = Darwin.close(directory) }
        var state = try readState(from: directory)
        state.batch = batch
        try writeState(state, to: directory)
    }

    public func delete() throws {
        let directory = try openMetadataDirectory()
        defer { _ = Darwin.close(directory) }
        guard try stateFileIsPresent(in: directory) else { return }
        guard unlinkat(directory, Self.stateFileName, 0) == 0 else {
            if errno == ENOENT { return }
            throw ReviewStateStoreError.stateDeleteFailed
        }
        guard fsync(directory) == 0 else {
            throw ReviewStateStoreError.stateDeleteFailed
        }
    }
}

extension ReviewStateStore {
    private struct PersistedState: Codable {
        let schemaVersion: Int
        var rule: ReviewRule?
        var batch: ReviewBatch?

        init(rule: ReviewRule? = nil, batch: ReviewBatch? = nil) {
            schemaVersion = 1
            self.rule = rule
            self.batch = batch
        }

        private enum CodingKeys: String, CodingKey {
            case schemaVersion
            case rule
            case batch
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
            rule = try container.decodeIfPresent(ReviewRule.self, forKey: .rule)
            batch = try container.decodeIfPresent(ReviewBatch.self, forKey: .batch)
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(schemaVersion, forKey: .schemaVersion)
            try container.encode(rule, forKey: .rule)
            try container.encode(batch, forKey: .batch)
        }
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    private func openMetadataDirectory() throws -> Int32 {
        let descriptor = open(
            metadataPath,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        )
        guard descriptor >= 0 else {
            throw ReviewStateStoreError.unavailableMetadataDirectory
        }
        do {
            var information = stat()
            guard fstat(descriptor, &information) == 0 else {
                throw ReviewStateStoreError.unavailableMetadataDirectory
            }
            guard
                information.st_dev == metadataDevice,
                information.st_ino == metadataInode
            else {
                throw ReviewStateStoreError.metadataDirectoryChanged
            }
            return descriptor
        } catch {
            _ = Darwin.close(descriptor)
            throw error
        }
    }

    private func stateFileIsPresent(in directory: Int32) throws -> Bool {
        var information = stat()
        guard
            fstatat(
                directory,
                Self.stateFileName,
                &information,
                AT_SYMLINK_NOFOLLOW
            ) == 0
        else {
            if errno == ENOENT { return false }
            throw ReviewStateStoreError.stateDeleteFailed
        }
        guard information.st_mode & S_IFMT == S_IFREG else {
            throw ReviewStateStoreError.stateFileIsNotRegular
        }
        return true
    }

    private func readState(from directory: Int32) throws -> PersistedState {
        let descriptor = openat(
            directory,
            Self.stateFileName,
            O_RDONLY | O_NOFOLLOW | O_CLOEXEC
        )
        if descriptor < 0 {
            if errno == ENOENT { return PersistedState() }
            if errno == ELOOP {
                throw ReviewStateStoreError.stateFileIsNotRegular
            }
            throw ReviewStateStoreError.stateReadFailed
        }
        defer { _ = Darwin.close(descriptor) }

        var information = stat()
        guard fstat(descriptor, &information) == 0 else {
            throw ReviewStateStoreError.stateReadFailed
        }
        guard information.st_mode & S_IFMT == S_IFREG else {
            throw ReviewStateStoreError.stateFileIsNotRegular
        }
        guard information.st_size <= Self.maximumStateBytes else {
            throw ReviewStateStoreError.stateFileTooLarge
        }

        let data = try readData(from: descriptor)
        let decoder = JSONDecoder()
        let header: SchemaHeader
        do {
            header = try decoder.decode(SchemaHeader.self, from: data)
        } catch {
            throw ReviewStateStoreError.invalidState
        }
        guard header.schemaVersion == 1 else {
            throw ReviewStateStoreError.unsupportedSchemaVersion
        }
        do {
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            throw ReviewStateStoreError.invalidState
        }
    }

    private func readData(from descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else {
                throw ReviewStateStoreError.stateReadFailed
            }
            if count == 0 { return data }
            guard data.count + count <= Self.maximumStateBytes else {
                throw ReviewStateStoreError.stateFileTooLarge
            }
            data.append(buffer, count: count)
        }
    }

    private func writeState(_ state: PersistedState, to directory: Int32) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(state)
        } catch {
            throw ReviewStateStoreError.stateWriteFailed
        }

        let temporaryName = ".review-state-\(UUID().uuidString).tmp"
        let descriptor = openat(
            directory,
            temporaryName,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw ReviewStateStoreError.stateWriteFailed
        }

        var shouldRemoveTemporaryFile = true
        defer {
            _ = Darwin.close(descriptor)
            if shouldRemoveTemporaryFile {
                _ = unlinkat(directory, temporaryName, 0)
            }
        }

        try writeAll(data, to: descriptor)
        guard fsync(descriptor) == 0 else {
            throw ReviewStateStoreError.stateWriteFailed
        }
        guard
            renameat(
                directory,
                temporaryName,
                directory,
                Self.stateFileName
            ) == 0
        else {
            throw ReviewStateStoreError.stateWriteFailed
        }
        shouldRemoveTemporaryFile = false
        guard fsync(directory) == 0 else {
            throw ReviewStateStoreError.stateWriteFailed
        }
    }

    private func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(
                    descriptor,
                    bytes.baseAddress?.advanced(by: written),
                    bytes.count - written
                )
                if count < 0, errno == EINTR { continue }
                guard count > 0 else {
                    throw ReviewStateStoreError.stateWriteFailed
                }
                written += count
            }
        }
    }
}
