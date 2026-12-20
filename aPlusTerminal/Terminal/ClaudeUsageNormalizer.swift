import Foundation

enum ClaudeUsageNormalizer {
    // Allow room for optional status line fields while bounding the work done by JSONDecoder.
    private static let maximumPayloadBytes = 64 * 1024

    static func sample(from data: Data, observedAt: Date) -> ClaudeUsageSample? {
        guard data.count <= maximumPayloadBytes,
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }

        let sample = ClaudeUsageSample(
            observedAt: observedAt,
            fiveHour: payload.fiveHour,
            sevenDay: payload.sevenDay,
            contextUsedPercentage: payload.contextUsedPercentage,
            modelDisplayName: payload.modelDisplayName,
            totalCostUSD: payload.totalCostUSD
        )
        return sample.presentation(at: observedAt) == nil ? nil : sample
    }

    private struct Payload: Decodable {
        private enum Key: String, CodingKey {
            case rateLimits = "rate_limits"
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case usedPercentage = "used_percentage"
            case resetsAt = "resets_at"
            case contextWindow = "context_window"
            case model
            case displayName = "display_name"
            case cost
            case totalCostUSD = "total_cost_usd"
        }

        let fiveHour: ClaudeUsageSample.Limit?
        let sevenDay: ClaudeUsageSample.Limit?
        let contextUsedPercentage: Double?
        let modelDisplayName: String?
        let totalCostUSD: Double?

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Key.self)
            let rateLimits = try? root.nestedContainer(keyedBy: Key.self, forKey: .rateLimits)
            fiveHour = Self.limit(try? rateLimits?.nestedContainer(keyedBy: Key.self, forKey: .fiveHour))
            sevenDay = Self.limit(try? rateLimits?.nestedContainer(keyedBy: Key.self, forKey: .sevenDay))

            let context = try? root.nestedContainer(keyedBy: Key.self, forKey: .contextWindow)
            contextUsedPercentage = try? context?.decode(Double.self, forKey: .usedPercentage)

            let model = try? root.nestedContainer(keyedBy: Key.self, forKey: .model)
            modelDisplayName = try? model?.decode(String.self, forKey: .displayName)

            let cost = try? root.nestedContainer(keyedBy: Key.self, forKey: .cost)
            totalCostUSD = try? cost?.decode(Double.self, forKey: .totalCostUSD)
        }

        private static func limit(_ window: KeyedDecodingContainer<Key>?) -> ClaudeUsageSample.Limit? {
            guard let window,
                  let percentage = try? window.decode(Double.self, forKey: .usedPercentage) else { return nil }
            guard window.contains(.resetsAt) else { return .init(usedPercentage: percentage) }

            // Cap epoch seconds before creating a date, excluding current millisecond timestamps.
            guard let seconds = try? window.decode(Double.self, forKey: .resetsAt),
                  (0...Date.distantFuture.timeIntervalSince1970).contains(seconds) else { return nil }
            return .init(usedPercentage: percentage, resetsAt: Date(timeIntervalSince1970: seconds))
        }
    }
}
