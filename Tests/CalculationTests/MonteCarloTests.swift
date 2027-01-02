@testable import Calculation
import Foundation
import Testing

private let inputs: [SimulationInput] = [
    .init("units", unit: "pieces", .triangular(low: ref("units", "low"), mode: ref("units", "mode"), high: ref("units", "high"))),
    .init("price", unit: "EUR", .uniform(low: ref("price", "low"), high: ref("price", "high"))),
    .init("cost", unit: "EUR", .normal(mean: ref("cost", "mode"), deviation: ref("cost", "high"))),
    .init("fixed", unit: "EUR", .fixed(ref("fixed", "mode")))]
private let profit: [SimulationTerm] = [.init(["units", "price"]), .init(["units", "cost"], subtracted: true), .init(["fixed"], subtracted: true)]
private func table(_ changed: [String: [String]] = [:]) -> CalculationSnapshot {
    let values = ["units": ["800", "1000", "1500"], "price": ["11", "0", "13"], "cost": ["0", "7", "0.5"], "fixed": ["0", "4000", "0"]].merging(changed) { $1 }
    return data(Dictionary(uniqueKeysWithValues: values.map { ($0, column($1, $0 == "units" ? "pieces" : "EUR", ids: ["low", "mode", "high"])) }))
}
private func number(_ report: AnalysisReport, _ id: String) throws -> Double { try #require(report[id]?.value.flatMap(Double.init)) }

@Test func simulationIsReproducibleAndNearTheExactMean() throws {
    let request = MonteCarlo(inputs, terms: profit, unit: "EUR", thresholds: ["0", "1500"], seed: 42)
    let r = try request.evaluate(table())
    // Means 1100, 12, 7: 1100 · 5 − 4000 = 1500.
    #expect(r["expected"]?.value == "1500.00" && r["expected"]?.precision == .exact)
    #expect(abs(try number(r, "mean") - 1500) < 4 * (try number(r, "standardError")))
    // Var(XY) = Var X · Var Y + Var X · E[Y]² + Var Y · E[X]², with Var X = 21666.67 and Var Y = 1/3 + 1/4.
    let x = 65_000.0 / 3, y = 7.0 / 12, deviation = (x * y + x * 25 + y * 1_210_000).squareRoot()
    #expect(abs(try number(r, "standardDeviation") / deviation - 1) < 0.03)
    let ordered = try ["minimum"] + MonteCarlo.percentiles.map { "percentile.\($0)" } + ["maximum"]
    #expect(try ordered.map { try number(r, $0) } == ordered.map { try number(r, $0) }.sorted())
    #expect(try number(r, "correlation.price") > 0 && number(r, "correlation.cost") < 0 && r["correlation.fixed"] == nil)
    #expect(r["mean"]?.assumptions["basis"] == "simulated" && r["mean"]?.precision == .rounded && r["mean"]?.inputs.count == 8)
    #expect(r["probabilityBelow.0"]?.assumptions["threshold"] == "0" && r.plan.assumptions["seed"] == "42")
    #expect(r.operations <= r.plan.maxOperations)

    let again = try request.evaluate(table())
    #expect(r.results.map(\.value) == again.results.map(\.value))
    let other = try MonteCarlo(inputs, terms: profit, unit: "EUR", seed: 43).evaluate(table())
    #expect(r["mean"]?.value != other["mean"]?.value)
    // Another input keeps the draws of the existing ones.
    let more = try MonteCarlo(inputs + [.init("extra", unit: "EUR", .fixed(ref("fixed", "low")))], terms: profit + [.init(["extra"])], unit: "EUR", seed: 42).evaluate(table())
    #expect(more["mean"]?.value == r["mean"]?.value)
}

@Test func simulationParts() throws {
    // Published reference outputs of SplitMix64 for seed 1234567.
    var generator = SplitMix64(state: 1_234_567)
    #expect([generator.next(), generator.next(), generator.next()] == [6_457_827_717_110_365_317, 3_203_168_211_198_807_973, 9_817_491_932_198_370_423])
    for x in [1e-300, 1e-9, 0.1, 0.5, 0.999999, 1, 2.5] {
        #expect(abs(naturalLogarithm(x) - log(x)) <= 1e-15 * max(1, abs(log(x))))
    }
    let run = try AnalysisRun(MonteCarlo(inputs, terms: profit, unit: "EUR", seed: 1).requirements())
    #expect(try ["0.12", "-1.50", "2.00", "12"] == [run.decimal(0.125, scale: 2), run.decimal(-1.5, scale: 2), run.decimal(2, scale: 2), run.decimal(12, scale: 0)])
    #expect(try run.decimal(-0.001, scale: 2) == "0.00")
    #expect(throws: CalculationError.numericLimit) { try run.decimal(1e17, scale: 2) }
}

@Test func simulationRefusals() throws {
    func invalid(_ inputs: [SimulationInput], _ terms: [SimulationTerm], trials: Int = 1000, as error: AnalysisError = .invalidPlan) {
        #expect(throws: error) { try MonteCarlo(inputs, terms: terms, unit: "EUR", trials: trials, seed: 1).requirements() }
    }
    invalid(inputs, [.init(["units", "price"])])
    invalid(inputs, profit + [.init(["unknown"])])
    invalid(inputs, profit + [.init(["price", "price"])])
    invalid(inputs + [inputs[0]], profit)
    invalid(inputs, profit, trials: 999, as: .workLimit)
    invalid(inputs, profit, trials: 40_001, as: .workLimit)
    for changed in [["price": ["13", "0", "11"]], ["units": ["800", "700", "1500"]], ["cost": ["0", "7", "0"]]] {
        #expect(throws: AnalysisError.domain) { try MonteCarlo(inputs, terms: profit, unit: "EUR", seed: 1).evaluate(table(changed)) }
    }
    let constant = try MonteCarlo([inputs[3]], terms: [.init(["fixed"])], unit: "EUR", trials: 1000, seed: 1).evaluate(table())
    #expect(constant["standardDeviation"]?.value == "0.00" && constant["percentile.5"]?.value == "4000.00")
}
