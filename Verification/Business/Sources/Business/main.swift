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
    var alpha, beta, repayment: String?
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
