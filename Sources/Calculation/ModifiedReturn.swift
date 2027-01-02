/// Modified internal rate of return of an evenly spaced cash flow.
public struct ModifiedReturn: Sendable {
    public let cash, finance, reinvestment: InputReference
    public let currency: String
    public let scale: Int

    public init(cash: InputReference, finance: InputReference, reinvestment: InputReference, currency: String, scale: Int = 2) {
        self.cash = cash
        self.finance = finance
        self.reinvestment = reinvestment
        self.currency = currency
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        guard isCurrency(currency), cash.row == nil, finance.row != nil, reinvestment.row != nil, finance != reinvestment,
              [finance, reinvestment].allSatisfy({ $0.ref == cash.ref && $0.column != cash.column }) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("modifiedReturn.v1", [cash, finance, reinvestment], ["discount", "compound", "root"],
                                ["currency": currency, "timing": "period-end from t0", "outflows": "discounted to t0 at the finance rate",
                                 "inflows": "compounded to the last period at the reinvestment rate"], cells: 43, work: 20000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let ids = try snapshot.selection(cash).rows.map(\.id)
        guard (2...41).contains(ids.count), ids == ids.indices.map({ "t\($0)" }) else { throw CalculationError.cashPeriods }
        let flows = try run.read(snapshot, cash, unit: currency), one = try run.number("1"), zero = try run.number("0")
        let down = try one + run.read(snapshot, finance, unit: "1")[0], up = try one + run.read(snapshot, reinvestment, unit: "1")[0]
        guard down.number.isPositive, up.number.isPositive else { throw CalculationError.invalidRate }
        var present = zero, future = zero
        for flow in flows.reversed() { present = try run.gridded(present / down) + (flow.number.isNegative ? zero - flow : zero) }
        for flow in flows { future = try run.gridded(future * up) + (flow.number.isNegative ? zero : flow) }
        // The result depends on every sign, also on flows that enter only one of the two sums.
        present = present.including(flows)
        future = future.including(flows)
        try run.emit("presentOutflows", present, currency)
        try run.emit("futureInflows", future, currency)
        guard !present.number.isZero else {
            try run.emit("modifiedReturn", present.including([future]), "%", undefined: .zeroBase)
            return run.report
        }
        let root = try run.rootValue(future / present, degree: flows.count - 1)
        try run.emit("modifiedReturn", (root - one) * run.number("100"), "%")
        return run.report
    }
}
