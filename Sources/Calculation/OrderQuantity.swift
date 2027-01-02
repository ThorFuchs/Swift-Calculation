/// Economic order quantity with constant demand and immediate delivery of each lot.
public struct OrderQuantity: Sendable {
    /// Yearly demand, cost per order and yearly holding cost per unit.
    public let demand, orderCost, holdingCost: InputReference
    public let currency: String
    /// Quantity ordered today, for comparison.
    public let current: InputReference?
    /// Calendar days from order to delivery, and units kept in reserve.
    public let leadDays, safetyStock: InputReference?
    public let scale: Int

    public init(demand: InputReference, orderCost: InputReference, holdingCost: InputReference, currency: String,
                current: InputReference? = nil, leadDays: InputReference? = nil, safetyStock: InputReference? = nil, scale: Int = 2) {
        self.demand = demand
        self.orderCost = orderCost
        self.holdingCost = holdingCost
        self.currency = currency
        self.current = current
        self.leadDays = leadDays
        self.safetyStock = safetyStock
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let references = [demand, orderCost, holdingCost] + [current, leadDays, safetyStock].compactMap { $0 }
        guard isCurrency(currency), references.allSatisfy({ $0.row != nil && $0.ref == demand.ref }), Set(references).count == references.count,
              safetyStock == nil || leadDays != nil else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("orderQuantity.v1", references, ["squareRoot", "lotComparison"],
                                ["currency": currency, "year": "365 days", "cost": "ordering and holding, without the purchase price",
                                 "holding": "half a lot on average", "excluded": "quantity discounts, uncertain demand, shortages"],
                                cells: references.count, work: 3000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        func read(_ input: InputReference, _ unit: String) throws -> Amount { try run.read(snapshot, input, unit: unit)[0] }
        let units = try read(demand, "1"), order = try read(orderCost, currency), holding = try read(holdingCost, currency)
        guard units.number.isPositive, order.number.isPositive, holding.number.isPositive else { throw AnalysisError.domain }
        let one = try run.number("1"), two = try run.number("2"), year = try run.number("365")
        func cost(_ lot: Amount) throws -> Amount { try units / lot * order + lot / two * holding }
        let square = try two * units * order / holding
        let best = try run.rootValue(square, degree: 2)
        try run.emit("quantity", best, "1")
        try run.emit("ordersPerYear", units / best, "1")
        try run.emit("daysBetweenOrders", best / units * year, "days")
        try run.emit("cost", cost(best), currency)
        // Cost is convex, so the best whole lot is a neighbor of the root.
        var lot = try Amount(run: run, number: best.number.latticeIndex(up: false)).including([best])
        lot.steps.insert(try run.charge())
        let above = try lot + one
        if try lot.number.isZero || !cost(above).number.isAtLeast(cost(lot).number) { lot = above }
        let lotCost = try cost(lot)
        try run.emit("lot", lot, "1", scale: 0)
        try run.emit("lotCost", lotCost, currency)
        if let current {
            let quantity = try read(current, "1")
            guard quantity.number.isPositive else { throw AnalysisError.domain }
            let today = try cost(quantity)
            try run.emit("currentCost", today, currency)
            try run.emit("saving", today - lotCost, currency)
        }
        if let leadDays {
            let days = try read(leadDays, "days"), reserve = try safetyStock.map { try read($0, "1") } ?? run.number("0")
            guard !days.number.isNegative, !reserve.number.isNegative else { throw AnalysisError.domain }
            try run.emit("reorderPoint", units * days / year + reserve, "1")
        }
        return run.report
    }
}
