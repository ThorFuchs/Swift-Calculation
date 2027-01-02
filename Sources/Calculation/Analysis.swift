/// Plans describe structural work. Only the host can grant access to a snapshot.
public struct AnalysisPlan: Sendable, Encodable {
    public let method: String
    public let references: [InputReference]
    public let operations: [String]
    public let assumptions: [String: String]
    public let maxCells: Int
    public let maxOperations: Int
    public let scale: Int
    public let rounding = "halfEven"
    public let coordinates: [String]

    private enum CodingKeys: CodingKey {
        case method, operations, assumptions, maxCells, maxOperations, scale, rounding, coordinates
    }

    init(_ method: String, _ refs: [InputReference], _ operations: [String],
         _ assumptions: [String: String], cells: Int, work: Int, scale: Int) throws {
        guard (0...12).contains(scale) else { throw CalculationError.roundingPolicy }
        guard refs.count <= 128, (0...128).contains(cells), (0...50000).contains(work) else {
            throw AnalysisError.workLimit
        }
        for ref in refs {
            _ = try CalculationRequest(.reference(ref)).requirements()
        }
        self.method = method
        references = refs
        coordinates = refs.map { [$0.ref, $0.row ?? "*", $0.column].joined(separator: "/") }
        self.operations = operations
        self.assumptions = assumptions
        self.maxCells = cells
        self.maxOperations = work
        self.scale = scale
    }
}

public enum AnalysisError: String, Error, Sendable {
    case invalidPlan, workLimit, domain, incompatibleBasis
}

public enum UndefinedMetric: String, Sendable, Encodable {
    case zeroBase, negativeBase, unreachable, infinitelyMany, insufficientHistory, invalidEndpoints, insufficientSample, zeroVariance
}

public struct Metric: Sendable, Encodable {
    public let id: String
    public let method: String
    public let value: String?
    public let undefined: UndefinedMetric?
    public let unit: String
    public let scale: Int
    public let precision: CalculationPrecision?
    public let inputs: [String]
    public let cells: Int
    public let operations: Int
    public let assumptions: [String: String]
}

public struct AnalysisReport: Sendable, Encodable {
    public let plan: AnalysisPlan
    public let results: [Metric]
    public let inputUnits: [String: String]
    public let cells: Int
    public let operations: Int

    public subscript(_ id: String) -> Metric? { results.first { $0.id == id } }

    public func affected(by coordinate: String) -> [String] {
        results.filter { $0.inputs.contains(coordinate) }.map(\.id)
    }
}

// One short-lived ledger per evaluation. Shared steps count once in the report
// and once in each dependent result, even if a partial is used more than once.
final class AnalysisRun {
    let plan: AnalysisPlan
    private(set) var keys: [String] = []
    private var units: [String: String] = [:]
    private(set) var steps = 0
    private var results: [Metric] = []

    private let captureBridge: Bool
    private(set) var bridgeResults: [BridgeMetric] = []

    init(_ plan: AnalysisPlan, captureBridge: Bool = false) {
        self.plan = plan
        self.captureBridge = captureBridge
    }

    func charge() throws -> Int {
        guard steps < plan.maxOperations else { throw AnalysisError.workLimit }
        steps += 1
        return steps
    }

    func number(_ text: String) throws -> Amount {
        try Amount(run: self, number: ExactScalar(text))
    }

    func read(_ snapshot: CalculationSnapshot, _ ref: InputReference, unit: String,
              rows: [String]? = nil) throws -> [Amount] {
        let column = try snapshot.selection(ref)
        guard (1...128).contains(column.unit.utf8.prefix(129).count) else { throw CalculationError.invalidUnit }
        guard column.unit == unit else { throw CalculationError.unitMismatch }
        if let rows, rows != column.rows.map(\.id) { throw CalculationError.alignment }
        guard column.rows.count <= plan.maxCells - keys.count else { throw AnalysisError.workLimit }
        return try column.rows.map { row in
            guard let text = row.decimal else { throw CalculationError.missingValue }
            let key = [ref.ref, row.id, ref.column].joined(separator: "/")
            units[key] = unit
            keys.append(key)
            return try Amount(run: self, number: ExactScalar(text), reads: [keys.count - 1])
        }
    }

