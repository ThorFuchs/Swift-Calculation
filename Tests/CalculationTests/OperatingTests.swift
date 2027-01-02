import Calculation
import Testing

let firstQuarter = OperatingPeriod("trial@1", scope: "trial", start: 20250101, days: 90)
let secondQuarter = OperatingPeriod("trial@2", scope: "trial", start: 20250401, days: 90)
typealias OperatingTable = [String:CalculationSnapshot.Column]

func observed(_ text: String?, _ unit: String = "EUR") -> CalculationSnapshot.Column {
    .init(unit: unit, rows: [.init("total", decimal: text)])
}

func study(_ method: OperatingMethod, _ old: OperatingPeriod = firstQuarter,
           _ new: OperatingPeriod = secondQuarter) -> OperatingStudy {
    .init(method, old: old, new: new, currency: "EUR")
}

func periods(_ a: OperatingTable, _ b: OperatingTable) -> CalculationSnapshot {
    .init(columns: ["trial@1":a, "trial@2":b])
}

func value(_ r: OperatingReport, _ id: String) -> String? {
    guard let f = r[id]?.fraction else { return nil }
    return f.numerator + "/" + f.denominator
}

@Test func profitUsesOneFixedCostAndExactUnitCosts() throws {
    let a = ["units":column(["3"]), "revenue":column(["0"],"EUR"),
             "variable":column(["10"],"EUR"), "fixed":observed("5")]
    var b = a
    let s = study(.profit)
    let flat = try s.evaluate(periods(a,a))
    #expect(value(flat,"profitDelta") == "0/1" && value(flat,"newProfit") == "-15/1")
    #expect(flat["oldProfitMargin"]?.display.undefined == .zeroBase)
    b["units"] = column(["2"])
    let changed = try s.evaluate(periods(a,b))
    #expect(value(changed,"variableCost") == "-10/3" && value(changed,"profitResidual") == "0/1")
    b["fixed"] = observed("8")
    let higher = try s.evaluate(periods(a,b))
    #expect(value(higher,"profitDelta") == "-3/1")
    #expect(higher.affected(by:"trial@2/total/fixed").sorted() ==
            ["fixedCost","newFixedCost","newProfit","newProfitMargin","profitDelta","profitResidual"])
    #expect(higher["newContribution"]?.display.inputs == changed["newContribution"]?.display.inputs)
    b["fixed"] = column(["8","8"],"EUR",ids:["total","other"])
    #expect(throws: CalculationError.alignment) { try s.evaluate(periods(a,b)) }
    b["fixed"] = observed("1")
    b["units"] = column(["0"])
    #expect(throws: AnalysisError.domain) { try s.evaluate(periods(a,b)) }
    b["units"] = column(["1","2"])
    #expect(throws: CalculationError.alignment) { try s.evaluate(periods(a,b)) }
}

@Test func periodAndPopulationArePartOfPreflight() {
    for invalid in [OperatingPeriod("trial@2",scope:"other",start:20250401,days:90),
                    OperatingPeriod("trial@2",scope:"trial",start:20250402,days:90),
                    OperatingPeriod("trial@2",scope:"trial",start:20250229,days:90),
                    OperatingPeriod("trial@2",scope:"trial",start:20250401,days:0), firstQuarter] {
        #expect(throws: AnalysisError.self) { try study(.profit,firstQuarter,invalid).requirements() }
    }
}

@Test func balancesSurviveUnavailableTurnover() throws {
    var a = ["creditSales":observed("0"),"cogs":observed("60"),"receivables":observed("1"),
             "inventory":observed("2"),"payables":observed("8")]
    let s = study(.workingCapital(.reported,purchases:false))
    let r = try s.evaluate(periods(a,a))
    #expect(value(r,"oldCapital") == "-5/1" && value(r,"capitalDelta") == "0/1")
    #expect(r["newDSO"]?.display.undefined == .zeroBase)
    #expect(r["newDPO"]?.display.undefined == .insufficientHistory)
    #expect(r["capitalStage"]?.fraction == nil && value(r,"cashEffect") == "0/1")
    #expect(throws: CalculationError.inputDenied) {
        try study(.workingCapital(.reported,purchases:true)).evaluate(periods(a,a))
    }
    a["inventory"] = observed("-2")
    #expect(throws: AnalysisError.domain) { try s.evaluate(periods(a,a)) }
    a["inventory"] = observed("2","USD")
    #expect(throws: CalculationError.unitMismatch) { try s.evaluate(periods(a,a)) }
}

