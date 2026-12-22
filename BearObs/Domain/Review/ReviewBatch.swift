import Foundation

/// The ordered review paths drawn for one vault on one local calendar day.
public struct ReviewBatch: Equatable, Sendable, Codable {
    public var vaultID: UUID
    public var day: ReviewDay
    public var ruleSnapshot: ReviewRule
    public var orderedPaths: [VaultPath]

    public init(
        vaultID: UUID,
        day: ReviewDay,
        ruleSnapshot: ReviewRule,
        orderedPaths: [VaultPath]
    ) {
        self.vaultID = vaultID
        self.day = day
        self.ruleSnapshot = ruleSnapshot
        self.orderedPaths = orderedPaths
    }
}

/// The read-only projection of an indexed note used by review drawing.
public struct ReviewCandidate: Equatable, Sendable {
    public var path: VaultPath
    public var modifiedAt: Date
    public var normalizedTags: Set<String>
    public var isReadable: Bool

    public init(
        path: VaultPath,
        modifiedAt: Date,
        normalizedTags: Set<String>,
        isReadable: Bool
    ) {
        self.path = path
        self.modifiedAt = modifiedAt
        self.normalizedTags = normalizedTags
        self.isReadable = isReadable
    }
}
