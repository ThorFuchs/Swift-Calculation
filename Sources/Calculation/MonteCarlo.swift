public enum Distribution: Sendable {
    case fixed(InputReference)
    case uniform(low: InputReference, high: InputReference)
    case triangular(low: InputReference, mode: InputReference, high: InputReference)
    /// Not truncated. A quantity with a wide spread can become negative.
    case normal(mean: InputReference, deviation: InputReference)

    var references: [InputReference] {
        switch self {
        case .fixed(let a): [a]
        case .uniform(let a, let b), .normal(let a, let b): [a, b]
        case .triangular(let a, let b, let c): [a, b, c]
        }
    }
    var label: String {
        switch self {
        case .fixed: "fixed"
        case .uniform: "uniform"
        case .triangular: "triangular"
        case .normal: "normal"
        }
    }
}

public struct SimulationInput: Sendable {
    public let name, unit: String
    public let distribution: Distribution
    public init(_ name: String, unit: String, _ distribution: Distribution) {
        self.name = name
        self.unit = unit
        self.distribution = distribution
    }
}

/// A product of inputs, added to or subtracted from the outcome.
public struct SimulationTerm: Sendable {
    public let factors: [String]
    public let subtracted: Bool
    public init(_ factors: [String], subtracted: Bool = false) {
        self.factors = factors
        self.subtracted = subtracted
    }
}

/// A seeded simulation of a sum of products with independent inputs.
/// Sampling uses IEEE binary64 with basic operations and square roots only, so equal requests give equal bits
/// on every platform. `expected` is computed separately with exact fractions.
public struct MonteCarlo: Sendable {
    public let inputs: [SimulationInput]
    public let terms: [SimulationTerm]
    /// Unit of the outcome. The caller vouches that every product has it.
    public let unit: String
    public let thresholds: [String]
    public let trials: Int
    public let seed: UInt64
    public let scale: Int

    public static let percentiles = [5, 10, 25, 50, 75, 90, 95]

    public init(_ inputs: [SimulationInput], terms: [SimulationTerm], unit: String, thresholds: [String] = [],
                trials: Int = 10_000, seed: UInt64, scale: Int = 2) {
        self.inputs = inputs
        self.terms = terms
        self.unit = unit
        self.thresholds = thresholds
        self.trials = trials
        self.seed = seed
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let names = inputs.map(\.name), references = inputs.flatMap(\.distribution.references)
        func valid(_ name: String) -> Bool {
            (1...32).contains(name.utf8.count) && name.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
        }
        guard (1...8).contains(names.count), Set(names).count == names.count, names.allSatisfy(valid),
              references.allSatisfy({ $0.row != nil }), Set(references).count == references.count,
              (inputs.map(\.unit) + [unit]).allSatisfy({ (1...128).contains($0.utf8.prefix(129).count) }),
              (1...8).contains(terms.count), Set(terms.flatMap(\.factors)) == Set(names),
              // A repeated factor would be a power, and the expected value no longer the product of the means.
              terms.allSatisfy({ !$0.factors.isEmpty && Set($0.factors).count == $0.factors.count }) else { throw AnalysisError.invalidPlan }
        guard thresholds.count <= 8, (1000...40_000).contains(trials) else { throw AnalysisError.workLimit }
        for text in thresholds { _ = try ExactScalar(text) }
        let model = terms.map { ($0.subtracted ? "- " : "+ ") + $0.factors.joined(separator: " × ") }.joined(separator: " ")
        return try AnalysisPlan("monteCarlo.v1", references, ["sample", "percentile", "probability", "pearson"],
                                ["model": model, "inputs": inputs.map { "\($0.name) \($0.distribution.label)" }.joined(separator: ", "),
                                 "dependence": "independent inputs", "trials": String(trials), "seed": String(seed), "generator": "SplitMix64",
                                 "arithmetic": "binary64 samples, exact expected value", "percentiles": "linear between order statistics",
                                 "thresholds": thresholds.joined(separator: ",")],
                                cells: references.count, work: trials + 1000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        var means: [String: Amount] = [:], samplers: [Sampler] = [], keys = SplitMix64(state: seed)
        for input in inputs {
            let given = try input.distribution.references.map { try run.read(snapshot, $0, unit: input.unit)[0] }
            let (sampler, mean) = try Sampler.make(input.distribution, given, run, seed: keys.next())
            samplers.append(sampler)
            means[input.name] = mean
        }
        // Independent inputs, each at most once per term: the mean of a product is the product of the means.
        var expected = try run.number("0")
        for term in terms {
            let product = try term.factors.reduce(run.number("1")) { try $0 * means[$1]! }
            expected = try term.subtracted ? expected - product : expected + product
        }
        try run.emit("expected", expected, unit)

        let (draws, outcomes) = try sample(&samplers, run)
        try summarize(draws, outcomes, run)
        return run.report
    }

    private func sample(_ samplers: inout [Sampler], _ run: AnalysisRun) throws -> (draws: [[Double]], outcomes: [Double]) {
        var draws = [[Double]](repeating: [], count: inputs.count)
        for index in samplers.indices {
            draws[index].reserveCapacity(trials)
            for _ in 0..<trials { draws[index].append(samplers[index].next()) }
        }
        var outcomes = [Double](repeating: 0, count: trials)
        for term in terms {
            var products = [Double](repeating: term.subtracted ? -1 : 1, count: trials)
            for index in inputs.indices where term.factors.contains(inputs[index].name) {
                for trial in 0..<trials { products[trial] *= draws[index][trial] }
            }
            for trial in 0..<trials { outcomes[trial] += products[trial] }
        }
        for _ in 0..<trials { _ = try run.charge() }
        return (draws, outcomes)
    }

    private func summarize(_ draws: [[Double]], _ outcomes: [Double], _ run: AnalysisRun) throws {
        let count = Double(trials)
        func mean(_ x: [Double]) -> Double { x.reduce(0, +) / count }
        func squares(_ x: [Double], _ center: Double) -> Double { x.reduce(0) { $0 + ($1 - center) * ($1 - center) } }
        let center = mean(outcomes), spread = squares(outcomes, center)
        let deviation = (spread / (count - 1)).squareRoot()
        try run.emitSimulated("mean", center, unit)
        try run.emitSimulated("standardDeviation", deviation, unit)
        try run.emitSimulated("standardError", deviation / count.squareRoot(), unit)
        let sorted = outcomes.sorted()
        try run.emitSimulated("minimum", sorted[0], unit)
        try run.emitSimulated("maximum", sorted[trials - 1], unit)
        for p in Self.percentiles {
            // Integer position in hundredths keeps the index free of rounding.
            let position = p * (trials - 1), index = position / 100, part = Double(position % 100) / 100
            let next = sorted[min(index + 1, trials - 1)]
            try run.emitSimulated("percentile.\(p)", sorted[index] + (next - sorted[index]) * part, unit)
        }
        for (index, text) in thresholds.enumerated() {
            guard let limit = Double(text) else { throw CalculationError.invalidDecimal }
            let share = Double(sorted.count { $0 < limit }) / count
            let error = (share * (1 - share) / count).squareRoot() * 100
            try run.emitSimulated("probabilityBelow.\(index)", share * 100, "%",
                                  notes: ["threshold": text, "standardError": try run.decimal(error, scale: 4) + " pp"])
        }
        for (input, values) in zip(inputs, draws) {
            if case .fixed = input.distribution { continue }
            let middle = mean(values), own = squares(values, middle)
            let shared = zip(values, outcomes).reduce(0) { $0 + ($1.0 - middle) * ($1.1 - center) }
            let product = (own * spread).squareRoot()
            try run.emitSimulated("correlation." + input.name, product > 0 ? shared / product : 0, "1",
                                  undefined: product > 0 ? nil : .zeroVariance)
        }
    }
}

/// SplitMix64 by Steele, Lea and Flood, written from its published definition.
struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 53 random bits in [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }
}

