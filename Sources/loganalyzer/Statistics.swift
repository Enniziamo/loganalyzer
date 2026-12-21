import Foundation

// MARK: - Descriptive statistics

/// Robust and classical summaries of a numeric series. MAD (median absolute
/// deviation) is used by detectors because a single huge event must not
/// inflate the baseline it is being compared against.
struct DescriptiveStats: Sendable {
    let count: Int
    let min: Double
    let max: Double
    let mean: Double
    let median: Double
    let standardDeviation: Double
    let variance: Double
    let medianAbsoluteDeviation: Double
    /// Sorted copy used for percentiles; internal so the concise memberwise
    /// initializer remains available to the `Array.statistics` extension.
    let sortedValues: [Double]

    /// MAD rescaled to be comparable with a normal standard deviation.
    var scaledMAD: Double { medianAbsoluteDeviation * 1.4826 }

    /// Linear-interpolated percentile, e.g. `stats.percentile(0.95)`.
    func percentile(_ fraction: Double) -> Double {
        quantile(sortedValues, fraction)
    }
}

extension Array where Element == Double {
    var statistics: DescriptiveStats {
        guard !isEmpty else {
            return DescriptiveStats(
                count: 0, min: 0, max: 0, mean: 0, median: 0,
                standardDeviation: 0, variance: 0, medianAbsoluteDeviation: 0,
                sortedValues: []
            )
        }

        let sorted = self.sorted()
        let total = reduce(0, +)
        let average = total / Double(count)
        let sumOfSquares = reduce(0) { $0 + ($1 - average) * ($1 - average) }
        let variance = count > 1 ? sumOfSquares / Double(count - 1) : 0
        let middle = quantile(sorted, 0.5)
        let deviations = sorted.map { abs($0 - middle) }

        return DescriptiveStats(
            count: count,
            min: sorted.first ?? 0,
            max: sorted.last ?? 0,
            mean: average,
            median: middle,
            standardDeviation: sqrt(variance),
            variance: variance,
            medianAbsoluteDeviation: quantile(deviations.sorted(), 0.5),
            sortedValues: sorted
        )
    }
}

private func quantile(_ sorted: [Double], _ fraction: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let position = (Double(sorted.count) - 1) * min(max(fraction, 0), 1)
    let lower = Int(floor(position))
    let upper = Int(ceil(position))
    guard lower != upper else { return sorted[lower] }
    let weight = position - Double(lower)
    return sorted[lower] * (1 - weight) + sorted[upper] * weight
}

// MARK: - Time series

/// A fixed-width window of activity. Buckets with no timestamps never
/// appear, so detectors can skip time-based checks when data has no clock.
struct TimeBucket: Sendable, Equatable {
    let start: Date
    var count: Int
    var levelCounts: [LogLevel: Int]

    var errorCount: Int {
        (levelCounts[.error] ?? 0) + (levelCounts[.fatal] ?? 0)
    }

    var errorRate: Double {
        count == 0 ? 0 : Double(errorCount) / Double(count)
    }
}

func makeBuckets(entries: [LogEntry], size: TimeInterval) -> [TimeBucket] {
    guard size > 0 else { return [] }
    var buckets: [TimeInterval: TimeBucket] = [:]

    for entry in entries {
        guard let timestamp = entry.timestamp else { continue }
        let start = floor(timestamp.timeIntervalSince1970 / size) * size
        var bucket = buckets[start] ?? TimeBucket(
            start: Date(timeIntervalSince1970: start),
            count: 0,
            levelCounts: [:]
        )
        bucket.count += 1
        bucket.levelCounts[entry.level, default: 0] += 1
        buckets[start] = bucket
    }

    return buckets.values.sorted { $0.start < $1.start }
}

func interArrivals(in entries: [LogEntry]) -> [TimeInterval] {
    let times = entries.compactMap(\.timestamp).sorted()
    return zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
}
