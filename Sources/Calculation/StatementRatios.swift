/// Positions of an income statement and a balance sheet. The raw value is the column name.
public enum StatementItem: String, Sendable, CaseIterable {
    case revenue, costOfSales, operatingProfit, interest, netIncome
    case totalAssets, currentAssets, inventory, cash, currentLiabilities, totalLiabilities, equity

    /// Only results and equity can be negative.
    var canBeNegative: Bool { [.operatingProfit, .netIncome, .equity].contains(self) }
}

/// Ratios for one reporting period. A ratio appears only if all its positions are supplied.
public struct StatementRatios: Sendable {
    public let revision, period: String
    /// Row with the opening balance of assets and equity. Returns and turnover then use the average.
    public let opening: String?
    public let items: Set<StatementItem>
    public let currency: String
    public let scale: Int

    public init(revision: String, period: String, opening: String? = nil, items: Set<StatementItem>,
                currency: String, scale: Int = 2) {
        self.revision = revision
        self.period = period
        self.opening = opening
        self.items = items
        self.currency = currency
        self.scale = scale
    }

    private var supplied: [StatementItem] { StatementItem.allCases.filter(items.contains) }
    private var averaged: [StatementItem] { opening == nil ? [] : [.totalAssets, .equity].filter(items.contains) }
    private func reference(_ item: StatementItem, _ row: String) -> InputReference {
        .init(ref: revision, column: item.rawValue, row: row)
    }

    public func requirements() throws -> AnalysisPlan {
        guard currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }), items.count >= 2,
              opening != period, opening == nil || !averaged.isEmpty else { throw AnalysisError.invalidPlan }
        let references = supplied.map { reference($0, period) } + averaged.map { reference($0, opening ?? period) }
        return try AnalysisPlan("statement-ratios.v1", references, ["ratio", "dupont"],
                                ["currency": currency, "period": period,
                                 "balances": opening.map { "average of \($0) and \(period) for turnover and returns" } ?? "closing",
                                 "flows": "as reported for the period, not annualized"],
                                cells: references.count, work: 200, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        func read(_ item: StatementItem, _ row: String) throws -> Amount {
            let amount = try run.read(snapshot, reference(item, row), unit: currency)[0]
            guard item.canBeNegative || !amount.number.isNegative else { throw AnalysisError.domain }
            return amount
        }
        var closing: [StatementItem: Amount] = [:]
        for item in supplied { closing[item] = try read(item, period) }
        var average = closing
        if let opening {
            for item in averaged {
                if let end = closing[item] { average[item] = try (read(item, opening) + end) / run.number("2") }
            }
        }
        let hundred = try run.number("100")
        func ratio(_ id: String, _ numerator: Amount?, _ denominator: Amount?, percent: Bool = false) throws {
            guard let numerator, let denominator else { return }
            let unit = percent ? "%" : "1"
            guard !denominator.number.isZero, !denominator.number.isNegative else {
                try run.emit(id, numerator.including([denominator]), unit,
                             undefined: denominator.number.isZero ? .zeroBase : .negativeBase)
                return
            }
            let value = try numerator / denominator
            try run.emit(id, percent ? value * hundred : value, unit)
        }
        func difference(_ a: StatementItem, _ b: StatementItem) throws -> Amount? {
            guard let a = closing[a], let b = closing[b] else { return nil }
            return try a - b
        }

        try ratio("grossMargin", difference(.revenue, .costOfSales), closing[.revenue], percent: true)
        try ratio("operatingMargin", closing[.operatingProfit], closing[.revenue], percent: true)
        try ratio("netMargin", closing[.netIncome], closing[.revenue], percent: true)

        if let capital = try difference(.currentAssets, .currentLiabilities) { try run.emit("workingCapital", capital, currency) }
        try ratio("currentRatio", closing[.currentAssets], closing[.currentLiabilities])
        try ratio("quickRatio", difference(.currentAssets, .inventory), closing[.currentLiabilities])
        try ratio("cashRatio", closing[.cash], closing[.currentLiabilities])

        try ratio("equityRatio", closing[.equity], closing[.totalAssets], percent: true)
        try ratio("debtToEquity", closing[.totalLiabilities], closing[.equity])
        try ratio("interestCoverage", closing[.operatingProfit], closing[.interest])
        if let assets = closing[.totalAssets], let debt = closing[.totalLiabilities], let equity = closing[.equity] {
            // Nonzero if the statement does not balance or a position such as provisions is left out.
            try run.emit("balanceDifference", assets - debt - equity, currency)
        }

        try ratio("returnOnCapitalEmployed", closing[.operatingProfit], difference(.totalAssets, .currentLiabilities), percent: true)
        try ratio("returnOnAssets", closing[.netIncome], average[.totalAssets], percent: true)
        try ratio("returnOnEquity", closing[.netIncome], average[.equity], percent: true)
        // DuPont: netMargin × assetTurnover × equityMultiplier = returnOnEquity.
        try ratio("assetTurnover", closing[.revenue], average[.totalAssets])
        try ratio("equityMultiplier", average[.totalAssets], average[.equity])
        guard !run.report.results.isEmpty else { throw AnalysisError.invalidPlan }
        return run.report
    }
}