/// One stream per input, so another input does not shift the draws of the first.
private struct Sampler {
    enum Shape { case fixed, uniform, triangular, normal }
    let shape: Shape
    let a, b, c: Double
    var generator: SplitMix64

    static func make(_ distribution: Distribution, _ given: [Amount], _ run: AnalysisRun, seed: UInt64) throws -> (Self, Amount) {
        let x = try given.map { amount -> Double in
            guard let value = try Double(amount.number.display(scale: nil).0) else { throw CalculationError.invalidDecimal }
            return value
        }
        func make(_ shape: Shape, _ b: Double = 0, _ c: Double = 0) -> Self { .init(shape: shape, a: x[0], b: b, c: c, generator: .init(state: seed)) }
        func below(_ a: Amount, _ b: Amount) throws { guard try (b - a).number.isPositive else { throw AnalysisError.domain } }
        switch distribution {
        case .fixed: return (make(.fixed), given[0])
        case .uniform:
            try below(given[0], given[1])
            return (make(.uniform, x[1]), try (given[0] + given[1]) / run.number("2"))
        case .triangular:
            try below(given[0], given[2])
            guard try given[1].number.isAtLeast(given[0].number), try given[2].number.isAtLeast(given[1].number) else { throw AnalysisError.domain }
            return (make(.triangular, x[1], x[2]), try (given[0] + given[1] + given[2]) / run.number("3"))
        case .normal:
            guard given[1].number.isPositive else { throw AnalysisError.domain }
            return (make(.normal, x[1]), given[0].including([given[1]]))
        }
    }

    mutating func next() -> Double {
        switch shape {
        case .fixed: return a
        case .uniform: return a + (b - a) * generator.unit()
        case .triangular:
            let u = generator.unit(), width = c - a
            return u * width < b - a ? a + (u * width * (b - a)).squareRoot() : c - ((1 - u) * width * (c - b)).squareRoot()
        case .normal:
            // Marsaglia's polar method. The second value of each pair is not used.
            while true {
                let x = 2 * generator.unit() - 1, y = 2 * generator.unit() - 1, s = x * x + y * y
                if s > 0, s < 1 { return a + b * x * (-2 * naturalLogarithm(s) / s).squareRoot() }
            }
        }
    }
}

/// System logarithms differ in the last bit between platforms. This one uses basic operations only:
/// x = m · 2^e with 1 ≤ m < 2, ln m = 2 artanh((m − 1) / (m + 1)).
func naturalLogarithm(_ x: Double) -> Double {
    let t = (x.significand - 1) / (x.significand + 1), square = t * t
    var sum = 0.0
    for k in stride(from: 41, through: 1, by: -2) { sum = sum * square + 1 / Double(k) }
    return Double(x.exponent) * 0.693_147_180_559_945_3 + 2 * t * sum
}
