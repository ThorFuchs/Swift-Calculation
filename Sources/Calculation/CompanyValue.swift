public enum EquityCost: Sendable {
    case rate(InputReference)
    /// Risk-free rate plus beta times the market risk premium.
    case capm(riskFree: InputReference, beta: InputReference, premium: InputReference)
}

/// Weighted average cost of capital after tax. Equity and debt are market values, rates are yearly fractions.
public struct CapitalCost: Sendable {
    public let equity, debt, debtRate, taxRate: InputReference
    public let equityCost: EquityCost
    public let currency: String
    public let scale: Int

    public init(equity: InputReference, debt: InputReference, equityCost: EquityCost, debtRate: InputReference, taxRate: InputReference,
                currency: String, scale: Int = 2) {
        self.equity = equity
        self.debt = debt
        self.equityCost = equityCost
        self.debtRate = debtRate
        self.taxRate = taxRate
        self.currency = currency
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let (inputs, label) = switch equityCost {
        case .rate(let input): ([input], "given")
        case .capm(let free, let beta, let premium): ([free, beta, premium], "risk-free rate + beta × market risk premium")
        }
        let references = [equity, debt, debtRate, taxRate] + inputs
        guard isCurrency(currency), references.allSatisfy({ $0.row != nil && $0.ref == equity.ref }), Set(references).count == references.count else {
            throw AnalysisError.invalidPlan
        }
        return try AnalysisPlan("capitalCost.v1", references, ["weights", "taxShield", "weightedRate"],
                                ["currency": currency, "costOfEquity": label, "weights": "values as supplied"],
                                cells: references.count, work: 100, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        func read(_ input: InputReference, _ unit: String = "1") throws -> Amount { try run.read(snapshot, input, unit: unit)[0] }
        let own = try read(equity, currency), borrowed = try read(debt, currency), interest = try read(debtRate), tax = try read(taxRate)
        let one = try run.number("1"), hundred = try run.number("100"), total = try own + borrowed
        guard !own.number.isNegative, !borrowed.number.isNegative, total.number.isPositive, !interest.number.isNegative,
              !tax.number.isNegative, try one.number.isAtLeast(tax.number) else { throw AnalysisError.domain }
        let required: Amount = switch equityCost {
        case .rate(let input): try read(input)
        case .capm(let free, let beta, let premium): try read(free) + read(beta) * read(premium)
        }
        let after = try interest * (one - tax)
        try run.emit("equityWeight", own / total * hundred, "%")
        try run.emit("debtWeight", borrowed / total * hundred, "%")
        try run.emit("costOfEquity", required * hundred, "%")
        try run.emit("costOfDebt", after * hundred, "%", notes: ["basis": "after tax"])
        try run.emit("costOfCapital", (own * required + borrowed * after) / total * hundred, "%")
        return run.report
    }
}

public enum TerminalValue: Sendable {
    /// The last cash flow grows forever at this yearly fraction.
    case growth(InputReference)
    /// A metric of the last year, such as EBITDA, times a multiple.
    case multiple(InputReference, metric: InputReference)
}

/// Discounted cash flow value of a company. Cash flows are free cash flows before interest, one per year.
public struct CompanyValue: Sendable {
    public let cash, rate: InputReference
    public let terminal: TerminalValue
    /// Interest-bearing debt less cash. Negative for net cash.
    public let netDebt: InputReference?
    public let shares: InputReference?
    public let currency: String
    /// Steps of the 3 × 3 table: discount rate, then growth or multiple.
    public let steps: (rate: String, terminal: String)
    public let scale: Int

