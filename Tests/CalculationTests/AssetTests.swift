import Calculation
import Testing

private func cells(_ values: [String: (String, String)]) -> CalculationSnapshot {
    data(values.mapValues { column([$0.0], $0.1) })
}
private func expect(_ report: AnalysisReport, _ values: [String: String]) {
    for (id, value) in values { #expect(report[id]?.value == value, "\(id) \(report[id]?.value ?? "nil")") }
    #expect(report.operations <= report.plan.maxOperations)
}

@Test func depreciationSchedules() throws {
    func run(_ method: DepreciationMethod, years: Int, months: Int = 12, cost: String = "10000", salvage: String = "0", rate: String = "0.4") throws -> AnalysisReport {
        try Depreciation(cost: ref("c", "r0"), salvage: ref("s", "r0"), currency: "EUR", method: method, years: years, firstMonths: months)
            .evaluate(cells(["c": (cost, "EUR"), "s": (salvage, "EUR"), "q": (rate, "1")]))
    }
    let rate = ref("q", "r0")
    expect(try run(.straightLine, years: 4), ["depreciation.year1": "2500.00", "bookValue.year4": "0.00", "total": "10000.00", "residual": "0.00"])
    let mixed = try run(.decliningBalance(rate: rate, switching: true), years: 4)
    expect(mixed, ["depreciation.year1": "4000.00", "depreciation.year2": "2400.00", "depreciation.year3": "1800.00", "depreciation.year4": "1800.00"])
    #expect(mixed["depreciation.year2"]?.assumptions["method"] == nil && mixed["depreciation.year3"]?.assumptions["method"] == "straight-line")
    // Without the switch the last year writes off the rest: 6000 · 0.4, 3600 · 0.4, then 2160.
    expect(try run(.decliningBalance(rate: rate, switching: false), years: 4), ["depreciation.year3": "1440.00", "depreciation.year4": "2160.00"])
    // Digits 4, 3, 2, 1 of 10.
    expect(try run(.sumOfYears, years: 4, salvage: "1000"), ["depreciation.year1": "3600.00", "depreciation.year4": "900.00", "bookValue.year4": "1000.00"])
    // Three months: 2500 / 4, then nine months in a fifth year.
    expect(try run(.straightLine, years: 4, months: 3), ["depreciation.year1": "625.00", "depreciation.year5": "1875.00", "bookValue.year5": "0.00"])
    // Half a year: 2000, then half of year 1 and half of year 2 (4000, 3000).
    expect(try run(.sumOfYears, years: 4, months: 6), ["depreciation.year1": "2000.00", "depreciation.year2": "3500.00", "depreciation.year5": "500.00"])
    // Thirds are booked, and the last year settles.
    expect(try run(.straightLine, years: 3, cost: "100"), ["depreciation.year2": "33.33", "depreciation.year3": "33.34"])
    for (cost, salvage, q) in [("0", "0", "0.4"), ("10", "11", "0.4"), ("10.005", "0", "0.4"), ("10", "0", "0"), ("10", "0", "1.1")] {
        #expect(throws: AnalysisError.domain) { try run(.decliningBalance(rate: rate, switching: true), years: 2, cost: cost, salvage: salvage, rate: q) }
    }
    #expect(throws: AnalysisError.invalidPlan) { try run(.straightLine, years: 41) }
}

@Test func modifiedReturns() throws {
    func run(_ flows: [String], _ finance: String = "0.1", _ reinvest: String = "0.1", ids: [String]? = nil) throws -> AnalysisReport {
        try ModifiedReturn(cash: ref("cash"), finance: ref("f", "r0"), reinvestment: ref("i", "r0"), currency: "EUR", scale: 4)
            .evaluate(data(["cash": column(flows, "EUR", ids: ids ?? flows.indices.map { "t\($0)" }), "f": column([finance]), "i": column([reinvest])]))
    }
    let exact = try run(["-100", "0", "121"], "0.03", "0.07")
    #expect(exact["modifiedReturn"]?.value == "10.0000" && exact["modifiedReturn"]?.precision == .exact)
    // 60 · 1.1 + 60 = 126, and the square root of 1.26 is 1.12249721603...
    expect(try run(["-100", "60", "60"]), ["futureInflows": "126.0000", "presentOutflows": "100.0000", "modifiedReturn": "12.2497"])
    // Two sign changes still give one figure: outflows 100 + 132 / 1.21, inflow 230 · 1.1.
    expect(try run(["-100", "230", "-132"]), ["presentOutflows": "209.0909", "futureInflows": "253.0000", "modifiedReturn": "10.0000"])
    #expect(try run(["-100", "-5"])["modifiedReturn"]?.value == "-100.0000")
    #expect(try run(["0", "5"])["modifiedReturn"]?.undefined == .zeroBase)
    #expect(try run(["-1000"] + Array(repeating: "90.55", count: 40), "0.0725", "0.0333")["modifiedReturn"]?.value != nil)
    #expect(throws: CalculationError.invalidRate) { try run(["-1", "2"], "-1") }
    #expect(throws: CalculationError.cashPeriods) { try run(["-1", "2"], ids: ["t0", "t2"]) }
}

@Test func bonds() throws {
    func run(_ coupon: String, yield: String? = nil, price: String? = nil, years: Int, per: Int = 1, scale: Int = 4) throws -> AnalysisReport {
        try Bond(face: ref("f", "r0"), coupon: ref("c", "r0"), basis: yield == nil ? .price(ref("x", "r0")) : .yield(ref("x", "r0")),
                 currency: "EUR", years: years, couponsPerYear: per, scale: scale)
            .evaluate(cells(["f": ("100", "EUR"), "c": (coupon, "1"), "x": (yield ?? price!, yield == nil ? "EUR" : "1")]))
    }
    // At par: 10 / 1.1 + 2 · 110 / 1.21 = 190.909, duration 21/11, convexity (2 · 9.0909 + 6 · 90.9091) / 100 / 1.21.
    expect(try run("0.1", yield: "0.1", years: 2), ["price": "100.0000", "macaulayDuration": "1.9091", "modifiedDuration": "1.7355", "convexity": "4.6582",
                                                    "currentYield": "10.0000", "basisPointValue": "0.0174"])
    expect(try run("0", yield: "0", years: 7), ["price": "100.0000", "macaulayDuration": "7.0000", "convexity": "56.0000"])
    // A zero bond at a price of 100 / 1.05² has a yield of 5%.
    expect(try run("0", price: "90.702947845805", years: 2), ["yield": "5.0000"])
    expect(try run("0.05", price: "100", years: 40, per: 4), ["yield": "5.0000", "price": "100.0000"])
    // Above the sum of all payments the yield is negative: 100 / 0.99 = 101.0101.
    expect(try run("0", price: "101.010101010101", years: 1), ["yield": "-1.0000"])
    #expect(try run("0.05", price: "100000", years: 1)["yield"]?.undefined == .unreachable)
    #expect(throws: AnalysisError.domain) { try run("0.05", yield: "-0.2", years: 1) }
    #expect(throws: AnalysisError.domain) { try run("0.05", price: "0", years: 1) }
    #expect(throws: AnalysisError.invalidPlan) { try run("0.05", yield: "0", years: 1, per: 12) }
}

@Test func capitalCosts() throws {
    let values = ["e": ("600", "EUR"), "d": ("400", "EUR"), "i": ("0.05", "1"), "t": ("0.3", "1"), "r": ("0.02", "1"), "b": ("1.2", "1"), "m": ("0.05", "1")]
    func run(_ cost: EquityCost, _ changed: [String: (String, String)] = [:]) throws -> AnalysisReport {
        try CapitalCost(equity: ref("e", "r0"), debt: ref("d", "r0"), equityCost: cost, debtRate: ref("i", "r0"), taxRate: ref("t", "r0"), currency: "EUR")
            .evaluate(cells(values.merging(changed) { $1 }))
    }
    // 2% + 1.2 · 5% = 8%, debt 3.5% after tax: 0.6 · 8 + 0.4 · 3.5 = 6.2.
    expect(try run(.capm(riskFree: ref("r", "r0"), beta: ref("b", "r0"), premium: ref("m", "r0"))),
           ["costOfEquity": "8.00", "costOfDebt": "3.50", "equityWeight": "60.00", "costOfCapital": "6.20"])
    expect(try run(.rate(ref("r", "r0")), ["d": ("0", "EUR")]), ["costOfCapital": "2.00"])
    #expect(throws: AnalysisError.domain) { try run(.rate(ref("r", "r0")), ["e": ("0", "EUR"), "d": ("0", "EUR")]) }
    #expect(throws: AnalysisError.domain) { try run(.rate(ref("r", "r0")), ["t": ("1.3", "1")]) }
}

@Test func companyValues() throws {
    func run(_ flows: [String], _ terminal: TerminalValue, rate: String = "0.1", growth: String = "0", debt: String = "100") throws -> AnalysisReport {
        try CompanyValue(cash: ref("cash"), rate: ref("w", "r0"), terminal: terminal, netDebt: ref("d", "r0"), shares: ref("n", "r0"), currency: "EUR",
                         steps: ("0.05", "0.05"))
            .evaluate(data(["cash": column(flows, "EUR", ids: flows.indices.map { "y\($0 + 1)" }), "w": column([rate]), "g": column([growth]),
                            "m": column(["6"]), "ebitda": column(["200"], "EUR"), "d": column([debt], "EUR"), "n": column(["50"])]))
    }
    let growth = TerminalValue.growth(ref("g", "r0"))
    let r = try run(["110"], growth)
    expect(r, ["terminalValue": "1100.00", "presentCash": "100.00", "presentTerminal": "1000.00", "enterpriseValue": "1100.00", "terminalShare": "90.91",
               "equityValue": "1000.00", "valuePerShare": "20.00", "table.baseRate.baseTerminal": "1100.00",
               // 110 / 0.05 and, with 5% growth at 15%, (110 + 110 · 1.05 / 0.1) / 1.15.
               "table.lowerRate.baseTerminal": "2200.00", "table.upperRate.upperTerminal": "1100.00"])
    #expect(r["table.lowerRate.upperTerminal"]?.undefined == .unreachable)
    #expect(r["table.lowerRate.upperTerminal"]?.assumptions == ["rate": "0.05", "terminal": "0.05"])
    // 200 · 6 = 1200 after two years, and net cash adds to the equity value.
    expect(try run(["110", "121"], .multiple(ref("m", "r0"), metric: ref("ebitda", "r0")), debt: "-50"),
           ["present.y2": "100.00", "terminalValue": "1200.00", "enterpriseValue": "1191.74", "equityValue": "1241.74"])
    #expect(throws: AnalysisError.domain) { try run(["110"], growth, growth: "0.1") }
    #expect(throws: AnalysisError.domain) { try run(["110"], growth, rate: "0") }
}
