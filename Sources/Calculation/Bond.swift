public enum BondBasis: Sendable {
    /// Nominal yearly yield as a fraction, compounded with every coupon.
    case yield(InputReference)
    /// Clean price on a coupon date, in the currency of the face value.
    case price(InputReference)
}

/// Price, yield, duration and convexity of a fixed-coupon bond on a coupon date.
public struct Bond: Sendable {
    public let face, coupon: InputReference
    public let basis: BondBasis
    public let currency: String
    public let years: Int
    public let couponsPerYear: Int
    public let scale: Int

    public init(face: InputReference, coupon: InputReference, basis: BondBasis, currency: String, years: Int,
                couponsPerYear: Int = 1, scale: Int = 2) {
        self.face = face
        self.coupon = coupon
        self.basis = basis
        self.currency = currency
        self.years = years
        self.couponsPerYear = couponsPerYear
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let (third, label) = switch basis {
        case .yield(let input): (input, "yield")
        case .price(let input): (input, "price")
        }
        let references = [face, coupon, third]
        guard isCurrency(currency), references.allSatisfy({ $0.row != nil && $0.ref == face.ref }), Set(references).count == 3,
              (1...40).contains(years), [1, 2, 4].contains(couponsPerYear) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("bond.v1", references, ["presentValue", "bisection", "duration", "convexity"],
                                ["currency": currency, "basis": label, "years": String(years), "couponsPerYear": String(couponsPerYear),
                                 "yield": "nominal per year, compounded per coupon", "search": "-0.1...1, width 1e-14",
                                 "excluded": "accrued interest, day count, credit risk"], cells: 3, work: 12000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let nominal = try run.read(snapshot, face, unit: currency)[0], rate = try run.read(snapshot, coupon, unit: "1")[0]
        let one = try run.number("1"), zero = try run.number("0"), two = try run.number("2"), hundred = try run.number("100")
        guard nominal.number.isPositive, !rate.number.isNegative, try one.number.isAtLeast(rate.number) else { throw AnalysisError.domain }
        let per = try run.number(String(couponsPerYear)), count = years * couponsPerYear
        let payment = try nominal * rate / per, low = try run.number("-0.1")

        /// Annuity formula, because the search evaluates it many times.
        func price(_ yield: Amount) throws -> Amount {
            let periodic = try run.gridded(yield / per, 24)
            guard !periodic.number.isZero else { return try payment * run.number(String(count)) + nominal }
            let growth = try run.power(one + periodic, count, places: 30)
            return try run.gridded((payment / periodic * (growth - one) + nominal) / growth, 30)
        }
        let yield: Amount
        switch basis {
        case .yield(let input):
            yield = try run.read(snapshot, input, unit: "1")[0]
            guard try yield.number.isAtLeast(low.number), try one.number.isAtLeast(yield.number) else { throw AnalysisError.domain }
        case .price(let input):
            let target = try run.read(snapshot, input, unit: currency)[0]
            guard target.number.isPositive else { throw AnalysisError.domain }
            var lower = low, upper = one
            guard try price(lower).number.isAtLeast(target.number), try target.number.isAtLeast(price(upper).number) else {
                try run.emit("yield", target.including([nominal, rate]), "%", undefined: .unreachable)
                return run.report
            }
            let width = try Amount(run: run, number: ExactScalar("1").divided(by: .tenPower(14)))
            while try !width.number.isAtLeast((upper - lower).number) {
                let middle = try run.gridded((lower + upper) / two, 20)
                // The price falls as the yield rises.
                if try price(middle).number.isAtLeast(target.number) { lower = middle } else { upper = middle }
            }
            yield = try run.gridded((lower + upper) / two, 12).including([target, nominal, rate])
        }

        let step = try one + run.gridded(yield / per), factor = try run.gridded(one / step)
        var discount = one, value = zero, weighted = zero, curved = zero
        for period in 1...count {
            discount = try run.gridded(discount * factor)
            let flow = try (period == count ? payment + nominal : payment) * discount
            value = try value + flow
            weighted = try weighted + flow * run.number(String(period))
            curved = try curved + flow * run.number(String(period * (period + 1)))
        }
        let macaulay = try weighted / value / per, modified = try macaulay / step
        try run.emit("yield", yield * hundred, "%")
        try run.emit("price", value, currency)
        try run.emit("pricePercent", value / nominal * hundred, "%")
        try run.emit("currentYield", nominal * rate / value * hundred, "%")
        try run.emit("macaulayDuration", macaulay, "years")
        try run.emit("modifiedDuration", modified, "years")
        try run.emit("convexity", curved / value / (per * per) / (step * step), "years²")
        try run.emit("basisPointValue", modified * value / run.number("10000"), currency)
        return run.report
    }
}
