public enum DepreciationMethod: Sendable {
    case straightLine
    /// A fixed yearly fraction of the book value. With the switch, straight-line takes over once it is at least as high.
    case decliningBalance(rate: InputReference, switching: Bool)
    case sumOfYears
}

/// Yearly depreciation and book value of one asset, booked in hundredths of the currency.
public struct Depreciation: Sendable {
    public let cost: InputReference
    public let salvage: InputReference?
    public let currency: String
    public let method: DepreciationMethod
    public let years: Int
    /// Months of use in the first year. Below 12, the schedule ends with a partial year.
    public let firstMonths: Int
    public let scale: Int

    public init(cost: InputReference, salvage: InputReference? = nil, currency: String, method: DepreciationMethod = .straightLine,
                years: Int, firstMonths: Int = 12, scale: Int = 2) {
        self.cost = cost
        self.salvage = salvage
        self.currency = currency
        self.method = method
        self.years = years
        self.firstMonths = firstMonths
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        var references = [cost] + (salvage.map { [$0] } ?? [])
        let label: String
        switch method {
        case .straightLine: label = "straight-line"
        case .decliningBalance(let rate, let switching):
            references.append(rate)
            label = "declining balance" + (switching ? ", then straight-line" : "")
        case .sumOfYears: label = "sum of years' digits"
        }
        guard isCurrency(currency), references.allSatisfy({ $0.row != nil && $0.ref == cost.ref }), Set(references).count == references.count,
              (1...40).contains(years), (1...12).contains(firstMonths) else { throw AnalysisError.invalidPlan }
        return try AnalysisPlan("depreciation.v1", references, ["schedule", "bookValue"],
                                ["currency": currency, "method": label, "years": String(years), "firstMonths": String(firstMonths),
                                 "booking": "half up to 0.01, the last year settles the difference", "excluded": "tax rules, impairment"],
                                cells: references.count, work: 2000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let price = try run.read(snapshot, cost, unit: currency)[0], zero = try run.number("0"), one = try run.number("1")
        let rest = try salvage.map { try run.read(snapshot, $0, unit: currency)[0] } ?? zero
        let base = try price - rest
        guard price.number.isPositive, !rest.number.isNegative, !base.number.isNegative,
              try [price, rest].allSatisfy({ try $0.number.adding($0.number.grid(2), subtract: true).isZero }) else { throw AnalysisError.domain }
        var rate = one, switching = false
        if case .decliningBalance(let input, let flag) = method {
            (rate, switching) = (try run.read(snapshot, input, unit: "1")[0], flag)
            guard rate.number.isPositive, try one.number.isAtLeast(rate.number) else { throw AnalysisError.domain }
        }
        let twelve = try run.number("12"), digits = try run.number(String(years * (years + 1) / 2))
        let months = firstMonths == 12 ? Array(repeating: 12, count: years)
            : [firstMonths] + Array(repeating: 12, count: years - 1) + [12 - firstMonths]
        var remaining = years * 12, book = price, total = zero, linear = false
        for (index, count) in months.enumerated() {
            let share = try run.number(String(count))
            func straight() throws -> Amount { try (book - rest) * share / run.number(String(remaining)) }
            var amount: Amount
            switch method {
            case .straightLine: amount = try base * share / run.number(String(years * 12))
            case .decliningBalance:
                amount = try book * rate * share / twelve
                if switching, try linear || straight().number.isAtLeast(amount.number) { (linear, amount) = (true, try straight()) }
            case .sumOfYears:
                // A calendar year covers the end of one year of use and the start of the next.
                let first = index < years ? firstMonths * (years - index) : 0
                let second = index > 0 ? (12 - firstMonths) * (years - index + 1) : 0
                amount = try base * run.number(String(first + second)) / (twelve * digits)
            }
            amount = try run.booked(amount)
            let open = try book - rest
            if try index == months.count - 1 || amount.number.isAtLeast(open.number) { amount = open }
            book = try book - amount
            total = try total + amount
            remaining -= count
            let notes = ["months": String(count)].merging(linear ? ["method": "straight-line"] : [:]) { $1 }
            try run.emit("depreciation.year\(index + 1)", amount, currency, notes: notes)
            try run.emit("accumulated.year\(index + 1)", total, currency)
            try run.emit("bookValue.year\(index + 1)", book, currency)
        }
        try run.emit("total", total, currency)
        try run.emit("residual", price - total - rest, currency)
        return run.report
    }
}
