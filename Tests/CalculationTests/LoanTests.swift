import Calculation
import Testing

private func loan(_ principal: String, _ rate: String, _ repayment: Repayment, years: Int, per: Int = 1,
                  initial: String = "0.02") throws -> AnalysisReport {
    try Loan(principal: ref("p", "r0"), rate: ref("i", "r0"), currency: "EUR", repayment: repayment, years: years, paymentsPerYear: per)
        .evaluate(data(["p": column([principal], "EUR"), "i": column([rate]), "t": column([initial])]))
}

@Test func annuityOverTwoYears() throws {
    // 2100 at 10%: payment 2100 · 0.1 · 1.21 / 0.21 = 1210. Interest 210, then 110.
    let r = try loan("2100", "0.1", .annuity, years: 2)
    let expected = ["payment": "1210.00", "interest.year1": "210.00", "principal.year1": "1000.00", "balance.year1": "1100.00",
                    "interest.year2": "110.00", "balance.year2": "0.00", "totalInterest": "320.00", "totalPaid": "2420.00",
                    "remainingBalance": "0.00", "residual": "0.00", "payments": "2", "effectiveRate": "10.00"]
    for (id, value) in expected { #expect(r[id]?.value == value, "\(id)") }
}

@Test func otherSchedules() throws {
    // Interest 100, 75, 50, 25.
    #expect(try loan("1000", "0.1", .equalPrincipal, years: 4)["totalInterest"]?.value == "250.00")
    let bullet = try loan("1000", "0.1", .bullet, years: 4)
    #expect(bullet["totalInterest"]?.value == "400.00" && bullet["lastPayment"]?.value == "1100.00")
    #expect(bullet["balance.year3"]?.value == "1000.00")
    // 1000 in three parts: 333.33 + 333.33 + 333.34.
    let parts = try loan("1000", "0", .equalPrincipal, years: 3)
    #expect(parts["principal.year1"]?.value == "333.33" && parts["lastPayment"]?.value == "333.34")
}

@Test func initialRepaymentLeavesABalance() throws {
    // 3% interest and 2% repayment: 5000 a year on 100000. Repaid 2000, then 2060.
    let r = try loan("100000", "0.03", .initialRepayment(ref("t", "r0")), years: 2)
    #expect(r["payment"]?.value == "5000.00" && r["remainingBalance"]?.value == "95940.00")
    // A high rate clears the loan before the term ends.
    let fast = try loan("100", "0", .initialRepayment(ref("t", "r0")), years: 5, initial: "0.4")
    #expect(fast["payments"]?.value == "3" && fast["lastPayment"]?.value == "20.00" && fast["interest.year4"] == nil)
}

@Test func longMonthlyTerm() throws {
    let r = try loan("300000", "0.035", .annuity, years: 40, per: 12)
    #expect(r["payments"]?.value == "480" && r["remainingBalance"]?.value == "0.00" && r["residual"]?.value == "0.00")
    #expect(r.operations <= r.plan.maxOperations)
}

@Test func loanRefusals() throws {
    for (principal, rate) in [("0", "0.1"), ("-5", "0.1"), ("100", "-0.01"), ("100", "3.5"), ("100.005", "0.1")] {
        #expect(throws: AnalysisError.domain) { try loan(principal, rate, .annuity, years: 2) }
    }
    #expect(throws: AnalysisError.invalidPlan) { try loan("1", "0", .annuity, years: 41) }
    #expect(throws: AnalysisError.invalidPlan) { try loan("1", "0", .annuity, years: 1, per: 3) }
    #expect(throws: AnalysisError.domain) { try loan("100", "0.1", .initialRepayment(ref("t", "r0")), years: 1, initial: "0") }
}
