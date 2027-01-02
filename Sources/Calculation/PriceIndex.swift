/// Laspeyres, Paasche and Fisher indices of one basket in two periods.
public struct PriceIndex: Sendable {
    public let oldPrices, newPrices, oldQuantities, newQuantities: InputReference
    public let currency, quantityUnit: String
    public let scale: Int

    public init(oldPrices: InputReference, newPrices: InputReference, oldQuantities: InputReference, newQuantities: InputReference,
                currency: String, quantityUnit: String = "1", scale: Int = 2) {
        self.oldPrices = oldPrices
        self.newPrices = newPrices
        self.oldQuantities = oldQuantities
        self.newQuantities = newQuantities
        self.currency = currency
        self.quantityUnit = quantityUnit
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let references = [oldPrices, newPrices, oldQuantities, newQuantities]
        guard isCurrency(currency), references.allSatisfy({ $0.row == nil }), Set(references).count == 4,
              (1...128).contains(quantityUnit.utf8.prefix(129).count) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("priceIndex.v1", references, ["laspeyres", "paasche", "fisher", "valueIndex"],
                                ["currency": currency, "quantityUnit": quantityUnit, "base": "old period = 100",
                                 "basket": "the same rows in both periods"], cells: 128, work: 4000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let ids = try snapshot.selection(oldPrices).rows.map(\.id)
        guard (1...32).contains(ids.count) else { throw AnalysisError.domain }
        let p0 = try run.read(snapshot, oldPrices, unit: currency), p1 = try run.read(snapshot, newPrices, unit: currency, rows: ids)
        let q0 = try run.read(snapshot, oldQuantities, unit: quantityUnit, rows: ids)
        let q1 = try run.read(snapshot, newQuantities, unit: quantityUnit, rows: ids)
        guard (p0 + p1 + q0 + q1).allSatisfy({ !$0.number.isNegative }) else { throw AnalysisError.domain }
        func value(_ p: [Amount], _ q: [Amount]) throws -> Amount { try run.sum(zip(p, q).map { try $0 * $1 }) }
        let old = try value(p0, q0), new = try value(p1, q1), repriced = try value(p1, q0), deflated = try value(p0, q1)
        let hundred = try run.number("100")
        try run.emit("oldValue", old, currency)
        try run.emit("newValue", new, currency)
        try run.emit("deflatedValue", deflated, currency, notes: ["basis": "new quantities at old prices"])
        func index(_ id: String, _ a: Amount, _ b: Amount) throws -> Amount? {
            guard !b.number.isZero else { try run.emit(id, b, "index", undefined: .zeroBase); return nil }
            let ratio = try a / b
            try run.emit(id, ratio * hundred, "index")
            return ratio
        }
        let total = try index("valueIndex", new, old)
        let lp = try index("laspeyresPrice", repriced, old), pp = try index("paaschePrice", new, deflated)
        let lq = try index("laspeyresQuantity", deflated, old), pq = try index("paascheQuantity", new, repriced)
        func fisher(_ id: String, _ a: Amount?, _ b: Amount?) throws {
            guard let a, let b else { try run.emit(id, old.including([deflated, repriced]), "index", undefined: .zeroBase); return }
            try run.emit(id, run.rootValue(a * b * hundred * hundred, degree: 2), "index")
        }
        try fisher("fisherPrice", lp, pp)
        try fisher("fisherQuantity", lq, pq)
        guard let total, let lp, let pq else { return run.report }
        for (row, id) in ids.enumerated() {
            try run.emit("contribution." + id, (p1[row] - p0[row]) * q0[row] / old * hundred, "pp")
        }
        try run.emit("residual", (lp * pq - total) * hundred, "index")
        return run.report
    }
}