    public init(cash: InputReference, rate: InputReference, terminal: TerminalValue, netDebt: InputReference? = nil,
                shares: InputReference? = nil, currency: String, steps: (rate: String, terminal: String) = ("0.01", "0.005"), scale: Int = 2) {
        self.cash = cash
        self.rate = rate
        self.terminal = terminal
        self.netDebt = netDebt
        self.shares = shares
        self.currency = currency
        self.steps = steps
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        let (inputs, label) = switch terminal {
        case .growth(let input): ([input], "perpetual growth of the last cash flow")
        case .multiple(let input, let metric): ([input, metric], "multiple of a metric of the last year")
        }
        let cells = [rate] + inputs + [netDebt, shares].compactMap { $0 }
        guard isCurrency(currency), cash.row == nil, cells.allSatisfy({ $0.row != nil && $0.ref == cash.ref && $0.column != cash.column }),
              Set(cells).count == cells.count, shares == nil || netDebt != nil else { throw AnalysisError.invalidPlan }
        guard try ExactScalar(steps.rate).isPositive, try ExactScalar(steps.terminal).isPositive else { throw AnalysisError.domain }
        return try AnalysisPlan("companyValue.v1", [cash] + cells, ["discount", "terminalValue", "equityBridge", "sensitivity"],
                                ["currency": currency, "timing": "cash flows at year end, valuation one year before the first",
                                 "terminal": label, "table": "rate ± \(steps.rate), terminal ± \(steps.terminal)"],
                                cells: 20 + cells.count, work: 3000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let ids = try snapshot.selection(cash).rows.map(\.id)
        guard (1...20).contains(ids.count) else { throw AnalysisError.domain }
        let flows = try run.read(snapshot, cash, unit: currency), wacc = try run.read(snapshot, rate, unit: "1")[0]
        let one = try run.number("1"), hundred = try run.number("100")
        let driver: Amount, metric: Amount?
        switch terminal {
        case .growth(let input): (driver, metric) = (try run.read(snapshot, input, unit: "1")[0], nil)
        case .multiple(let input, let base): (driver, metric) = (try run.read(snapshot, input, unit: "1")[0], try run.read(snapshot, base, unit: currency)[0])
        }
        guard wacc.number.isPositive, try one.number.isAtLeast(wacc.number) else { throw AnalysisError.domain }

        /// Nil if growth reaches the discount rate or the rate is not positive.
        func final(_ rate: Amount, _ driver: Amount) throws -> Amount? {
            guard rate.number.isPositive else { return nil }
            if let metric { return driver.number.isNegative ? nil : try metric * driver }
            let spread = try rate - driver, growth = try one + driver
            guard spread.number.isPositive, growth.number.isPositive else { return nil }
            return try flows[flows.count - 1] * growth / spread
        }
        func present(_ rate: Amount) throws -> (values: [Amount], factor: Amount) {
            let step = try run.gridded(one / (one + rate))
            var factor = one, values: [Amount] = []
            for flow in flows {
                factor = try run.gridded(factor * step)
                values.append(try flow * factor)
            }
            return (values, factor)
        }
        guard let end = try final(wacc, driver) else { throw AnalysisError.domain }
        let (values, factor) = try present(wacc)
        for (id, value) in zip(ids, values) { try run.emit("present." + id, value, currency) }
        let explicit = try run.sum(values), terminalNow = try end * factor, enterprise = try explicit + terminalNow
        try run.emit("presentCash", explicit, currency)
        try run.emit("terminalValue", end, currency, notes: ["date": "end of the last year"])
        try run.emit("presentTerminal", terminalNow, currency)
        try run.emit("enterpriseValue", enterprise, currency)
        try run.emit("terminalShare", enterprise.number.isPositive ? terminalNow / enterprise * hundred : enterprise, "%",
                     undefined: enterprise.number.isPositive ? nil : enterprise.number.isZero ? .zeroBase : .negativeBase)
        if let netDebt {
            let equity = try enterprise - run.read(snapshot, netDebt, unit: currency)[0]
            try run.emit("equityValue", equity, currency)
            if let shares {
                let count = try run.read(snapshot, shares, unit: "1")[0]
                guard count.number.isPositive else { throw AnalysisError.domain }
                try run.emit("valuePerShare", equity / count, currency)
            }
        }
        let names = ["lower", "base", "upper"], offsets = try ["-1", "0", "1"].map { try run.number($0) }
        for (row, a) in offsets.enumerated() {
            let rate = try wacc + a * run.number(steps.rate)
            let table = rate.number.isPositive ? try present(rate) : nil
            for (column, b) in offsets.enumerated() {
                let changed = try driver + b * run.number(steps.terminal)
                let notes = try ["rate": rate.number.display(scale: nil).0, "terminal": changed.number.display(scale: nil).0]
                let id = "table.\(names[row])Rate.\(names[column])Terminal"
                if let table, let end = try final(rate, changed) {
                    try run.emit(id, run.sum(table.values) + end * table.factor, currency, notes: notes)
                } else {
                    try run.emit(id, rate.including([changed]), currency, undefined: .unreachable, notes: notes)
                }
            }
        }
        return run.report
    }
}