@Test func capitalNormalizesDailyActivity() throws {
    func table(_ flow: String) -> OperatingTable {
        ["creditSales":observed(flow),"purchases":observed(flow),"cogs":observed(flow),
         "receivables":observed("30"),"inventory":observed("20"),"payables":observed("10")]
    }
    let short = OperatingPeriod("trial@2",scope:"trial",start:20250401,days:30)
    let s = study(.workingCapital(.reported,purchases:true),firstQuarter,short)
    let r = try s.evaluate(periods(table("90"),table("30")))
    #expect(r.cells == 12 && r.cells == r.plan.analysis.maxCells)
    #expect(value(r,"activity") == "0/1" && value(r,"daysEffect") == "0/1")
    #expect(value(r,"newCycle") == "40/1")
    var b = table("30")
    b["payables"] = observed("15")
    let increased = try s.evaluate(periods(table("90"),b))
    #expect(value(increased,"payablesDays") == "-5/1" && value(increased,"cashEffect") == "5/1")
}

func cashTable(_ profit: String = "24", _ capital: String = "61", _ capex: String? = "12") -> OperatingTable {
    ["profit":observed(profit),"capital":observed(capital),"depreciation":observed("6"),
     "taxes":observed("4"),"capex":observed(capex)]
}

@Test func cashReversalOutlaysAndCapexIsolation() throws {
    let s = study(.cashFlow(.reported))
    func evaluate(_ a: String, _ b: String, _ cost: String?) throws -> OperatingReport {
        try s.evaluate(periods(["capital":observed(a)],cashTable("24",b,cost)))
    }
    let base = try evaluate("21","61","12")
    #expect(value(base,"operatingCash") == "-14/1" && value(base,"freeCash") == "-26/1")
    let reversed = try evaluate("61","21","12")
    #expect(value(reversed,"operatingCash") == "66/1" && value(reversed,"freeCash") == "54/1")
    let flat = try evaluate("21","21","12")
    #expect(value(flat,"operatingCash") == "26/1" && value(flat,"freeCash") == "14/1")
    let fractional = try evaluate("21","61","0.125")
    #expect(value(fractional,"freeCash") == "-113/8")
    #expect(fractional["operatingCash"]?.display.inputs == base["operatingCash"]?.display.inputs)
    #expect(!base.affected(by:"trial@2/total/capex").contains("operatingCash"))
    let noSpend = try evaluate("21","61","0")
    #expect(value(noSpend,"freeCash") == "-14/1")
    #expect(throws: AnalysisError.domain) { try evaluate("21","61","-1") }
    #expect(throws: CalculationError.missingValue) { try evaluate("21","61",nil) }
}

private func targetStudy(_ profit: String, _ sales: String, _ lower: Int, _ upper: Int) throws -> OperatingReport {
    let a = ["capital":observed("0")]
    let b = ["profit":observed(profit),"creditSales":observed(sales),"receivables":observed("2"),
             "inventory":observed("0"),"payables":observed("0"),"depreciation":observed("0"),
             "taxes":observed("0"),"capex":observed("0")]
    return try study(.collectionTarget(.reported,minimum:"0",lower:lower,upper:upper)).evaluate(periods(a,b))
}

