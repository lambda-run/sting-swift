import Foundation
import StingProtocol

public struct ModelDescriptor: Equatable, Sendable {
    public let id: String
    public let efforts: [ReasoningEffort]
    public let speeds: [InferenceSpeed]
    public let releasedAt: Date?
    public init(
        id: String, efforts: [ReasoningEffort] = [], speeds: [InferenceSpeed] = [],
        releasedAt: Date? = nil
    ) {
        self.id = id
        self.efforts = efforts
        self.speeds = speeds
        self.releasedAt = releasedAt
    }
    public func validated(_ options: InferenceOptions) -> InferenceOptions {
        InferenceOptions(
            effort: options.effort.flatMap { efforts.contains($0) ? $0 : nil },
            speed: options.speed.flatMap { speeds.contains($0) ? $0 : nil })
    }
    /// Only known official models get a documented fallback. Unknown proxies stay capability-free.
    public static func documented(id: String, endpoint: ProxyEndpoint) -> Self {
        let official = URL(string: endpoint.baseURL)?.host == "api.openai.com"
        let family = ["gpt-6.1-sol", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-6.1-terra"]
        guard official, endpoint.style != .anthropic,
            family.contains(where: { id == $0 || id.hasPrefix($0 + "-") })
        else { return .init(id: id) }
        let ultrafast = ["gpt-6.1-sol", "gpt-6-astra"].contains {
            id == $0 || id.hasPrefix($0 + "-")
        }
        return .init(
            id: id, efforts: [.low, .medium, .high],
            speeds: ultrafast ? [.standard, .fast, .ultrafast] : [.standard, .fast])
    }
    public static func decodeCatalog(_ data: Data, endpoint: ProxyEndpoint) throws -> [Self] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let values = (root[ModelField.models.rawValue] ?? root[ModelField.data.rawValue])
                as? [[String: Any]]
        else { throw WorkspaceError.missingModelList }
        let models: [Self] = values.compactMap { item in
            if let visibility = item[ModelField.visibility.rawValue] as? String,
                visibility != "list"
            {
                return nil
            }
            guard
                let id = ((item[ModelField.slug.rawValue] ?? item[ModelField.id.rawValue]) as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty
            else { return nil }
            let fallback = documented(id: id, endpoint: endpoint)
            let releasedAt = timestamp(
                item[ModelField.releasedAt.rawValue] ?? item[ModelField.releaseDate.rawValue]
                    ?? item[ModelField.createdAt.rawValue] ?? item[ModelField.created.rawValue])
            guard endpoint.style != .anthropic else { return Self(id: id, releasedAt: releasedAt) }
            let levels =
                item[ModelField.supportedReasoningLevels.rawValue] as? [String]
                ?? (item[ModelField.supportedReasoningLevels.rawValue] as? [[String: Any]])?
                .compactMap { $0[ModelField.effort.rawValue] as? String }
            let tiers = item[ModelField.supportedServiceTiers.rawValue] as? [String]
            return Self(
                id: id,
                efforts: levels.map { $0.compactMap(ReasoningEffort.init(rawValue:)) }
                    ?? fallback.efforts,
                speeds: tiers.map { tiers in
                    var speeds: [InferenceSpeed] = []
                    for tier in tiers {
                        let speed: InferenceSpeed? =
                            tier == "default"
                            ? .standard
                            : (tier == "priority" ? .fast : InferenceSpeed(rawValue: tier))
                        if let speed, !speeds.contains(speed) { speeds.append(speed) }
                    }
                    return speeds
                } ?? fallback.speeds, releasedAt: releasedAt)
        }
        var seen = Set<String>()
        return newestFirst(models).filter { seen.insert($0.id).inserted }
    }
    /// Dates come from the provider. Version order is a fallback, not an invented release date.
    public static func newestFirst(_ models: [Self]) -> [Self] {
        models.enumerated().sorted { a, b in
            if a.element.releasedAt != b.element.releasedAt {
                if let left = a.element.releasedAt, let right = b.element.releasedAt {
                    return left > right
                }
                return a.element.releasedAt != nil
            }
            let left = version(a.element.id), right = version(b.element.id)
            if left != right {
                if left.isEmpty || right.isEmpty { return !left.isEmpty }
                for i in 0..<max(left.count, right.count) {
                    let l = i < left.count ? left[i] : 0, r = i < right.count ? right[i] : 0
                    if l != r { return l > r }
                }
            }
            return a.offset < b.offset
        }.map(\.element)
    }
    private static func version(_ id: String) -> [Int] {
        guard let token = id.split(separator: "-").dropFirst().first, token.first?.isNumber == true
        else { return [] }
        return token.split(separator: ".").compactMap { Int($0) }
    }
    private static func timestamp(_ value: Any?) -> Date? {
        if let number = value as? NSNumber, number.doubleValue.isFinite, number.doubleValue > 0 {
            let seconds = number.doubleValue
            return Date(timeIntervalSince1970: seconds > 100_000_000_000 ? seconds / 1000 : seconds)
        }
        guard let text = value as? String else { return nil }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withFullDate]
        return iso.date(from: text)
    }

}
