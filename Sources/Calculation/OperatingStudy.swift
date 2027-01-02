/// A revision names one complete population snapshot. Dates use Gregorian YYYYMMDD.
public struct OperatingPeriod: Sendable, Equatable, Encodable {
    public let revision, scope: String
    public let start, days: Int

    public init(_ revision: String, scope: String, start: Int, days: Int) {
        self.revision = revision
        self.scope = scope
        self.start = start
        self.days = days
    }

    func ordinal() throws -> Int {
        guard CalculationRequest.validIdentifier(scope), CalculationRequest.validIdentifier(revision),
              (10000101...99991231).contains(start), (1...366).contains(days) else { throw AnalysisError.invalidPlan }
        let y = start / 10000, m = start / 100 % 100, d = start % 100
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31,30,31,30,31,31,30,31,30,31]
        guard (1...12).contains(m), (1...lengths[m-1]).contains(d) else { throw AnalysisError.invalidPlan }
        let n = y - 1
        return n * 365 + n / 4 - n / 100 + n / 400 + lengths.prefix(m-1).reduce(0,+) + d
    }
}

public enum OperatingMethod: Sendable {
    case profit

    case workingCapital(OperatingSource, purchases: Bool)

    case cashFlow(OperatingSource)

    case collectionTarget(OperatingSource, minimum: String, lower: Int, upper: Int)

    case assortment(oldIDs: [String], newIDs: [String], complete: Bool)

    case rateMix(oldMeaning: String, newMeaning: String)

    func specification() throws -> StudySpec {
        switch self {
        case .workingCapital(let source, let purchases):
            let flows = source == .products ? ["revenue","variable"] : ["creditSales","cogs"]
            let roles = flows + (purchases ? ["purchases"] : []) + balanceRoles
            return StudySpec("workingCapital", roles, roles, columns: source == .products ? Set(flows) : [],
                             work: 256, notes: ["flows":source.rawValue, "basis":"closing balances",
                                "purchases":purchases ? "credit" : "unavailable",
                                "order":"activity,days", "sign":"receivables + inventory - payables",
                                "sales":"all revenue on credit for products", "cost":"variable equals COGS for products"])
        case .cashFlow(let source):
            return cashSpecification(source)
        case .collectionTarget(let source, let minimum, let lower, let upper):
            guard (0...366).contains(lower), (lower...366).contains(upper) else { throw AnalysisError.invalidPlan }
            _ = try ExactScalar(minimum)
            return targetSpecification(source,minimum,lower,upper)
        case .assortment(let old, let new, let complete):
            guard old.count <= 16, new.count <= 16 else { throw AnalysisError.workLimit }
            guard complete, !old.isEmpty, !new.isEmpty,
                  (old + new).allSatisfy(CalculationRequest.validIdentifier),
                  Set(old).count == old.count, Set(new).count == new.count else { throw AnalysisError.invalidPlan }
            let roles = ["units","revenue"]
            return StudySpec("assortment", roles, roles, columns:Set(roles),
                             notes:["coverage":"complete", "order":"volume,mix,price,entry,exit",
                                    "oldIDs":old.joined(separator:","), "newIDs":new.joined(separator:","),
                                    "price":"nonnegative revenue / positive comparable units on matched rows"])
        case .rateMix(let old, let new):
            guard CalculationRequest.validIdentifier(old), CalculationRequest.validIdentifier(new), old == new
            else { throw AnalysisError.incompatibleBasis }
            let roles = ["successes","eligible"]
            return StudySpec("rateMix", roles, roles, columns:Set(roles), counts:Set(roles),
                             notes:["meaning":old,"population":"same ordered groups, positive eligible counts",
                                    "order":"mix,within", "rate":"100 * successes / eligible",
                                    "comparison":"descriptive, strict reversal on unrounded rates"])
        case .profit:
            let roles = ["units","revenue","variable","fixed"]
            return StudySpec("profit", roles, roles, columns: ["units","revenue","variable"],
                             notes: ["costs":"total variable by product, fixed once per period",
                                     "order":"volume,mix,price,variableCost,fixedCost",
                                     "margin":"percent of same-period revenue",
                                     "population":"matched comparable units"])
        }
    }
}

public struct OperatingPlan: Sendable, Encodable {
    public let tool: String
    public let old, new: OperatingPeriod
    public let analysis: AnalysisPlan
    /// Parallel to analysis.references, including repeated units.
    public let units: [String]
    public let editable: [InputReference]
    public let editCoordinates: [String]
    public let maxRows: Int

    private enum CodingKeys: CodingKey { case tool, old, new, analysis, units, editCoordinates, maxRows }
}

public struct OperatingReport: Sendable, Encodable {
    public let version = "operating-v1"
    public let plan: OperatingPlan
    public let results: [BridgeMetric]
    public let cells, operations: Int
    public let status: [String:String]

    public subscript(_ id: String) -> BridgeMetric? { results.first { $0.display.id == id } }

    public func affected(by coordinate: String) -> [String] {
        results.filter { $0.display.inputs.contains(coordinate) }.map { $0.display.id }
    }
}

public struct OperatingStudy: Sendable {
    public let old, new: OperatingPeriod
    public let method: OperatingMethod
    public let currency: String
    public let scale: Int

