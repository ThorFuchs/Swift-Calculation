import Calculation
import Testing

private func expect(_ report: AnalysisReport, _ values: [String: String]) {
    for (id, value) in values { #expect(report[id]?.value == value, "\(id) \(report[id]?.value ?? "nil")") }
    #expect(report.operations <= report.plan.maxOperations)
}

@Test func priceElasticity() throws {
    func run(_ p: [String], _ q: [String], cost: String? = nil) throws -> AnalysisReport {
        try PriceElasticity(prices: ref("p"), quantities: ref("q"), currency: "EUR", unitCost: cost == nil ? nil : ref("c", "r0"), scale: 4)
            .evaluate(data(["p": column(p, "EUR"), "q": column(q), "c": column([cost ?? "0"], "EUR")]))
    }
    // −20 / 90 over 2 / 11 is −11/9. The line is 200 − 10p: revenue peaks at 10 with 1000, profit at 12 with (12 − 4) · 80.
    let r = try run(["12", "10"], ["80", "100"], cost: "4")
    expect(r, ["elasticity.r0": "-1.2222", "slope": "-10.0000", "intercept": "200.0000", "revenuePrice": "10.0000", "revenueQuantity": "100.0000",
               "maximumRevenue": "1000.0000", "profitPrice": "12.0000", "maximumProfit": "640.0000", "revenue.r0": "960.0000"])
    #expect(r["elasticity.r0"]?.assumptions == ["from": "r1", "demand": "elastic"])
    #expect(r["profitPrice"]?.assumptions["observed"] == "inside the observed prices")
    #expect(try run(["1", "2"], ["100", "90"])["revenuePrice"]?.assumptions["observed"] == "outside the observed prices")
    // Equal revenue at both prices is unit elasticity.
    #expect(try run(["1", "2"], ["20", "10"])["elasticity.r1"]?.assumptions["demand"] == "unit")
    let rising = try run(["1", "2"], ["10", "20"])
    #expect(rising["revenuePrice"]?.undefined == .unreachable && rising["maximumRevenue"] == nil)
    #expect(try run(["10", "12"], ["100", "80"], cost: "25")["profitPrice"]?.undefined == .unreachable)
    #expect(try run(["1", "2"], ["0", "0"])["elasticity.r1"]?.undefined == .zeroBase)
    #expect(throws: AnalysisError.domain) { try run(["5", "5"], ["1", "2"]) }
    #expect(throws: AnalysisError.domain) { try run(["0", "5"], ["1", "2"]) }
    #expect(throws: AnalysisError.domain) { try run(["5"], ["1"]) }
}

@Test func priceIndices() throws {
    func run(_ p0: [String], _ p1: [String], _ q0: [String], _ q1: [String]) throws -> AnalysisReport {
        try PriceIndex(oldPrices: ref("p0"), newPrices: ref("p1"), oldQuantities: ref("q0"), newQuantities: ref("q1"), currency: "EUR")
            .evaluate(data(["p0": column(p0, "EUR"), "p1": column(p1, "EUR"), "q0": column(q0), "q1": column(q1)]))
    }
    // Values 40 → 48, old basket at new prices 50, new basket at old prices 40. √(125 · 120) = 122.474.
    let r = try run(["2", "4"], ["3", "4"], ["10", "5"], ["8", "6"])
    expect(r, ["laspeyresPrice": "125.00", "paaschePrice": "120.00", "fisherPrice": "122.47", "valueIndex": "120.00", "laspeyresQuantity": "100.00",
               "paascheQuantity": "96.00", "fisherQuantity": "97.98", "deflatedValue": "40.00", "contribution.r0": "25.00", "contribution.r1": "0.00", "residual": "0.00"])
    #expect(r["fisherPrice"]?.precision == .rounded)
    let empty = try run(["2"], ["3"], ["0"], ["5"])
    #expect(empty["laspeyresPrice"]?.undefined == .zeroBase && empty["paaschePrice"]?.value == "150.00" && empty["fisherPrice"]?.undefined == .zeroBase)
    #expect(throws: CalculationError.alignment) { try run(["2", "4"], ["3"], ["1", "1"], ["1", "1"]) }
    #expect(throws: AnalysisError.domain) { try run(["2"], ["-3"], ["1"], ["1"]) }
}

@Test func customerValues() throws {
    func run(_ margin: String, _ stay: String, _ rate: String, _ cost: String, periods: Int = 3) throws -> AnalysisReport {
        try CustomerValue(margin: ref("m", "r0"), retention: ref("s", "r0"), discount: ref("d", "r0"), acquisition: ref("a", "r0"), currency: "EUR", periods: periods)
            .evaluate(data(["m": column([margin], "EUR"), "s": column([stay]), "d": column([rate]), "a": column([cost], "EUR")]))
    }
    // 100 / 1.1, plus 80 / 1.21, plus 64 / 1.331 = 90.91 + 66.12 + 48.08.
    expect(try run("100", "0.8", "0.1", "150"), ["value.period1": "90.91", "value.period2": "157.02", "value": "205.11", "netValue": "55.11",
                                                "payback": "2", "lifetime": "5.00", "unlimitedValue": "333.33", "valueToCost": "1.37"])
    let loyal = try run("10", "1", "0", "100")
    #expect(loyal["lifetime"]?.undefined == .unreachable && loyal["unlimitedValue"]?.undefined == .unreachable && loyal["payback"]?.undefined == .unreachable)
    #expect(loyal["value"]?.value == "30.00")
    #expect(try run("10", "0", "0", "0")["valueToCost"]?.undefined == .zeroBase)
    _ = try run("99.99", "0.9875", "0.0123", "400", periods: 60)
    #expect(throws: AnalysisError.domain) { try run("10", "1.1", "0", "1") }
}

@Test func orderQuantities() throws {
    func run(_ demand: String, _ order: String, _ holding: String, current: String = "50", lead: String = "7.3", reserve: String = "5") throws -> AnalysisReport {
        try OrderQuantity(demand: ref("d", "r0"), orderCost: ref("s", "r0"), holdingCost: ref("h", "r0"), currency: "EUR", current: ref("q", "r0"),
                          leadDays: ref("l", "r0"), safetyStock: ref("x", "r0"))
            .evaluate(data(["d": column([demand]), "s": column([order], "EUR"), "h": column([holding], "EUR"), "q": column([current]),
                            "l": column([lead], "days"), "x": column([reserve])]))
    }
    // Ordering 50 costs 20 · 10 + 25 · 2 = 250.
    let r = try run("1000", "10", "2")
    expect(r, ["quantity": "100.00", "ordersPerYear": "10.00", "daysBetweenOrders": "36.50", "cost": "200.00", "lot": "100", "lotCost": "200.00",
               "currentCost": "250.00", "saving": "50.00", "reorderPoint": "25.00"])
    #expect(r["quantity"]?.precision == .exact)
    // √2 = 1.41. One unit costs 1 + 0.5, two cost 0.5 + 1, and a tie keeps the smaller lot.
    expect(try run("1", "1", "1"), ["quantity": "1.41", "cost": "1.41", "lot": "1", "lotCost": "1.50"])
    expect(try run("1", "1", "100"), ["lot": "1"])
    #expect(throws: AnalysisError.domain) { try run("0", "1", "1") }
    #expect(throws: AnalysisError.domain) { try run("1", "1", "1", current: "0") }
}
