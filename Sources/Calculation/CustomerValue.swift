/// Discounted margin of an average customer with constant retention, against the cost of winning that customer.
public struct CustomerValue: Sendable {
    /// Contribution margin per period, and retention and discount rate as fractions per period.
    public let margin, retention, discount, acquisition: InputReference
    public let currency: String
    public let periods: Int
    public let scale: Int

    public init(margin: InputReference, retention: InputReference, discount: InputReference, acquisition: InputReference,
                currency: String, periods: Int = 10, scale: Int = 2) {
        self.margin = margin
        self.retention = retention
        self.discount = discount
        self.acquisition = acquisition
        self.currency = currency
        self.periods = periods
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let references = [margin, retention, discount, acquisition]
        guard isCurrency(currency), references.allSatisfy({ $0.row != nil && $0.ref == margin.ref }), Set(references).count == 4,
              (1...60).contains(periods) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("customerValue.v1", references, ["survival", "discount", "geometricSeries"],
                                ["currency": currency, "periods": String(periods), "timing": "margin at period end, everyone active in period 1",
                                 "behavior": "margin and retention stay constant"], cells: 4, work: 1000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let gain = try run.read(snapshot, margin, unit: currency)[0], stay = try run.read(snapshot, retention, unit: "1")[0]
        let rate = try run.read(snapshot, discount, unit: "1")[0], cost = try run.read(snapshot, acquisition, unit: currency)[0]
        let one = try run.number("1")
        guard !gain.number.isNegative, !stay.number.isNegative, try one.number.isAtLeast(stay.number),
              !rate.number.isNegative, !cost.number.isNegative else { throw AnalysisError.domain }
        let factor = try one + rate, decay = try run.gridded(stay / factor)
        var active = try gain / factor, value = try run.number("0"), recovered: Amount?
        for period in 1...periods {
            value = try value + active
            try run.emit("value.period\(period)", value, currency)
            if recovered == nil, try value.number.isAtLeast(cost.number) { recovered = try run.number(String(period)).including([value, cost]) }
            active = try run.gridded(active * decay)
        }
        try run.emit("value", value, currency)
        try run.emit("netValue", value - cost, currency)
        try run.emit("valueToCost", cost.number.isZero ? cost.including([value]) : value / cost, "1", undefined: cost.number.isZero ? .zeroBase : nil)
        try run.emit("payback", recovered ?? value.including([cost]), "period", scale: 0, undefined: recovered == nil ? .unreachable : nil)
        let churn = try one - stay, spread = try factor - stay
        try run.emit("lifetime", churn.number.isZero ? churn : one / churn, "period", undefined: churn.number.isZero ? .unreachable : nil)
        try run.emit("unlimitedValue", spread.number.isZero ? spread.including([gain]) : gain / spread, currency,
                     undefined: spread.number.isZero ? .unreachable : nil)
        return run.report
    }
}
