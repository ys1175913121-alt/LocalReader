import Foundation

struct NaturalPathSort: SortComparator {
    var order: SortOrder = .forward

    func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: "/", omittingEmptySubsequences: false)
        let right = rhs.split(separator: "/", omittingEmptySubsequences: false)

        for (leftSegment, rightSegment) in zip(left, right) {
            let result = String(leftSegment).compare(
                String(rightSegment),
                options: [.numeric, .caseInsensitive, .diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            if result != .orderedSame {
                return order == .forward ? result : result.reversed
            }
        }

        let result: ComparisonResult
        if left.count == right.count {
            result = .orderedSame
        } else {
            result = left.count < right.count ? .orderedAscending : .orderedDescending
        }
        return order == .forward ? result : result.reversed
    }
}

private extension ComparisonResult {
    var reversed: ComparisonResult {
        switch self {
        case .orderedAscending:
            .orderedDescending
        case .orderedDescending:
            .orderedAscending
        case .orderedSame:
            .orderedSame
        }
    }
}
