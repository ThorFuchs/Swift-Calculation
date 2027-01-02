import Calculation
import Testing

private func market(_ x: [String?], total: String? = nil) throws -> AnalysisReport {
    var columns = ["x": column(x, "EUR")]
    if let total { columns["t"] = column([total], "EUR") }
    return try Concentration(ref("x"), unit: "EUR", total: total == nil ? nil : ref("t", "r0"), top: [1, 2, 9], scale: 4)
        .evaluate(data(columns))
}

@Test func completeMarket() throws {
    // Shares 50, 30, 20. HHI 2500 + 900 + 400. Gini (2·50 − 2·20) / (3·100) = 0.2.
    let r = try market(["20", "50", "30"])
    let expected = ["share.r1": "50.0000", "cumulative.r2": "80.0000", "top.1": "50.0000", "top.2": "80.0000",
                    "hhi": "3800.0000", "effectiveNumber": "2.6316", "gini": "0.2000",
                    "class.A.count": "2", "class.B.count": "1", "class.C.count": "0", "class.B.share": "20.0000"]
    for (id, value) in expected { #expect(r[id]?.value == value, "\(id)") }
    // The third row starts exactly at 80% and therefore belongs to B.
    #expect(r["share.r0"]?.assumptions == ["rank": "3", "class": "B"])
    #expect(r["top.9"] == nil && r["other"] == nil)
    #expect(r["top.1"]?.inputs.count == 3)
}

@Test func equalAndSingleHolders() throws {
    let equal = try market(["5", "5", "5", "5"])
    #expect(equal["gini"]?.value == "0.0000" && equal["hhi"]?.value == "2500.0000" && equal["effectiveNumber"]?.value == "4.0000")
    #expect(equal["share.r0"]?.assumptions["rank"] == "1" && equal["share.r3"]?.assumptions["rank"] == "4")
    #expect(try market(["7"])["hhi"]?.value == "10000.0000")
}

@Test func partialMarketHasBounds() throws {
    // Listed shares 40 and 20, rest 40: between 1600 + 400 and 1600 + 400 + 1600.
    let r = try market(["40", "20"], total: "100")
    #expect(r["hhi.minimum"]?.value == "2000.0000" && r["hhi.maximum"]?.value == "3600.0000")
    #expect(r["other"]?.value == "40.0000" && r["hhi"] == nil && r["gini"] == nil)
}

@Test func concentrationRefusals() throws {
    #expect(throws: AnalysisError.domain) { try market(["1", "-1"]) }
    #expect(throws: AnalysisError.domain) { try market(["60", "50"], total: "100") }
    #expect(throws: CalculationError.missingValue) { try market(["1", nil]) }
    #expect(try market(["0", "0"])["hhi"]?.undefined == .zeroBase)
    for classes in [("0", "95"), ("96", "95"), ("80", "101")] {
        #expect(throws: AnalysisError.domain) { try Concentration(ref("x"), unit: "1", classes: classes).requirements() }
    }
    #expect(throws: AnalysisError.invalidPlan) { try Concentration(ref("x"), unit: "1", top: [0]).requirements() }
    let full = try market((1...64).map(String.init))
    #expect(full.operations <= full.plan.maxOperations)
}
