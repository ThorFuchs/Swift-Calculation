public enum ForecastMethod: Sendable, Equatable {
    /// The last observation. Always included as the benchmark.
    case naive
    /// The same slot one year earlier.
    case seasonalNaive
    /// Least-squares line over the observation index.
    case trend
    /// Least-squares line plus the centered mean deviation of each calendar slot.
    case seasonalTrend
    /// Simple exponential smoothing from the first observation.
    case smoothing(alpha: String)
    /// Holt's linear method. Starts at the second observation with the first difference.
    case holt(alpha: String, beta: String)

    public var id: String {
        switch self {
        case .naive: "naive"
        case .seasonalNaive: "seasonalNaive"
        case .trend: "trend"
        case .seasonalTrend: "seasonalTrend"
        case .smoothing: "smoothing"
        case .holt: "holt"
        }
    }

    func history(_ frequency: Frequency) -> Int {
        switch self {
        case .naive: 1
        case .seasonalNaive: frequency.rawValue
        case .trend, .holt: 3
        case .seasonalTrend: 2 * frequency.rawValue
        case .smoothing: 2
        }
    }

    var weights: [String] {
        switch self {
        case .smoothing(let alpha): [alpha]
        case .holt(let alpha, let beta): [alpha, beta]
        default: []
        }
    }
}

/// Point forecasts for consecutive periods, with errors on observations held back from the fit.
public struct Forecast: Sendable {
    public let column: InputReference
    public let periods: [Period]
    public let unit: String
    public let methods: [ForecastMethod]
    public let horizon: Int
    /// Number of final observations used only to measure errors.
    public let holdout: Int
    public let scale: Int

