/// Arc elasticities and a linear demand from observed prices and quantities.
public struct PriceElasticity: Sendable {
    public let prices, quantities: InputReference
    public let currency, quantityUnit: String
    /// Variable cost per unit, for the profit-maximizing price.
    public let unitCost: InputReference?
    public let scale: Int

    public init(prices: InputReference, quantities: InputReference, currency: String, quantityUnit: String = "1",
                unitCost: InputReference? = nil, scale: Int = 2) {
        self.prices = prices
        self.quantities = quantities
        self.currency = currency
        self.quantityUnit = quantityUnit
        self.unitCost = unitCost
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        guard isCurrency(currency), prices.row == nil, quantities.row == nil, prices.ref == quantities.ref, prices.column != quantities.column,
              (1...128).contains(quantityUnit.utf8.prefix(129).count), unitCost?.ref ?? prices.ref == prices.ref,
              unitCost == nil || unitCost?.row != nil else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("priceElasticity.v1", [prices, quantities] + (unitCost.map { [$0] } ?? []),
                                ["ascendingOrder", "arcElasticity", "leastSquares", "vertex"],
                                ["currency": currency, "quantityUnit": quantityUnit, "elasticity": "midpoint form between neighboring prices",
                                 "demand": "linear in price, least squares", "causality": "observed association only"],
                                cells: unitCost == nil ? 64 : 65, work: 4000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let ids = try snapshot.selection(prices).rows.map(\.id)
        guard (2...32).contains(ids.count) else { throw AnalysisError.domain }
        let p = try run.read(snapshot, prices, unit: currency), q = try run.read(snapshot, quantities, unit: quantityUnit, rows: ids)
        guard p.allSatisfy({ $0.number.isPositive }), q.allSatisfy({ !$0.number.isNegative }) else { throw AnalysisError.domain }
        let order = Array(try run.descending(p).reversed())
        let one = try run.number("1"), two = try run.number("2")
        for index in order { try run.emit("revenue." + ids[index], p[index] * q[index], currency) }
        for (low, high) in zip(order, order.dropFirst()) {
            let step = try p[high] - p[low], volume = try q[high] + q[low]
            guard !step.number.isZero else { throw AnalysisError.domain }
            let id = "elasticity." + ids[high], from = ["from": ids[low]]
            guard !volume.number.isZero else {
                try run.emit(id, volume, "1", undefined: .zeroBase, notes: from)
                continue
            }
            let value = try (q[high] - q[low]) * (p[high] + p[low]) / (volume * step)
            let size = value.number.isNegative ? try run.number("0") - value : value
            let reaction = try (size - one).number
            try run.emit(id, value, "1", notes: from.merging(["demand": reaction.isZero ? "unit" : reaction.isNegative ? "inelastic" : "elastic"]) { $1 })
        }

        let count = try run.number(String(p.count))
        let meanPrice = try run.sum(p) / count, meanQuantity = try run.sum(q) / count
        let spread = try run.sum(p.map { try ($0 - meanPrice) * ($0 - meanPrice) })
        let slope = try run.sum(zip(p, q).map { try ($0 - meanPrice) * ($1 - meanQuantity) }) / spread
        let intercept = try meanQuantity - slope * meanPrice
        try run.emit("slope", slope, "\(quantityUnit) per \(currency)")
        try run.emit("intercept", intercept, quantityUnit)
        try run.emit("meanElasticity", meanQuantity.number.isZero ? meanQuantity : slope * meanPrice / meanQuantity, "1",
                     undefined: meanQuantity.number.isZero ? .zeroBase : nil)
        let falling = slope.number.isNegative
        // Demand a + bp is zero at -a/b. Revenue peaks halfway there, profit halfway between that price and the unit cost.
        let ceiling = try falling ? (run.number("0") - intercept) / slope : slope
        func best(_ name: String, _ cost: Amount) throws {
            guard falling, try !cost.number.isAtLeast(ceiling.number) else {
                try run.emit(name + "Price", ceiling.including([cost]), currency, undefined: .unreachable)
                return
            }
            let price = try (ceiling + cost) / two, volume = try intercept + slope * price
            let inside = try price.number.isAtLeast(p[order[0]].number) && p[order[order.count - 1]].number.isAtLeast(price.number)
            try run.emit(name + "Price", price, currency, notes: ["observed": inside ? "inside the observed prices" : "outside the observed prices"])
            try run.emit(name + "Quantity", volume, quantityUnit)
            try run.emit("maximum" + name.prefix(1).uppercased() + name.dropFirst(), (price - cost) * volume, currency)
        }
        try best("revenue", run.number("0"))
        if let unitCost {
            let cost = try run.read(snapshot, unitCost, unit: currency)[0]
            guard !cost.number.isNegative else { throw AnalysisError.domain }
            try best("profit", cost)
        }
        return run.report
    }
}
