import Calculation
import CalculationTool
import Testing

@Test func businessToolsNeedTheirOwnGrant() throws {
    let input = InputReference(ref: "case@1", column: "x")
    let request = BusinessToolRequest.concentration(.init(input, unit: "EUR"))
    func denied(_ code: String, _ policy: BusinessPolicy) {
        expectFailure(.authorization, code) { _ = try request.authorize(policy) }
    }
    // A full v1 grant does not open any of the new tools.
    denied("toolDenied", .init(allowed: [.loan], access: .init(tools: Set(ToolName.allCases), readable: [input])))
    denied("inputDenied", .init(allowed: [.concentration], access: .init(tools: [], readable: [])))
    denied("workLimit", .init(allowed: [.concentration], access: .init(tools: [], readable: [input], maxCells: 63)))

    let prepared = try request.authorize(.init(allowed: [.concentration], access: .init(tools: [], readable: [input])))
    let snapshot = CalculationSnapshot(columns: ["case@1": ["x": .init(unit: "EUR", rows: [.init("a", decimal: "3"), .init("b", decimal: "1")])]])
    #expect(prepared.tool == .concentration && prepared.plan.references == [input])
    #expect(try prepared.evaluate(snapshot)["hhi"]?.value == "6250.00")
    expectFailure(.evaluation, "inputDenied") { _ = try prepared.evaluate(.init(columns: [:])) }
    expectFailure(.preflight, "invalidPlan") {
        _ = try BusinessToolRequest.ratios(.init(revision: "case@1", period: "p", items: [], currency: "EUR")).requirements()
    }
}

@Test func simulationNeedsEveryCellAndItsWork() throws {
    func cell(_ row: String) -> InputReference { .init(ref: "case@1", column: "x", row: row) }
    let request = BusinessToolRequest.monteCarlo(.init([.init("x", unit: "EUR", .uniform(low: cell("low"), high: cell("high")))],
                                                       terms: [.init(["x"])], unit: "EUR", trials: 2000, seed: 1))
    #expect(Set(BusinessTool.allCases.map(\.rawValue)).count == 14)
    func denied(_ code: String, _ allowed: Set<BusinessTool>, _ access: ToolPolicy) {
        expectFailure(.authorization, code) { _ = try request.authorize(.init(allowed: allowed, access: access)) }
    }
    let both: Set = [cell("low"), cell("high")]
    denied("toolDenied", Set(BusinessTool.allCases).subtracting([.monteCarlo]), .init(tools: [], readable: both))
    denied("inputDenied", [.monteCarlo], .init(tools: [], readable: [cell("low")]))
    denied("workLimit", [.monteCarlo], .init(tools: [], readable: both, maxOperations: 2000))
    let prepared = try request.authorize(.init(allowed: [.monteCarlo], access: .init(tools: [], readable: both)))
    let snapshot = CalculationSnapshot(columns: ["case@1": ["x": .init(unit: "EUR", rows: [.init("low", decimal: "1"), .init("high", decimal: "3")])]])
    #expect(try prepared.evaluate(snapshot)["expected"]?.value == "2.00")
}
