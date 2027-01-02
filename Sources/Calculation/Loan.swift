public enum Repayment: Sendable {
    /// Equal payments that clear the loan over the term.
    case annuity
    /// Equal principal portions with falling interest.
    case equalPrincipal
    /// Interest only, with the principal due at the end.
    case bullet
    /// Level payment from an annual initial repayment rate, a fraction of the principal.
    /// A balance can remain at the end of the term.
    case initialRepayment(InputReference)
}

/// A schedule with level nominal interest. Amounts are booked in hundredths of the currency, as on a statement.
public struct Loan: Sendable {
    public let principal, rate: InputReference
    public let currency: String
    public let repayment: Repayment
    public let years: Int
    public let paymentsPerYear: Int
    public let scale: Int

    public init(principal: InputReference, rate: InputReference, currency: String, repayment: Repayment,
                years: Int, paymentsPerYear: Int = 12, scale: Int = 2) {
        self.principal = principal
        self.rate = rate
        self.currency = currency
        self.repayment = repayment
        self.years = years
        self.paymentsPerYear = paymentsPerYear
        self.scale = scale
    }

    private var label: String {
        switch repayment {
        case .annuity: "annuity"
        case .equalPrincipal: "equal principal"
        case .bullet: "bullet"
        case .initialRepayment: "level payment from initial repayment rate"
        }
    }

    public func requirements() throws -> AnalysisPlan {
        var references = [principal, rate]
        if case .initialRepayment(let input) = repayment { references.append(input) }
        guard currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }),
              references.allSatisfy({ $0.row != nil && $0.ref == principal.ref }), Set(references).count == references.count,
              (1...40).contains(years), [1, 2, 4, 12].contains(paymentsPerYear) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("loan.v1", references, ["schedule", "interest", "repayment"],
                                ["currency": currency, "repayment": label, "years": String(years),
                                 "paymentsPerYear": String(paymentsPerYear), "timing": "payments at period end",
                                 "interest": "nominal annual rate divided by payments per year",
                                 "booking": "payment and interest half up to 0.01, last payment settles the balance",
                                 "excluded": "fees, disbursement discount, day count"],
                                cells: references.count, work: 5000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let amount = try run.read(snapshot, principal, unit: currency)[0]
        let annual = try run.read(snapshot, rate, unit: "1")[0]
        let one = try run.number("1"), zero = try run.number("0")
        guard !amount.number.isNegative, !amount.number.isZero, !annual.number.isNegative,
              try one.number.isAtLeast(annual.number), try amount.number.isAtLeast(ExactScalar("0.01")),
              try amount.number.adding(amount.number.grid(2), subtract: true).isZero else { throw AnalysisError.domain }
        let periods = years * paymentsPerYear
        let periodic = try annual / run.number(String(paymentsPerYear))

        let level: Amount?, portion: Amount?
        var clears = true
        switch repayment {
        case .annuity:
            (level, portion) = (try annuity(run, amount, periodic, periods), nil)
        case .equalPrincipal:
            (level, portion) = (nil, try run.booked(amount / run.number(String(periods))))
        case .bullet:
            (level, portion) = (nil, zero)
        case .initialRepayment(let input):
            let initial = try run.read(snapshot, input, unit: "1")[0]
            guard !initial.number.isNegative, !initial.number.isZero, try one.number.isAtLeast(initial.number) else {
                throw AnalysisError.domain
            }
            level = try run.booked(amount * (annual + initial) / run.number(String(paymentsPerYear)))
            portion = nil
            clears = false
        }
        if let level { try run.emit("payment", level, currency) }

        var balance = amount, interestTotal = zero, paidTotal = zero, count = 0
        var last = zero
        for year in 1...years {
            var interestYear = zero, principalYear = zero
            for slot in 1...paymentsPerYear where !balance.number.isZero {
                count += 1
                let interest = try run.booked(balance * periodic)
                var repaid = try level.map { try $0 - interest } ?? portion ?? zero
                let final = clears && (year - 1) * paymentsPerYear + slot == periods
                // Settle early if the booked payment would exceed the remaining debt.
                if try final || repaid.number.isAtLeast(balance.number) { repaid = balance }
                balance = try balance - repaid
                last = try interest + repaid
                interestYear = try interestYear + interest
                principalYear = try principalYear + repaid
            }
            interestTotal = try interestTotal + interestYear
            paidTotal = try paidTotal + interestYear + principalYear
            try run.emit("interest.year\(year)", interestYear, currency)
            try run.emit("principal.year\(year)", principalYear, currency)
            try run.emit("balance.year\(year)", balance, currency)
            if balance.number.isZero { break }
        }
        try run.emit("payments", run.number(String(count)).including([last]), "1", scale: 0)
        try run.emit("lastPayment", last, currency)
        try run.emit("totalInterest", interestTotal, currency)
        try run.emit("totalPaid", paidTotal, currency)
        try run.emit("remainingBalance", balance, currency)
        try run.emit("residual", amount + interestTotal - paidTotal - balance, currency)
        var factor = one
        for _ in 0..<paymentsPerYear { factor = try factor * (one + periodic) }
        try run.emit("effectiveRate", (factor - one) * run.number("100"), "%")
        return run.report
    }

    /// The exact power of a monthly rate outgrows the scalar limit. Each product is rounded to 60 places
    /// instead. Its relative error stays far below 1e-40, so the payment is used only if both ends of that
    /// interval book to the same hundredth.
    private func annuity(_ run: AnalysisRun, _ amount: Amount, _ rate: Amount, _ periods: Int) throws -> Amount {
        let count = try run.number(String(periods))
        guard !rate.number.isZero else { return try run.booked(amount / count) }
        let one = try run.number("1")
        let step = try one + rate
        var power = one
        for _ in 0..<periods {
            let next = try power * step
            power = Amount(run: run, number: try next.number.grid(60), reads: next.reads, steps: next.steps)
        }
        let error = try Amount(run: run, number: ExactScalar("1").divided(by: ExactScalar.tenPower(40)))
        func payment(_ factor: Amount) throws -> Amount { try run.booked(amount * rate * factor / (factor - one)) }
        let low = try payment(power * (one + error)), high = try payment(power * (one - error))
        guard try (high - low).number.isZero else { throw CalculationError.numericLimit }
        return high
    }
}

extension ExactScalar {
    /// 10^places, built from products because decimal input is limited to 24 integral digits.
    static func tenPower(_ places: Int) throws -> Self {
        try (0..<places).reduce(ExactScalar("1")) { value, _ in try value.multiplied(by: ExactScalar("10")) }
    }
}

extension AnalysisRun {
    /// Half up to hundredths, the usual commercial booking rule.
    func booked(_ amount: Amount) throws -> Amount {
        var steps = amount.steps
        steps.insert(try charge())
        return Amount(run: self, number: try amount.number.grid(2), reads: amount.reads, steps: steps)
    }
}