@Test func exhaustiveSmallDayWindows() throws {
    for lo in 0...3 {
        for hi in lo...4 {
            for profit in [-1,0,1,2,4,6] {
                let allowed = (lo...hi).filter { profit * 90 >= $0 * 90 }
                let r = try targetStudy(String(profit),"90",lo,hi)
                #expect(value(r,"lastDay") == allowed.last.map { String($0) + "/1" })
                let state = allowed.isEmpty ? "none" : allowed.count == hi-lo+1 ? "all" : "bounded"
                #expect(r.status["feasibility"] == state)
                if allowed.last == 2 { #expect(value(r,"freeCash") == value(r,"lastCash")) }
            }
        }
    }
}

@Test func shortfallHiddenByRoundingAndZeroSales() throws {
    let r = try targetStudy("0.999","90",0,2)
    #expect(r["nextCash"]?.display.value == "0.00")
    #expect(value(r,"nextCash") == "-1/1000" && value(r,"lastDay") == "0/1")
    let zero = try targetStudy("1","0",0,90)
    #expect(zero.status["feasibility"] == "zeroDriver" && zero["lastDay"]?.fraction == nil)
    #expect(throws: AnalysisError.domain) { try targetStudy("1","-1",0,90) }
    for (lo,hi) in [(-1,1),(3,2),(0,367),(Int.max,Int.max)] {
        #expect(throws: AnalysisError.invalidPlan) { try targetStudy("1","90",lo,hi) }
    }
    _ = try targetStudy("1","90",366,366)
}

@Test func assortmentDistinguishesAbsenceFromObservation() throws {
    let a = ["units":column(["2","1"],ids:["C","A"]), "revenue":column(["8","12"],"EUR",ids:["A","C"])]
    var b = ["units":column(["1","3"],ids:["A","D"]), "revenue":column(["0","9"],"EUR",ids:["D","A"])]
    let s = study(.assortment(oldIDs:["A","C"],newIDs:["D","A"],complete:true))
    let r = try s.evaluate(periods(a,b))
    #expect(value(r,"price") == "1/1" && value(r,"exit") == "-12/1" && value(r,"entry") == "0/1")
    #expect(r["membership.D"]?.display.inputs == ["trial@2/D/units","trial@2/D/revenue"])
    #expect(r["unitChange.D"] == nil && value(r,"populationResidual") == "0/1")
    let legacy = RevenueBridge(oldUnits:.init(ref:"trial@1",column:"units"), newUnits:.init(ref:"trial@2",column:"units"),
                               oldRevenue:.init(ref:"trial@1",column:"revenue"), newRevenue:.init(ref:"trial@2",column:"revenue"),
                               currency:"EUR")
    #expect(throws: CalculationError.alignment) { try legacy.evaluateExact(periods(a,b)) }
    #expect(throws: CalculationError.alignment) { try s.evaluate(periods(a,a)) }
    #expect(throws: CalculationError.inputDenied) { try s.evaluate(periods(a,[:])) }
    b["revenue"] = column([nil,"9"],"EUR",ids:["D","A"])
    #expect(throws: CalculationError.missingValue) { try s.evaluate(periods(a,b)) }
    b["revenue"] = column(["-1","9"],"EUR",ids:["D","A"])
    #expect(throws: AnalysisError.domain) { try s.evaluate(periods(a,b)) }
    b["revenue"] = column(["0","9"],"USD",ids:["D","A"])
    #expect(throws: CalculationError.unitMismatch) { try s.evaluate(periods(a,b)) }
    b["revenue"] = column(["0","9"],"EUR",ids:["D","A"])
    b["units"] = column(["0","1"],ids:["D","A"])
    #expect(throws: AnalysisError.domain) { try s.evaluate(periods(a,b)) }
}

@Test func declaredPopulationAndOverlapLimits() throws {
    func basket(_ id: String) -> OperatingTable {
        ["units":column(["3"],ids:[id]), "revenue":column(["7"],"EUR",ids:[id])]
    }
    func changed(_ id: String) throws -> OperatingReport {
        try study(.assortment(oldIDs:["A"],newIDs:[id],complete:true)).evaluate(periods(basket("A"),basket(id)))
    }
    let b = try changed("B"), c = try changed("C")
    #expect(value(b,"populationDelta") == value(c,"populationDelta"))
    #expect(b["entry"]?.display.inputs != c["entry"]?.display.inputs)
    #expect(b["mix"]?.display.undefined == .insufficientSample && value(b,"populationResidual") == "0/1")
    for names in [[], ["A","A"], ["A,other"]] {
        #expect(throws: AnalysisError.invalidPlan) {
            try study(.assortment(oldIDs:names,newIDs:["A"],complete:true)).requirements()
        }
    }
    #expect(throws: AnalysisError.invalidPlan) {
        try study(.assortment(oldIDs:["A"],newIDs:["B"],complete:false)).requirements()
    }
    let ids = (0..<16).map { "r" + String($0) }, counts = Array(repeating:"1",count:16)
    let full = ["units":column(counts),"revenue":column(counts,"EUR")]
    let r = try study(.assortment(oldIDs:ids,newIDs:ids,complete:true)).evaluate(periods(full,full))
    #expect(r.cells == 64 && value(r,"populationResidual") == "0/1")
    #expect(throws: AnalysisError.workLimit) {
        try study(.assortment(oldIDs:ids + ["X"],newIDs:ids,complete:true)).requirements()
    }
}

