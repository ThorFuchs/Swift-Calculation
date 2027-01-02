import Calculation
import Testing

private func forecast(_ y: [String?], _ methods: [ForecastMethod], frequency: Frequency = .annual,
                      horizon: Int = 2, holdout: Int = 0) throws -> AnalysisReport {
    let size = frequency.rawValue
    let periods = y.indices.map { Period(2020 + $0 / size, frequency, slot: $0 % size + 1) }
    return try Forecast(ref("y"), periods: periods, unit: "1", methods: methods, horizon: horizon, holdout: holdout)
        .evaluate(data(["y": column(y, ids: periods.map(\.id))]))
}

@Test func lineIsContinued() throws {
    let r = try forecast(["10", "12", "14", "16", "18"], [.trend, .holt(alpha: "0.5", beta: "0.5")], holdout: 2)
    for id in ["trend", "holt"] {
        #expect(r["\(id).y2025year1"]?.value == "20.00" && r["\(id).y2026year1"]?.value == "22.00")
        #expect(r["meanAbsoluteError.\(id)"]?.value == "0.00" && r["rank.\(id)"]?.value == "1")
    }
    // Held back: 16 and 18 against the last training value 14.
    #expect(r["meanAbsoluteError.naive"]?.value == "3.00" && r["bias.naive"]?.value == "-3.00")
    #expect(r["rank.naive"]?.value == "3")
    // (2/16 + 4/18) / 2 = 17.36%.
    #expect(r["meanAbsolutePercentageError.naive"]?.value == "17.36")
}

@Test func smoothingWeights() throws {
    // 10 → 0.5·20 + 0.5·10 = 15 → 0.5·30 + 0.5·15 = 22.5
    let r = try forecast(["10", "20", "30"], [.smoothing(alpha: "0.5")])
    #expect(r["smoothing.y2023year1"]?.value == "22.50" && r["smoothing.y2024year1"]?.value == "22.50")
    #expect(r["naive.y2023year1"]?.value == "30.00" && r["rank.naive"] == nil)
}

@Test func seasonRepeats() throws {
    let r = try forecast(["10", "20", "30", "40", "10", "20", "30", "40"], [.seasonalNaive, .seasonalTrend],
                         frequency: .quarterly, horizon: 5)
    #expect(r["seasonalNaive.y2022quarter1"]?.value == "10.00" && r["seasonalNaive.y2023quarter1"]?.value == "10.00")
    #expect(r["seasonalTrend.y2022quarter1"]?.inputs.count == 8)
}

@Test func forecastRefusals() throws {
    #expect(throws: AnalysisError.domain) { try forecast(["1", "2", "3", "4"], [.trend], holdout: 2) }
    #expect(throws: AnalysisError.domain) { try forecast(["1", "2", "3"], [.seasonalNaive]) }
    for alpha in ["0", "1.1", "-0.5", "0.333"] {
        #expect(throws: AnalysisError.domain) { try forecast(["1", "2", "3"], [.smoothing(alpha: alpha)]) }
    }
    #expect(throws: AnalysisError.invalidPlan) { try forecast(["1", "2", "3"], [.trend, .trend]) }
    #expect(throws: AnalysisError.invalidPlan) { try forecast(["1", "2"], [], horizon: 13) }
    #expect(throws: CalculationError.missingValue) { try forecast(["1", nil, "3"], [.trend]) }
    let zero = try forecast(["1", "2", "3", "0"], [.trend], holdout: 1)
    #expect(zero["meanAbsolutePercentageError.trend"]?.undefined == .zeroBase)
}

@Test func forecastStaysWithinItsLimits() throws {
    let wide = (0..<64).map { "9\(99_999_999_999 - $0 * $0)99999999999.12345678901234" }
    let r = try forecast(wide, [.seasonalNaive, .trend, .seasonalTrend, .smoothing(alpha: "0.33"), .holt(alpha: "0.33", beta: "0.77")],
                         frequency: .monthly, horizon: 12, holdout: 12)
    #expect(r.operations <= r.plan.maxOperations && r.cells == 64)
}