    public init(_ method: OperatingMethod, old: OperatingPeriod, new: OperatingPeriod, currency: String, scale: Int = 2) {
        self.method = method
        self.old = old
        self.new = new
        self.currency = currency
        self.scale = scale
    }

    public func requirements() throws -> OperatingPlan {
        // Balances and flows need adjoining periods. Rates can come from observations years apart.
        let gap = try new.ordinal() - old.ordinal() - old.days
        var mayLeaveGap = false
        if case .rateMix = method { mayLeaveGap = true }
        guard gap == 0 || gap > 0 && mayLeaveGap, old.scope == new.scope, old.revision != new.revision,
              currency.utf8.prefix(4).count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) })
        else { throw AnalysisError.incompatibleBasis }
        let spec = try method.specification()
        var refs = [InputReference](), units = [String](), cells = 0
        for (period, roles) in [(old, spec.old), (new, spec.new)] {
            for role in roles {
                let column = spec.columns.contains(role)
                refs.append(.init(ref: period.revision, column: role, row: column ? nil : "total"))
                units.append(spec.counts.contains(role) ? "1" : currency)
                cells += column ? spec.rows : 1
            }
        }
        let edits = refs.filter { $0.ref == new.revision && spec.edit == $0.column }
        var notes = spec.notes
        notes["currency"] = currency
        let plan = try AnalysisPlan(spec.name + ".v1", refs, spec.operations, notes,
                                    cells: cells, work: spec.work, scale: scale)
        return OperatingPlan(tool: spec.name, old: old, new: new, analysis: plan, units: units, editable: edits,
                             editCoordinates: edits.map { [$0.ref,$0.row ?? "*",$0.column].joined(separator: "/") },
                             maxRows: spec.rows)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> OperatingReport {
        let book = try OperatingBook(requirements(), currency: currency, snapshot: snapshot)
        switch method {
        case .workingCapital(let source, let purchases): try book.capital(source, purchases)
        case .cashFlow(let source): _ = try book.cash(source)
        case .collectionTarget(let source, let minimum, let lower, let upper):
            try book.target(source,minimum,lower,upper)
        case .assortment(let old, let new, _): try book.assortment(old,new)
        case .rateMix: try book.rateMix()
        case .profit: try book.profit()
        }
        return book.report
    }
}

struct StudySpec {
    let name: String
    let old, new: [String]
    let columns, counts: Set<String>
    let rows, work: Int
    let notes: [String:String]
    let edit: String?
    let operations: [String]

    init(_ name: String, _ old: [String], _ new: [String], columns: Set<String> = [],
         counts: Set<String> = ["units"], rows: Int = 16, work: Int = 768,
         notes: [String:String], edit: String? = nil,
         operations: [String] = ["sum","multiply","divide","subtract","add","reconcile"]) {
        self.name = name
        self.old = old
        self.new = new
        self.columns = columns
        self.counts = counts
        self.rows = columns.isEmpty ? 1 : rows
        self.work = work
        self.notes = notes
        self.edit = edit
        self.operations = operations
    }
}

/// One bounded ledger. No intermediate metric is read back from its display.
final class OperatingBook {
    let plan: OperatingPlan
    let currency: String
    let run: AnalysisRun
    let zero: Amount
    var status = [String:String]()
    private var values = [InputReference:[Amount]]()
    private(set) var rowIDs = [InputReference:[String]]()

    init(_ plan: OperatingPlan, currency: String, snapshot: CalculationSnapshot) throws {
        self.plan = plan
        self.currency = currency
        run = AnalysisRun(plan.analysis, captureBridge: true)
        zero = try run.number("0")
        for (ref, unit) in zip(plan.analysis.references, plan.units) {
            let ids = try snapshot.selection(ref).rows.map(\.id)
            guard ids.count <= plan.maxRows else { throw AnalysisError.workLimit }
            if ref.row != nil, snapshot.columns[ref.ref]?[ref.column]?.rows.count != 1 {
                throw CalculationError.alignment
            }
            rowIDs[ref] = ids
            values[ref] = try run.read(snapshot, ref, unit: unit)
        }
    }

    func scalar(_ period: OperatingPeriod, _ role: String) throws -> Amount {
        guard let value = values[.init(ref: period.revision, column: role, row: "total")]?.first else {
            throw AnalysisError.invalidPlan
        }
        return value
    }

    func ids(_ period: OperatingPeriod, _ name: String) throws -> [String] {
        guard let ids = rowIDs[.init(ref: period.revision, column: name)] else { throw AnalysisError.invalidPlan }
        return ids
    }

    func column(_ period: OperatingPeriod, _ name: String, _ rows: [String]) throws -> [Amount] {
        let key = InputReference(ref: period.revision, column: name)
        guard rowIDs[key] == rows, let data = values[key] else { throw CalculationError.alignment }
        return data
    }

    func emit(_ id: String, _ amount: Amount) throws { try run.emit(id, amount, currency) }

    func reconcile(_ id: String, _ observed: Amount, _ effects: [Amount], unit: String? = nil) throws {
        let residual = try observed - run.sum(effects)
        guard residual.number.isZero else { throw AnalysisError.incompatibleBasis }
        try run.emit(id, residual, unit ?? currency)
    }

    var report: OperatingReport {
        OperatingReport(plan: plan, results: run.bridgeResults, cells: run.keys.count,
                        operations: run.steps, status: status)
    }
}
