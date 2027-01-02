import Calculation
import CalculationTool
import Foundation

// Reads synthetic cases from cases.py, one JSON object per line, and prints one result per line.
struct Case: Decodable {
    let tool: String
    let columns: [String: [String]]
    var rows: [String]?
    var top: [Int]?
    var year, slot, frequency, horizon, holdout, years, perYear: Int?
    var alpha, beta, repayment, method, basis: String?
    var months, periods, trials: Int?
    var seed: UInt64?
    var thresholds: [String]?
    var inputs: [[String]]?
    var terms: [[String]]?
}

struct Output: Encodable {
    let values: [String: String]
    let undefined: [String: String]
}

func run(_ item: Case) throws -> AnalysisReport {
    func ref(_ column: String, _ row: String? = nil) -> InputReference { .init(ref: "case@1", column: column, row: row) }
    var ids = item.rows, units = [String: String]()
    let request: BusinessToolRequest
    switch item.tool {
    case "concentration":
        units = ["value": "EUR", "total": "EUR"]
        request = .concentration(.init(ref("value"), unit: "EUR", total: item.columns["total"] == nil ? nil : ref("total", "r0"),
                                       top: item.top ?? [], scale: 8))
    case "forecast":
        let frequency = Frequency(rawValue: item.frequency!)!, size = item.frequency!
        let periods = item.columns["value"]!.indices.map { index in
            let position = item.slot! - 1 + index
            return Period(item.year! + position / size, frequency, slot: position % size + 1)
        }
        ids = periods.map(\.id)
        var methods: [ForecastMethod] = [.trend, .smoothing(alpha: item.alpha!), .holt(alpha: item.alpha!, beta: item.beta!)]
        if size > 1 { methods += [.seasonalNaive, .seasonalTrend] }
        request = .forecast(.init(ref("value"), periods: periods, unit: "1", methods: methods,
                                  horizon: item.horizon!, holdout: item.holdout!, scale: 8))
    case "ratios":
        units = item.columns.mapValues { _ in "EUR" }
        ids = ["closing", "opening"]
        request = .ratios(.init(revision: "case@1", period: "closing", opening: "opening",
                                items: Set(item.columns.keys.map { StatementItem(rawValue: $0)! }), currency: "EUR", scale: 8))
    case "depreciation":
        units = ["cost": "EUR", "salvage": "EUR"]
        let method: DepreciationMethod = switch item.method! {
        case "straight": .straightLine
        case "digits": .sumOfYears
        default: .decliningBalance(rate: ref("rate", "r0"), switching: item.method == "switching")
        }
        request = .depreciation(.init(cost: ref("cost", "r0"), salvage: ref("salvage", "r0"), currency: "EUR", method: method,
                                      years: item.years!, firstMonths: item.months!, scale: 8))
    case "elasticity":
        units = ["price": "EUR", "cost": "EUR"]
        request = .elasticity(.init(prices: ref("price"), quantities: ref("quantity"), currency: "EUR", unitCost: ref("cost", "r0"), scale: 8))
    case "priceIndex":
        units = ["p0": "EUR", "p1": "EUR"]
        request = .priceIndex(.init(oldPrices: ref("p0"), newPrices: ref("p1"), oldQuantities: ref("q0"), newQuantities: ref("q1"), currency: "EUR", scale: 8))
    case "customerValue":
        units = ["margin": "EUR", "cost": "EUR"]
        request = .customerValue(.init(margin: ref("margin", "r0"), retention: ref("retention", "r0"), discount: ref("rate", "r0"),
                                       acquisition: ref("cost", "r0"), currency: "EUR", periods: item.periods!, scale: 8))
    case "modifiedReturn":
        units = ["cash": "EUR"]
        ids = item.columns["cash"]!.indices.map { "t\($0)" }
        request = .modifiedReturn(.init(cash: ref("cash"), finance: ref("finance", "t0"), reinvestment: ref("reinvest", "t0"), currency: "EUR", scale: 8))
    case "orderQuantity":
        units = ["order": "EUR", "holding": "EUR", "lead": "days"]
        request = .orderQuantity(.init(demand: ref("demand", "r0"), orderCost: ref("order", "r0"), holdingCost: ref("holding", "r0"), currency: "EUR",
                                       current: ref("current", "r0"), leadDays: ref("lead", "r0"), safetyStock: ref("reserve", "r0"), scale: 8))
    case "bond":
        units = ["face": "EUR", "given": item.basis == "price" ? "EUR" : "1"]
        request = .bond(.init(face: ref("face", "r0"), coupon: ref("coupon", "r0"), basis: item.basis == "price" ? .price(ref("given", "r0")) : .yield(ref("given", "r0")),
                              currency: "EUR", years: item.years!, couponsPerYear: item.perYear!, scale: 8))
    case "capitalCost":
        units = ["equity": "EUR", "debt": "EUR"]
        request = .capitalCost(.init(equity: ref("equity", "r0"), debt: ref("debt", "r0"),
                                     equityCost: .capm(riskFree: ref("free", "r0"), beta: ref("beta", "r0"), premium: ref("premium", "r0")),
                                     debtRate: ref("rate", "r0"), taxRate: ref("tax", "r0"), currency: "EUR", scale: 8))
    case "companyValue":
        units = ["cash": "EUR", "debt": "EUR", "metric": "EUR"]
        let terminal: TerminalValue = item.basis == "growth" ? .growth(ref("driver", "r0")) : .multiple(ref("driver", "r0"), metric: ref("metric", "r0"))
        request = .companyValue(.init(cash: ref("cash"), rate: ref("rate", "r0"), terminal: terminal, netDebt: ref("debt", "r0"), shares: ref("shares", "r0"), currency: "EUR", scale: 8))
    case "monteCarlo":
        // Each input is [name, shape, parameters...], each term [sign, factors...].
        let inputs = item.inputs!.map { input -> SimulationInput in
            let cells = input.indices.dropFirst(2).map { ref(input[0], "r\($0 - 2)") }
            let shape: Distribution = switch input[1] {
            case "fixed": .fixed(cells[0])
            case "uniform": .uniform(low: cells[0], high: cells[1])
            case "triangular": .triangular(low: cells[0], mode: cells[1], high: cells[2])
            default: .normal(mean: cells[0], deviation: cells[1])
            }
            return .init(input[0], unit: "1", shape)
        }
        request = .monteCarlo(.init(inputs, terms: item.terms!.map { .init(Array($0.dropFirst()), subtracted: $0[0] == "-") }, unit: "1",
                                    thresholds: item.thresholds!, trials: item.trials!, seed: item.seed!, scale: 8))
    default:
        units = ["principal": "EUR"]
        let repayment: Repayment = switch item.repayment! {
        case "annuity": .annuity
        case "equal": .equalPrincipal
        case "bullet": .bullet
        default: .initialRepayment(ref("initial", "r0"))
        }
        request = .loan(.init(principal: ref("principal", "r0"), rate: ref("rate", "r0"), currency: "EUR",
                              repayment: repayment, years: item.years!, paymentsPerYear: item.perYear!, scale: 8))
    }
    var columns = [String: CalculationSnapshot.Column]()
    for (name, values) in item.columns {
        columns[name] = .init(unit: units[name] ?? "1", rows: values.enumerated().map {
            .init(ids?[$0.offset] ?? "r\($0.offset)", decimal: $0.element)
        })
    }
    // The host approves exactly the planned references before it resolves any data.
    let plan = try request.requirements()
    let access = ToolPolicy(tools: [], readable: Set(plan.references))
    let prepared = try request.authorize(.init(allowed: [request.name], access: access))
    return try prepared.evaluate(.init(columns: ["case@1": columns]))
}

while let line = readLine() {
    let report = try run(JSONDecoder().decode(Case.self, from: Data(line.utf8)))
    var output = [String: String](), undefined = [String: String]()
    for metric in report.results {
        if let value = metric.value { output[metric.id] = value } else { undefined[metric.id] = metric.undefined?.rawValue }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    print(String(decoding: try encoder.encode(Output(values: output, undefined: undefined)), as: UTF8.self))
}
