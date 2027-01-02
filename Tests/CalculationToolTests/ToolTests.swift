import Calculation
import CalculationTool
import Testing

private let current = InputReference(ref: "rates@2", column: "bp", row: "A")
private let prior = InputReference(ref: "rates@1", column: "bp", row: "A")
private let comparison = """
{"version":1,"tool":"comparison","arguments":{
  "measure":"retention","basis":"time","unit":"bp",
  "current":{"ref":"rates@2","row":"A","column":"bp"},
  "baseline":{"ref":"rates@1","row":"A","column":"bp"},
  "metrics":["absolute","points","growth"],"scale":2}}
"""

private func rates(_ baseline: String? = "4500") -> CalculationSnapshot {
    .init(columns: [
        "rates@2": ["bp": .init(unit: "bp", rows: [.init("A", decimal: "7000")])],
        "rates@1": ["bp": .init(unit: "bp", rows: [.init("A", decimal: baseline)])]
    ])
}

func expectFailure(_ stage: ToolFailure.Stage, _ code: String, _ body: () throws -> Void) {
    do {
        try body()
        Issue.record("Expected \(stage) failure \(code)")
    } catch let failure as ToolFailure {
        #expect(failure.stage == stage)
        #expect(failure.code == code)
    } catch {
        Issue.record("Unexpected failure \(error)")
    }
}

@Test func comparisonRoundTrip() throws {
    let request = try ToolRequest.decode(comparison.utf8)
    let plan = try request.requirements()
    #expect(plan.references == [current, prior])
    #expect(plan.maxCells == 2 && plan.maxOperations == 9)
    let policy = ToolPolicy(tools: [.comparison], readable: [current, prior], maxCells: 2, maxOperations: 9)
    let approved = try request.authorize(policy)
    let result = try approved.evaluate(rates())
    #expect(result.analysis["growth"]?.value == "55.56")
    #expect(result.analysis["growth"]?.precision == .rounded)
    #expect(result.analysis["points"]?.value == "25.00")
    #expect(result.analysis["points"]?.precision == .exact)
    #expect(result.analysis["growth"]?.inputs == ["rates@2/A/bp", "rates@1/A/bp"])
    #expect(result.analysis.operations == 6 && result.analysis.cells == 2)
    #expect(result.affected(by: "rates@1/A/bp") == ["absolute", "points", "growth"])
    #expect(result.affected(by: "rates@3/A/bp").isEmpty)
    let zero = try approved.evaluate(rates("0"))
    #expect(zero.analysis["growth"]?.undefined == .zeroBase)
    #expect(zero.analysis["absolute"]?.value == "7000.00")
    expectFailure(.evaluation, "missingValue") { _ = try approved.evaluate(rates(nil)) }
    expectFailure(.evaluation, "inputDenied") { _ = try approved.evaluate(.init(columns: [:])) }
}

@Test func policyIsExactAndDenyByDefault() throws {
    let request = try ToolRequest.decode(comparison.utf8)
    let both: Set<InputReference> = [current, prior]
    expectFailure(.authorization, "toolDenied") {
        _ = try request.authorize(.init(tools: [.target], readable: both))
    }
    let column = InputReference(ref: "rates@1", column: "bp")
    let stale = InputReference(ref: "rates@0", column: "bp", row: "A")
    let peer = InputReference(ref: "rates@1", column: "bp", row: "B")
    for wrong in [column, stale, peer] {
        expectFailure(.authorization, "inputDenied") {
            _ = try request.authorize(.init(tools: [.comparison], readable: [current, wrong]))
        }
    }
    let summary = ToolRequest.statistics(.init(column, unit: "bp"))
    expectFailure(.authorization, "inputDenied") {
        _ = try summary.authorize(.init(tools: [.statistics], readable: both))
    }
    for (cells, work) in [(1, 9), (2, 8)] {
        expectFailure(.authorization, "workLimit") {
            _ = try request.authorize(.init(tools: [.comparison], readable: both, maxCells: cells, maxOperations: work))
        }
    }
    let repeated = ToolRequest.comparison(.init("flat", basis: .benchmark, current: current,
                                                baseline: current, unit: "bp", metrics: [.growth]))
    let prepared = try repeated.authorize(.init(tools: [.comparison], readable: [current]))
    #expect(prepared.plan.references == [current, current])
    let output = try prepared.evaluate(rates())
    #expect(output.analysis.cells == 2 && output.analysis["growth"]?.inputs.count == 1)
}

