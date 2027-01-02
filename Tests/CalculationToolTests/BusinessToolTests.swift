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
