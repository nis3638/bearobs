import Foundation

/// The content scope a daily review rule uses to pick candidate notes.
public enum ReviewContentScope: Equatable, Sendable, Codable {
    case all
    case includingTag(String)
    case excludingTag(String)
    case untagged

    private enum CodingKeys: String, CodingKey {
        case kind
        case tag
    }

    private enum Kind: String, Codable {
        case all
        case includingTag
        case excludingTag
        case untagged
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .all:
            self = .all
        case .includingTag:
            self = .includingTag(
                try container.decode(String.self, forKey: .tag)
            )
        case .excludingTag:
            self = .excludingTag(
                try container.decode(String.self, forKey: .tag)
            )
        case .untagged:
            self = .untagged
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all:
            try container.encode(Kind.all, forKey: .kind)
        case .includingTag(let tag):
            try container.encode(Kind.includingTag, forKey: .kind)
            try container.encode(tag, forKey: .tag)
        case .excludingTag(let tag):
            try container.encode(Kind.excludingTag, forKey: .kind)
            try container.encode(tag, forKey: .tag)
        case .untagged:
            try container.encode(Kind.untagged, forKey: .kind)
        }
    }

    var canonicalSeedToken: String {
        switch self {
        case .all:
            return "all"
        case .includingTag(let tag):
            return "including:\(tag)"
        case .excludingTag(let tag):
            return "excluding:\(tag)"
        case .untagged:
            return "untagged"
        }
    }
}

/// The modification-time window a daily review rule uses.
public enum ReviewTimeScope: String, Equatable, Sendable, Codable,
    CaseIterable
{
    case all
    case pastYear
    case pastSixMonths
    case pastThreeMonths
    case pastMonth

    /// Returns the inclusive lower bound for this scope, or `nil` for `.all`.
    public func cutoff(from now: Date, calendar: Calendar) -> Date? {
        switch self {
        case .all:
            return nil
        case .pastYear:
            return calendar.date(byAdding: .year, value: -1, to: now)
        case .pastSixMonths:
            return calendar.date(byAdding: .month, value: -6, to: now)
        case .pastThreeMonths:
            return calendar.date(byAdding: .month, value: -3, to: now)
        case .pastMonth:
            return calendar.date(byAdding: .month, value: -1, to: now)
        }
    }
}

/// A value object describing which notes a daily review draws.
public struct ReviewRule: Equatable, Sendable, Codable {
    public static let validDailyCounts: [Int] = [4, 8, 12, 16, 20, 24]
    public static let defaultDailyCount = 8

    public var contentScope: ReviewContentScope
    public var timeScope: ReviewTimeScope
    public var dailyCount: Int

    public init(
        contentScope: ReviewContentScope = .all,
        timeScope: ReviewTimeScope = .all,
        dailyCount: Int = ReviewRule.defaultDailyCount
    ) {
        self.contentScope = contentScope
        self.timeScope = timeScope
        self.dailyCount = dailyCount
    }

    /// A rule can be submitted only when its tag scope is non-blank and its
    /// daily count belongs to the supported set.
    public var isSubmittable: Bool {
        guard Self.validDailyCounts.contains(dailyCount) else {
            return false
        }
        switch contentScope {
        case .includingTag(let tag), .excludingTag(let tag):
            return !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .all, .untagged:
            return true
        }
    }

    private enum CodingKeys: String, CodingKey {
        case contentScope
        case timeScope
        case dailyCount
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let contentScope = try container.decode(
            ReviewContentScope.self,
            forKey: .contentScope
        )
        let timeScope = try container.decode(
            ReviewTimeScope.self,
            forKey: .timeScope
        )
        let dailyCount = try container.decode(Int.self, forKey: .dailyCount)
        guard Self.validDailyCounts.contains(dailyCount) else {
            throw DecodingError.dataCorruptedError(
                forKey: .dailyCount,
                in: container,
                debugDescription: "Unsupported dailyCount: \(dailyCount)"
            )
        }
        self.init(
            contentScope: contentScope,
            timeScope: timeScope,
            dailyCount: dailyCount
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(contentScope, forKey: .contentScope)
        try container.encode(timeScope, forKey: .timeScope)
        try container.encode(dailyCount, forKey: .dailyCount)
    }
}

/// A local calendar day expressed by year, month and day components.
public struct ReviewDay: Equatable, Hashable, Sendable, Codable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: Calendar) {
        let components = calendar.dateComponents(
            [.year, .month, .day],
            from: date
        )
        self.year = components.year ?? 0
        self.month = components.month ?? 0
        self.day = components.day ?? 0
    }

    public static func < (lhs: ReviewDay, rhs: ReviewDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    var canonicalToken: String {
        "\(year)-\(month)-\(day)"
    }
}
