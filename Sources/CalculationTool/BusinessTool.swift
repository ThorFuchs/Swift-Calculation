import Calculation

/// A third allowlist beside ToolName and OperatingTool. Existing switches and grants stay unchanged.
public enum BusinessTool: String, Sendable, CaseIterable, Encodable {
    case concentration, forecast, ratios, loan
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

    public var name: BusinessTool {
        switch self {
        case .concentration: .concentration
        case .forecast: .forecast
        case .ratios: .ratios
        case .loan: .loan
        }
    }

    public func requirements() throws(ToolFailure) -> AnalysisPlan {
        try ToolFailure.checking(.preflight) {
            switch self {
            case .concentration(let x): try x.requirements()
            case .forecast(let x): try x.requirements()
            case .ratios(let x): try x.requirements()
            case .loan(let x): try x.requirements()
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
            }
        }
    }
}
