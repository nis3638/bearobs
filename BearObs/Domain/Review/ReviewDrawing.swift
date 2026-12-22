import CryptoKit
import Foundation

/// Pure, deterministic review drawing logic with no I/O.
public enum ReviewDrawing {
    /// Computes a cross-process stable seed from the vault, local day and rule.
    ///
    /// Uses SHA-256 over a canonical UTF-8 description so the result does not
    /// depend on `Swift.Hasher` randomization between process launches.
    public static func seed(
        vaultID: UUID,
        day: ReviewDay,
        rule: ReviewRule
    ) -> UInt64 {
        let canonical = [
            "vault=\(vaultID.uuidString.lowercased())",
            "day=\(day.canonicalToken)",
            "content=\(rule.contentScope.canonicalSeedToken)",
            "time=\(rule.timeScope.rawValue)",
            "count=\(rule.dailyCount)",
        ].joined(separator: "|")
        let digest = SHA256.hash(data: Data(canonical.utf8))
        var value: UInt64 = 0
        for byte in digest.prefix(8) {
            value = (value << 8) | UInt64(byte)
        }
        return value
    }

    /// Counts how many candidates satisfy readability, time window and content
    /// scope before `dailyCount` truncation is applied.
    public static func matchingCount(
        candidates: [ReviewCandidate],
        rule: ReviewRule,
        now: Date,
        calendar: Calendar
    ) -> Int {
        filteredCandidates(
            candidates: candidates,
            rule: rule,
            now: now,
            calendar: calendar
        ).count
    }

    /// Filters candidates by readability, time window and content scope, then
    /// applies a deterministic shuffle driven by `seed` and returns at most
    /// `rule.dailyCount` paths.
    public static func draw(
        candidates: [ReviewCandidate],
        rule: ReviewRule,
        now: Date,
        calendar: Calendar,
        seed: UInt64
    ) -> [VaultPath] {
        let filtered = filteredCandidates(
            candidates: candidates,
            rule: rule,
            now: now,
            calendar: calendar
        )

        var shuffled = filtered.sorted { $0.path < $1.path }
        var generator = SplitMix64(seed: seed)
        if shuffled.count > 1 {
            for index in stride(
                from: shuffled.count - 1,
                through: 1,
                by: -1
            ) {
                let swapIndex = Int(generator.next() % UInt64(index + 1))
                shuffled.swapAt(index, swapIndex)
            }
        }

        let count = min(max(rule.dailyCount, 0), shuffled.count)
        return shuffled.prefix(count).map(\.path)
    }

    private static func filteredCandidates(
        candidates: [ReviewCandidate],
        rule: ReviewRule,
        now: Date,
        calendar: Calendar
    ) -> [ReviewCandidate] {
        let cutoff = rule.timeScope.cutoff(from: now, calendar: calendar)
        return candidates.filter { candidate in
            guard candidate.isReadable else {
                return false
            }
            if let cutoff, candidate.modifiedAt < cutoff {
                return false
            }
            return matches(candidate: candidate, scope: rule.contentScope)
        }
    }

    private static func matches(
        candidate: ReviewCandidate,
        scope: ReviewContentScope
    ) -> Bool {
        switch scope {
        case .all:
            return true
        case .includingTag(let tag):
            return candidate.normalizedTags.contains(tag)
        case .excludingTag(let tag):
            return !candidate.normalizedTags.contains(tag)
        case .untagged:
            return candidate.normalizedTags.isEmpty
        }
    }
}

/// SplitMix64 pseudo-random generator used for deterministic shuffling.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