    public init(_ column: InputReference, periods: [Period], unit: String, methods: [ForecastMethod],
                horizon: Int, holdout: Int, scale: Int = 2) {
        self.column = column
        self.periods = periods
        self.unit = unit
        self.methods = methods.contains(.naive) ? methods : [.naive] + methods
        self.horizon = horizon
        self.holdout = holdout
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        // Reuse the calendar checks of the period analysis.
        _ = try PeriodSeries(column, periods: periods, unit: unit, window: 1, scale: scale).requirements()
        let frequency = periods[0].frequency
        guard methods.count <= 6, Set(methods.map(\.id)).count == methods.count, (1...12).contains(horizon),
              (0...12).contains(holdout) else { throw AnalysisError.invalidPlan }
        for method in methods {
            guard periods.count - holdout >= method.history(frequency) else { throw AnalysisError.domain }
            guard method != .seasonalNaive && method != .seasonalTrend || frequency != .annual else { throw AnalysisError.domain }
            for weight in method.weights {
                // Two decimals keep the exact recursion within the scalar limit for 64 observations.
                guard weight.utf8.count <= 4 else { throw AnalysisError.domain }
                let value = try ExactScalar(weight)
                guard !value.isNegative, !value.isZero, try ExactScalar("1").isAtLeast(value) else { throw AnalysisError.domain }
            }
        }
        var notes = ["period": frequency.unit, "first": periods[0].id, "last": periods[periods.count - 1].id,
                     "unit": unit, "horizon": String(horizon), "holdout": String(holdout),
                     "errors": "forecast minus actual, one fit before the held-back periods",
                     "interval": "none, point forecasts only"]
        for method in methods where !method.weights.isEmpty { notes[method.id] = method.weights.joined(separator: ",") }
        return try AnalysisPlan("forecast.v1", [column], methods.map(\.id), notes,
                                cells: periods.count, work: 12_000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let values = try run.read(snapshot, column, unit: unit, rows: periods.map(\.id))
        let size = periods[0].frequency.rawValue
        let origin = periods[0].year * size + periods[0].slot - 1
        func id(_ index: Int) -> String {
            let position = origin + index
            return Period(position / size, periods[0].frequency, slot: position % size + 1).id
        }
        for method in methods {
            let points = try project(run, values, method, horizon)
            for (step, point) in points.enumerated() {
                try run.emit("\(method.id).\(id(values.count + step))", point, unit)
            }
        }
        guard holdout > 0 else { return run.report }

        let training = Array(values.dropLast(holdout)), actual = Array(values.suffix(holdout))
        let count = try run.number(String(holdout)), hundred = try run.number("100")
        var errors: [(id: String, mean: Amount)] = []
        for method in methods {
            let differences = try zip(project(run, training, method, holdout), actual).map { try $0 - $1 }
            let sizes = try differences.map { try run.magnitude($0) }
            let mean = try run.sum(sizes) / count
            errors.append((method.id, mean))
            try run.emit("meanAbsoluteError." + method.id, mean, unit)
            try run.emit("bias." + method.id, run.sum(differences) / count, unit)
            let id = "meanAbsolutePercentageError." + method.id
            if let bad = actual.first(where: { $0.number.isZero || $0.number.isNegative }) {
                try run.emit(id, mean.including(actual), "%", undefined: bad.number.isZero ? .zeroBase : .negativeBase)
            } else {
                let relative = try zip(sizes, actual).map { try $0 / $1 }
                try run.emit(id, run.sum(relative) / count * hundred, "%")
            }
        }
        // Rank 1 has the smallest mean absolute error. Equal errors share a rank.
        for error in errors {
            var smaller = 0
            for other in errors where try (other.mean - error.mean).number.isNegative { smaller += 1 }
            try run.emit("rank." + error.id, run.number(String(smaller + 1)).including(errors.map(\.mean)), "1", scale: 0)
        }
        return run.report
    }

    private func project(_ run: AnalysisRun, _ y: [Amount], _ method: ForecastMethod, _ steps: Int) throws -> [Amount] {
        let n = y.count, size = periods[0].frequency.rawValue
        let ahead = 0..<steps
        switch method {
        case .naive:
            return ahead.map { _ in y[n - 1] }
        case .seasonalNaive:
            return ahead.map { y[n - size + $0 % size] }
        case .trend:
            let line = try fit(run, y)
            return try ahead.map { try line(n + $0) }
        case .seasonalTrend:
            let line = try fit(run, y)
            let deviations = try y.indices.map { try y[$0] - line($0) }
            let means = try (0..<size).map { slot in
                let group = stride(from: slot, to: n, by: size).map { deviations[$0] }
                return try run.sum(group) / run.number(String(group.count))
            }
            let center = try run.sum(means) / run.number(String(size))
            return try ahead.map { try line(n + $0) + means[(n + $0) % size] - center }
        case .smoothing(let alpha):
            let a = try run.number(alpha), rest = try run.number("1") - a
            let level = try y.dropFirst().reduce(y[0]) { try a * $1 + rest * $0 }
            return ahead.map { _ in level }
        case .holt(let alpha, let beta):
            let a = try run.number(alpha), b = try run.number(beta), one = try run.number("1")
            let restA = try one - a, restB = try one - b
            var level = y[1], slope = try y[1] - y[0]
            for value in y.dropFirst(2) {
                let next = try a * value + restA * (level + slope)
                slope = try b * (next - level) + restB * slope
                level = next
            }
            return try ahead.map { try level + run.number(String($0 + 1)) * slope }
        }
    }

    /// Mean plus slope times the centered index, doubled so that weights stay integral.
    private func fit(_ run: AnalysisRun, _ y: [Amount]) throws -> (Int) throws -> Amount {
        let end = y.count - 1
        let mean = try run.sum(y) / run.number(String(y.count))
        var numerator = try run.number("0"), denominator = 0
        for (i, value) in y.enumerated() {
            let weight = 2 * i - end
            denominator += weight * weight
            numerator = try numerator + run.number(String(weight)) * value
        }
        let slope = try numerator / run.number(String(denominator))
        return { index in try mean + slope * run.number(String(2 * index - end)) }
    }
}

extension AnalysisRun {
    func magnitude(_ amount: Amount) throws -> Amount {
        try amount.number.isNegative ? number("0") - amount : amount
    }
}