@Test func strictBytesAndShape() throws {
    let prefix = #"{"version":1,"tool":"root","arguments":"#
    let valid = #"{"radicand":{"ref":"rates@1","column":"bp","row":"A"},"degree":2}"#
    let cases: [(String, String)] = [
        (#"{"version":1,"\u0076ersion":1}"#, "duplicateKey"),
        (prefix + #"{"degree":1,"degr\u0065e":2}}"#, "duplicateKey"),
        (prefix + #"{"radicand":{"ref":"x","ref":"y"}}}"#, "duplicateKey"),
        (#"{"version":1.0,"tool":"root","arguments":{}}"#, "invalidRequest"),
        (#"{"version":2,"tool":"root","arguments":{}}"#, "unsupportedVersion"),
        (#"{"version":1,"tool":"evaluate","arguments":{}}"#, "unknownTool"),
        (prefix + valid + #","allowed":[]}"#, "invalidRequest"),
        (prefix + valid + "} trailing", "invalidRequest"),
        (prefix + #"{"expr":"2+2"}}"#, "invalidRequest"),
        (prefix + #"{"cash":{"ref":"x","column":"cash"},"currency":"EUR","bracket":{"lower":0,"upper":"1"}}}"#,
         "invalidRequest"),
        (prefix + #"{"radicand":{"ref":"x","column":"cash","row":"A"},"degree":2e0}}"#, "invalidRequest"),
        (String(repeating: "[", count: 25), "nestingLimit"),
        ("[" + Array(repeating: "1", count: 65).joined(separator: ",") + "]", "vectorSize")
    ]
    for (text, code) in cases {
        expectFailure(.decode, code) { _ = try ToolRequest.decode(text.utf8) }
    }
    let limit = comparison + String(repeating: " ", count: 65_536 - comparison.utf8.count)
    #expect(try ToolRequest.decode(limit.utf8).name == .comparison)
    expectFailure(.decode, "byteLimit") { _ = try ToolRequest.decode((limit + " ").utf8) }
    expectFailure(.preflight, "invalidPlan") {
        _ = try ToolRequest.decode((prefix + #"{"radicand":{"ref":"x","column":"x","row":"A"},"degree":13}}"#).utf8)
            .requirements()
    }
    expectFailure(.preflight, "invalidDecimal") {
        _ = try ToolRequest.decode((prefix + #"{"cash":{"ref":"x","column":"cash"},"currency":"EUR","bracket":{"lower":"1e-2","upper":"1"}}}"#).utf8)
            .requirements()
    }
}

@Test func scenarioEditsRequireASeparateGrant() throws {
    let args = """
    {"version":1,"tool":"scenarios","arguments":{
      "model":{"price":{"ref":"shop@1","column":"p","row":"A"},
               "cost":{"ref":"shop@1","column":"c","row":"A"},
               "units":{"ref":"shop@1","column":"q","row":"A"},
               "fixed":{"ref":"shop@1","column":"f","row":"A"},"currency":"EUR"},
      "cases":[{"id":"down","changes":{"units":"80"}}]}}
    """
    let request = try ToolRequest.decode(args.utf8)
    let refs = Set(["p","c","q","f"].map { InputReference(ref: "shop@1", column: $0, row: "A") })
    let quantity = InputReference(ref: "shop@1", column: "q", row: "A")
    expectFailure(.authorization, "overrideDenied") {
        _ = try request.authorize(.init(tools: [.scenarios], readable: refs))
    }
    let approved = try request.authorize(.init(tools: [.scenarios], readable: refs, editable: [quantity]))
    #expect(approved.overrideCoordinates == ["shop@1/A/q"])
    func cell(_ text: String, _ unit: String = "EUR") -> CalculationSnapshot.Column {
        .init(unit: unit, rows: [.init("A", decimal: text)])
    }
    let snapshot = CalculationSnapshot(columns: ["shop@1": [
        "p": cell("10"), "c": cell("6"), "f": cell("300"), "q": cell("100","1")
    ]])
    let result = try approved.evaluate(snapshot)
    #expect(result.analysis["down"]?.value == "20.00")
    #expect(result.analysis["down"]?.assumptions["shop@1/A/q"] == "80 1")
    #expect(result.affected(by: "shop@1/A/q") == ["base", "down.delta"])
    #expect(try approved.evaluate(snapshot).analysis["base"]?.value == "100.00")
}

@Test func rateScenariosCannotWidenAccess() throws {
    let cash = InputReference(ref: "case@1", column: "cash")
    let rate = InputReference(ref: "case@1", column: "rate", row: "base")
    let request = ToolRequest.investment(.init(cash: cash, rate: rate, currency: "EUR", scenarios: ["0.1"]))
    expectFailure(.authorization, "overrideDenied") {
        _ = try request.authorize(.init(tools: [.investment], readable: [cash, rate], editable: [cash]))
    }
    let allowed = try request.authorize(.init(tools: [.investment], readable: [cash, rate], editable: [rate]))
    #expect(allowed.overrideCoordinates == ["case@1/base/rate"])
}

@Test func searchFailureStaysVisible() throws {
    let input = InputReference(ref: "example@1", column: "x", row: "A")
    let request = ToolRequest.root(.radical(input, degree: 2), .init(iterations: 1))
    let approved = try request.authorize(.init(tools: [.root], readable: [input]))
    let output = try approved.evaluate(.init(columns: [
        "example@1": ["x": .init(rows: [.init("A", decimal: "2")])]
    ]))
    let estimate = try #require(output.estimates.first)
    #expect(estimate.termination == .iterationLimit)
    #expect(estimate.value == nil && estimate.precision == nil)
    #expect(output.affected(by: "example@1/A/x") == ["root"])
}

@Test func bridgeUsesColumnGrantsAndExactLineage() throws {
    func column(_ name: String) -> InputReference { .init(ref: "sales@1", column: name) }
    let inputs = Set(["q0","q1","p0","p1"].map(column))
    let request = ToolRequest.bridge(.init(oldUnits: column("q0"), newUnits: column("q1"),
                                           oldPrice: column("p0"), newPrice: column("p1"), currency: "EUR"))
    expectFailure(.authorization, "workLimit") {
        _ = try request.authorize(.init(tools: [.bridge], readable: inputs, maxCells: 127))
    }
    let prepared = try request.authorize(.init(tools: [.bridge], readable: inputs, maxCells: 128, maxOperations: 768))
    func rows(_ standard: String, _ premium: String, _ unit: String = "1") -> CalculationSnapshot.Column {
        .init(unit: unit, rows: [.init("standard", decimal: standard), .init("premium", decimal: premium)])
    }
    let report = try prepared.evaluate(.init(columns: ["sales@1": [
        "q0": rows("80","20"), "q1": rows("30","90"),
        "p0": rows("10","20","EUR"), "p1": rows("9","19","EUR")
    ]]))
    #expect(report.analysis["price"]?.value == "-120.00")
    #expect(report.analysis["residual"]?.value == "0.00")
    #expect(report.analysis["residual"]?.precision == .exact)
    #expect(report.analysis.cells == 8)
    #expect(report.affected(by: "sales@1/premium/p1").contains("price"))
    #expect(!report.affected(by: "sales@1/premium/q0").contains("price"))
}

@Test func invalidWireAssumptionsAndBoundaries() throws {
    let source = #"{"version":1,"tool":"root","arguments":{"radicand":{"ref":"x","column":"x","row":"A"},"degree":2"#
    for (fields, code) in [
        (#","search":{"scale":13}"#, "workLimit"),
        (#","search":{"iterations":97}"#, "workLimit")
    ] {
        expectFailure(.preflight, code) {
            _ = try ToolRequest.decode((source + fields + "}}").utf8).requirements()
        }
    }
    for fields in [#","search":{"scale":1.0}"#, #","search":{"scale":null}"#,
                   #","search":{"iterations":999999999999999999999999}"#, #","data":{"x":"123"}"#] {
        expectFailure(.decode, "invalidRequest") {
            _ = try ToolRequest.decode((source + fields + "}}").utf8)
        }
    }
    let approve = try ToolRequest.decode(comparison.utf8)
        .authorize(.init(tools: [.comparison], readable: [current, prior]))
    expectFailure(.evaluation, "unitMismatch") {
        _ = try approve.evaluate(.init(columns: ["rates@2": ["bp": .init(unit: "pp", rows: [.init("A", decimal: "70")])]]))
    }
}

@Test func exactBridgeRequiresTheSameHostGrantsAndWork() throws {
    let refs = ["q0", "q1", "p0", "p1"].map { InputReference(ref: "sales@1", column: $0) }
    let request = ToolRequest.bridge(.init(oldUnits: refs[0], newUnits: refs[1],
                                           oldPrice: refs[2], newPrice: refs[3], currency: "EUR"))
    for (policy, code) in [
        (ToolPolicy(tools: [], readable: Set(refs)), "toolDenied"),
        (ToolPolicy(tools: [.bridge], readable: Set(refs.dropLast())), "inputDenied"),
        (ToolPolicy(tools: [.bridge], readable: Set(refs), maxCells: 127), "workLimit"),
        (ToolPolicy(tools: [.bridge], readable: Set(refs), maxOperations: 767), "workLimit")
    ] {
        expectFailure(.authorization, code) { _ = try request.authorizeExactBridge(policy) }
        expectFailure(.authorization, code) { _ = try request.authorize(policy) }
    }
    let policy = ToolPolicy(tools: [.bridge], readable: Set(refs), maxCells: 128, maxOperations: 768)
    let approved = try request.authorizeExactBridge(policy)
    #expect(approved.plan.references == refs)
    expectFailure(.evaluation, "inputDenied") { _ = try approved.evaluate(.init(columns: [:])) }
    expectFailure(.authorization, "toolDenied") {
        _ = try ToolRequest.decode(comparison.utf8).authorizeExactBridge(policy)
    }
    expectFailure(.decode, "invalidRequest") {
        _ = try ToolRequest.decode(#"{"version":1,"tool":"bridge","arguments":{},"exact":true}"#.utf8)
    }
    func evaluate(_ a: String) throws -> ExactBridgeReport {
        let q = CalculationSnapshot.Column(rows: [.init("A", decimal: "2"), .init("B", decimal: "1")])
        let p = CalculationSnapshot.Column(unit: "EUR", rows: [.init("A", decimal: a), .init("B", decimal: "4")])
        return try approved.evaluate(.init(columns: ["sales@1": ["q0": q, "q1": q, "p0": p, "p1": p]]))
    }
    let mean = try #require(evaluate("3")["oldAverage"])
    #expect(mean.fraction?.numerator == "10" && mean.fraction?.denominator == "3")
    #expect(mean.display.value == "3.33" && mean.display.precision == .rounded)
    #expect(mean.display.inputs == ["sales@1/A/q0", "sales@1/B/q0", "sales@1/A/p0", "sales@1/B/p0"])
    expectFailure(.evaluation, "invalidDecimal") { _ = try evaluate(String(repeating: "1", count: 25)) }
}

@Test func totalsGrantIsBoundToBothRevisions() throws {
    func key(_ version: String, _ column: String) -> InputReference {
        .init(ref: version, column: column)
    }
    let refs = [key("sales@1","q"), key("sales@2","q"), key("sales@1","r"), key("sales@2","r")]
    let bridge = RevenueBridge(oldUnits: refs[0], newUnits: refs[1],
                               oldRevenue: refs[2], newRevenue: refs[3], currency: "EUR")
    let request = ToolRequest.bridge(bridge)
    let policy = ToolPolicy(tools: [.bridge], readable: Set(refs), maxCells: 128, maxOperations: 768)
    let grant = try request.authorizeExactBridge(policy)
    let plan = try bridge.requirements()
    #expect(grant.plan.references == refs && plan.references == refs)
    #expect(grant.plan.method == plan.method && grant.plan.maxOperations == plan.maxOperations)
    let columns: [String: CalculationSnapshot.Column] = [
        "q": .init(rows: [.init("A", decimal: "3")]),
        "r": .init(unit: "EUR", rows: [.init("A", decimal: "100")])
    ]
    let snapshot = CalculationSnapshot(columns: ["sales@1": columns, "sales@2": columns])
    let authorized = try grant.evaluate(snapshot)
    let direct = try bridge.evaluateExact(snapshot)
    let display = try request.authorize(policy).evaluate(snapshot).analysis
    #expect(direct.operations == authorized.operations && display.operations == direct.operations)
    #expect(direct.cells == 4 && authorized.cells == 4 && display.cells == 4)
    #expect(authorized["price"]?.display.inputs == ["sales@1/A/q","sales@2/A/q","sales@1/A/r","sales@2/A/r"])
    #expect(authorized["newRevenue"]?.fraction?.numerator == "100")
    expectFailure(.evaluation, "inputDenied") {
        _ = try grant.evaluate(.init(columns: ["sales@1": columns]))
    }
    for (limits, code) in [
        (ToolPolicy(tools: [.bridge], readable: Set(refs.dropFirst())), "inputDenied"),
        (ToolPolicy(tools: [.bridge], readable: Set(refs), maxOperations: 767), "workLimit"),
        (ToolPolicy(tools: [.bridge], readable: Set(refs), maxCells: 127), "workLimit")
    ] {
        expectFailure(.authorization, code) { _ = try request.authorizeExactBridge(limits) }
        expectFailure(.authorization, code) { _ = try request.authorize(limits) }
    }
    let ambiguous = """
    {"version":1,"tool":"bridge","arguments":{
    "oldUnits":{"ref":"sales@1","column":"q"},"newUnits":{"ref":"sales@2","column":"q"},
    "oldPrice":{"ref":"sales@1","column":"p"},"newPrice":{"ref":"sales@2","column":"p"},
    "oldRevenue":{"ref":"sales@1","column":"r"},"currency":"EUR"}}
    """
    expectFailure(.decode, "invalidRequest") { _ = try ToolRequest.decode(ambiguous.utf8) }
}
