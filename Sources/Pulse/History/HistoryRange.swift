import Foundation

/// Time window shown by the overview trend chart. Bucket sizes are chosen so a
/// range maps to a readable number of points on a 296 pt wide card.
enum HistoryRange: String, CaseIterable, Identifiable, Sendable {
    case minute
    case hour
    case day
    case week

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minute: return "1 分钟"
        case .hour: return "1 小时"
        case .day: return "24 小时"
        case .week: return "7 天"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .minute: return 60
        case .hour: return 3_600
        case .day: return 86_400
        case .week: return 604_800
        }
    }

    var bucketSeconds: TimeInterval {
        switch self {
        case .minute: return 1
        case .hour: return 30
        case .day: return 300
        case .week: return 1_800
        }
    }

    func startDate(now: Date = Date()) -> Date {
        now.addingTimeInterval(-seconds)
    }
}
