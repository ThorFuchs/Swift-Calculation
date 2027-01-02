import Calculation
import Testing

private func ratios(_ closing: [StatementItem: String], opening: [StatementItem: String]? = nil) throws -> AnalysisReport {
    var columns: [String: CalculationSnapshot.Column] = [:]
    for (item, value) in closing {
        let old = opening?[item]
        columns[item.rawValue] = column([value] + (old.map { [$0] } ?? []), "EUR", ids: ["end", "start"])
    }
    return try StatementRatios(revision: "case@1", period: "end", opening: opening == nil ? nil : "start",
                               items: Set(closing.keys), currency: "EUR").evaluate(data(columns))
}

private let statement: [StatementItem: String] = [
    .revenue: "1000", .costOfSales: "600", .operatingProfit: "150", .interest: "25", .netIncome: "80",
    .totalAssets: "800", .currentAssets: "300", .inventory: "100", .cash: "50", .currentLiabilities: "200",
    .totalLiabilities: "480", .equity: "320"
]

@Test func completeStatement() throws {
    let r = try ratios(statement)
    let expected = ["grossMargin": "40.00", "operatingMargin": "15.00", "netMargin": "8.00", "workingCapital": "100.00",
                    "currentRatio": "1.50", "quickRatio": "1.00", "cashRatio": "0.25", "equityRatio": "40.00",
                    "debtToEquity": "1.50", "interestCoverage": "6.00", "balanceDifference": "0.00",
                    "returnOnCapitalEmployed": "25.00", "returnOnAssets": "10.00", "returnOnEquity": "25.00",
                    "assetTurnover": "1.25", "equityMultiplier": "2.50"]
    #expect(r.results.count == expected.count)
    for (id, value) in expected { #expect(r[id]?.value == value, "\(id)") }
    // DuPont: 8% × 1.25 × 2.5 = 25%.
    #expect(r.affected(by: "case@1/end/inventory") == ["quickRatio"])
}

@Test func averageBalances() throws {
    let r = try ratios(statement, opening: [.totalAssets: "700", .equity: "180"])
    // Average equity 250 and assets 750. The closing structure is unchanged.
    #expect(r["returnOnEquity"]?.value == "32.00" && r["equityMultiplier"]?.value == "3.00")
    #expect(r["equityRatio"]?.value == "40.00")
}

@Test func missingAndNegativePositions() throws {
    let small = try ratios([.revenue: "10", .netIncome: "-2"])
    #expect(small.results.map(\.id) == ["netMargin"] && small["netMargin"]?.value == "-20.00")
    let loss = try ratios([.netIncome: "-5", .equity: "-10", .interest: "0", .operatingProfit: "3"])
    #expect(loss["returnOnEquity"]?.undefined == .negativeBase && loss["interestCoverage"]?.undefined == .zeroBase)
    #expect(throws: AnalysisError.domain) { try ratios([.revenue: "-1", .netIncome: "1"]) }
    // Two positions without a common ratio.
    #expect(throws: AnalysisError.invalidPlan) { try ratios([.interest: "1", .inventory: "1"]) }
    #expect(throws: AnalysisError.invalidPlan) { try ratios([.revenue: "1"]) }
}