    func sum(_ values: [Amount]) throws -> Amount {
        try values.reduce(number("0")) { try $0 + $1 }
    }

    func emit(_ id: String, _ amount: Amount, _ unit: String, scale: Int? = nil,
              undefined: UndefinedMetric? = nil, notes: [String: String] = [:]) throws {
        let places = scale ?? plan.scale
        let formatted = try undefined == nil ? amount.number.display(scale: places) : nil
        var seen = Set<String>()
        let inputs = amount.reads.sorted().map { keys[$0] }.filter { seen.insert($0).inserted }
        let metric = Metric(id: id, method: plan.method, value: formatted?.0, undefined: undefined,
                              unit: unit, scale: places, precision: formatted?.1, inputs: inputs,
                              cells: amount.reads.count, operations: amount.steps.count, assumptions: notes)
        results.append(metric)
        if captureBridge { bridgeResults.append(BridgeMetric(metric, number: amount.number)) }
    }

    /// A sampled value. It depends on every cell and is never marked exact.
    func emitSimulated(_ id: String, _ value: Double, _ unit: String, undefined: UndefinedMetric? = nil, notes: [String: String] = [:]) throws {
        results.append(Metric(id: id, method: plan.method, value: try undefined == nil ? decimal(value, scale: plan.scale) : nil, undefined: undefined,
                              unit: unit, scale: plan.scale, precision: undefined == nil ? .rounded : nil, inputs: keys, cells: keys.count,
                              operations: steps, assumptions: notes.merging(["basis": "simulated"]) { a, _ in a }))
    }

    /// Fixed-point text, half to even. Refuses values beyond 18 digits instead of printing noise.
    func decimal(_ value: Double, scale: Int) throws -> String {
        let scaled = (value * Double((0..<scale).reduce(1) { power, _ in power * 10 })).rounded(.toNearestOrEven)
        guard scaled.isFinite, abs(scaled) < 1e18 else { throw CalculationError.numericLimit }
        let whole = Int64(scaled), digits = String(whole.magnitude)
        guard scale > 0 else { return String(whole) }
        let text = String(repeating: "0", count: max(0, scale + 1 - digits.count)) + digits
        return (whole < 0 ? "-" : "") + text.dropLast(scale) + "." + text.suffix(scale)
    }

    func growth(_ id: String, _ current: Amount, _ base: Amount) throws {
        let delta = try current - base
        if base.number.isZero || base.number.isNegative {
            try emit(id, delta, "%", undefined: base.number.isZero ? .zeroBase : .negativeBase)
        } else {
            try emit(id, delta / base * number("100"), "%")
        }
    }

    var report: AnalysisReport {
        AnalysisReport(plan: plan, results: results, inputUnits: units, cells: keys.count, operations: steps)
    }
}

struct Amount {
    let run: AnalysisRun
    let number: ExactScalar
    var reads: Set<Int> = []
    var steps: Set<Int> = []

    func including(_ others: [Self]) -> Self {
        var result = self
        for other in others {
            result.reads.formUnion(other.reads)
            result.steps.formUnion(other.steps)
        }
        return result
    }

    private func combining(_ rhs: Self, _ value: ExactScalar) throws -> Self {
        var result = Self(run: run, number: value, reads: reads.union(rhs.reads), steps: steps.union(rhs.steps))
        result.steps.insert(try run.charge())
        return result
    }

    static func + (a: Self, b: Self) throws -> Self { try a.combining(b, a.number.adding(b.number)) }
    static func - (a: Self, b: Self) throws -> Self { try a.combining(b, a.number.adding(b.number, subtract: true)) }
    static func * (a: Self, b: Self) throws -> Self { try a.combining(b, a.number.multiplied(by: b.number)) }
    static func / (a: Self, b: Self) throws -> Self { try a.combining(b, a.number.divided(by: b.number)) }
}
