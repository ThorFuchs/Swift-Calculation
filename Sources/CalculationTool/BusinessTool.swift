import Calculation

/// A third allowlist beside ToolName and OperatingTool. Existing switches and grants stay unchanged.
public enum BusinessTool: String, Sendable, CaseIterable, Encodable {
    case concentration, forecast, ratios, loan
    case depreciation, elasticity, priceIndex, customerValue, modifiedReturn, orderQuantity
    case bond, capitalCost, companyValue, monteCarlo
}

public struct BusinessPolicy: Sendable {
    public let allowed: Set<BusinessTool>
    /// Reads and work limits. Its v1 tool set grants nothing here.
    public let access: ToolPolicy

    public init(allowed: Set<BusinessTool>, access: ToolPolicy) {
        self.allowed = allowed
        self.access = access
    }
}

/// Typed requests only. There is no JSON envelope for these analyses yet.
public enum BusinessToolRequest: Sendable {
    case concentration(Concentration)
    case forecast(Forecast)
    case ratios(StatementRatios)
    case loan(Loan)
    case depreciation(Depreciation)
    case elasticity(PriceElasticity)
    case priceIndex(PriceIndex)
    case customerValue(CustomerValue)
    case modifiedReturn(ModifiedReturn)
    case orderQuantity(OrderQuantity)
    case bond(Bond)
    case capitalCost(CapitalCost)
    case companyValue(CompanyValue)
    case monteCarlo(MonteCarlo)

    public var name: BusinessTool {
        switch self {
        case .concentration: .concentration
        case .forecast: .forecast
        case .ratios: .ratios
        case .loan: .loan
        case .depreciation: .depreciation
        case .elasticity: .elasticity
        case .priceIndex: .priceIndex
        case .customerValue: .customerValue
        case .modifiedReturn: .modifiedReturn
        case .orderQuantity: .orderQuantity
        case .bond: .bond
        case .capitalCost: .capitalCost
        case .companyValue: .companyValue
        case .monteCarlo: .monteCarlo
        }
    }

    public func requirements() throws(ToolFailure) -> AnalysisPlan {
        try ToolFailure.checking(.preflight) {
            switch self {
            case .concentration(let x): try x.requirements()
            case .forecast(let x): try x.requirements()
            case .ratios(let x): try x.requirements()
            case .loan(let x): try x.requirements()
            case .depreciation(let x): try x.requirements()
            case .elasticity(let x): try x.requirements()
            case .priceIndex(let x): try x.requirements()
            case .customerValue(let x): try x.requirements()
            case .modifiedReturn(let x): try x.requirements()
            case .orderQuantity(let x): try x.requirements()
            case .bond(let x): try x.requirements()
            case .capitalCost(let x): try x.requirements()
            case .companyValue(let x): try x.requirements()
            case .monteCarlo(let x): try x.requirements()
            }
        }
    }

    public func authorize(_ policy: BusinessPolicy) throws(ToolFailure) -> PreparedBusinessTool {
        guard policy.allowed.contains(name) else { throw ToolFailure(stage: .authorization, code: "toolDenied") }
        let plan = try requirements()
        try policy.access.checkReads(plan)
        return PreparedBusinessTool(self, plan)
    }
}

/// Only authorization can construct this value. It binds the approved plan to the same request.
public struct PreparedBusinessTool: Sendable {
    public let tool: BusinessTool
    public let plan: AnalysisPlan
    private let request: BusinessToolRequest

    fileprivate init(_ request: BusinessToolRequest, _ plan: AnalysisPlan) {
        self.request = request
        self.tool = request.name
        self.plan = plan
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws(ToolFailure) -> AnalysisReport {
        try ToolFailure.checking(.evaluation) {
            switch request {
            case .concentration(let x): try x.evaluate(snapshot)
            case .forecast(let x): try x.evaluate(snapshot)
            case .ratios(let x): try x.evaluate(snapshot)
            case .loan(let x): try x.evaluate(snapshot)
            case .depreciation(let x): try x.evaluate(snapshot)
            case .elasticity(let x): try x.evaluate(snapshot)
            case .priceIndex(let x): try x.evaluate(snapshot)
            case .customerValue(let x): try x.evaluate(snapshot)
            case .modifiedReturn(let x): try x.evaluate(snapshot)
            case .orderQuantity(let x): try x.evaluate(snapshot)
            case .bond(let x): try x.evaluate(snapshot)
            case .capitalCost(let x): try x.evaluate(snapshot)
            case .companyValue(let x): try x.evaluate(snapshot)
            case .monteCarlo(let x): try x.evaluate(snapshot)
            }
        }
    }
}