private let conversion = OperatingMethod.rateMix(oldMeaning:"conversion",newMeaning:"conversion")
private func counts(_ successes: [String?], _ eligible: [String?]) -> OperatingTable {
    ["successes":column(successes),"eligible":column(eligible)]
}

@Test func weightedRatesClassifyBeforeDisplay() throws {
    let a = counts(["8","18"],["10","90"]), b = counts(["63","1"],["90","10"])
    let s = study(conversion)
    let r = try s.evaluate(periods(a,b))
    #expect(r.status["direction"] == "reversal" && value(r,"rateDelta") == "38/1")
    let changed = try s.evaluate(periods(a,counts(["63","3"],["90","10"])))
    #expect(changed.status["direction"] == "mixed")
    #expect(changed.affected(by:"trial@2/r1/successes").contains("within.r1"))
    #expect(!changed.affected(by:"trial@2/r1/successes").contains("within.r0"))
    for id in ["mix","newMixOldRates","within.r0","newRate.r0"] {
        #expect(value(changed,id) == value(r,id))
    }
    let flat = try s.evaluate(periods(a,counts(["72","2"],["90","10"])))
    #expect(flat.status["direction"] == "allGroupsTied" && value(flat,"within") == "0/1")
    let tiny = try s.evaluate(periods(counts(["0"],["100000"]),counts(["1"],["100000"])))
    #expect(value(tiny,"rateDelta") == "1/1000" && tiny["oldRate"]?.display.value == tiny["newRate"]?.display.value)
    #expect(value(tiny,"mix") == "0/1" && tiny.status["direction"] == "aligned")
}

@Test func rateInputsAreCountsFromOnePopulation() throws {
    let a = counts(["2","1"],["2","3"]), s = study(conversion)
    for invalid in [counts(["0","0"],["0","1"]), counts(["1.1","1"],["2","2"]),
                    counts(["1","2"],["1","1"]), counts(["-1","1"],["2","2"])] {
        #expect(throws: AnalysisError.domain) { try s.evaluate(periods(a,invalid)) }
    }
    for ids in [["r1","r0"],["r0","r0"],["r0","r2"]] {
        var b = a
        b["eligible"] = column(["2","3"],ids:ids)
        #expect(throws: CalculationError.self) { try s.evaluate(periods(a,b)) }
    }
    #expect(throws: AnalysisError.incompatibleBasis) {
        try study(.rateMix(oldMeaning:"visits",newMeaning:"persons")).requirements()
    }
    #expect(throws: CalculationError.alignment) { try s.evaluate(periods(a,counts(["1"],["1"]))) }
    for size in [16,17] {
        let v = Array(repeating:"1",count:size), t = counts(v,v)
        if size == 16 {
            let r = try s.evaluate(periods(t,t))
            #expect(r.cells == 64 && value(r,"rateResidual") == "0/1")
        } else {
            #expect(throws: AnalysisError.workLimit) { try s.evaluate(periods(t,t)) }
        }
    }
}

@Test func onlyRatesMayLeaveAGapBetweenPeriods() throws {
    let survey = OperatingPeriod("trial@1", scope: "trial", start: 20110509, days: 1)
    let later = OperatingPeriod("trial@2", scope: "trial", start: 20220515, days: 1)
    let rates = OperatingMethod.rateMix(oldMeaning: "share", newMeaning: "share")
    let plan = try OperatingStudy(rates, old: survey, new: later, currency: "EUR").requirements()
    #expect(plan.old == survey && plan.new == later)
    for method in [OperatingMethod.profit, .cashFlow(.reported), .workingCapital(.reported, purchases: false)] {
        #expect(throws: AnalysisError.incompatibleBasis) {
            try OperatingStudy(method, old: survey, new: later, currency: "EUR").requirements()
        }
    }
    let overlapping = OperatingPeriod("trial@2", scope: "trial", start: 20110509, days: 1)
    for next in [overlapping, .init("trial@2", scope: "trial", start: 20100101, days: 1)] {
        #expect(throws: AnalysisError.incompatibleBasis) {
            try OperatingStudy(rates, old: survey, new: next, currency: "EUR").requirements()
        }
    }
}
