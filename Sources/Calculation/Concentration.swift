/// Shares, rank sums, HHI, Gini and ABC classes of one nonnegative column.
public struct Concentration: Sendable {
    public let values: InputReference
    public let unit: String
    /// The population total if the column lists only part of it. Omit it only for a complete column.
    public let total: InputReference?
    public let top: [Int]
    /// Cumulative percentages that end classes A and B.
    public let classes: (a: String, b: String)
    public let scale: Int

    public init(_ values: InputReference, unit: String, total: InputReference? = nil, top: [Int] = [1, 3, 5],
                classes: (a: String, b: String) = ("80", "95"), scale: Int = 2) {
        self.values = values
        self.unit = unit
        self.total = total
        self.top = top
        self.classes = classes
        self.scale = scale
    }

    public func requirements() throws -> AnalysisPlan {
        guard values.row == nil, (1...128).contains(unit.utf8.prefix(129).count), top.count <= 8,
              Set(top).count == top.count, top.allSatisfy({ (1...64).contains($0) }) else { throw AnalysisError.invalidPlan }
        if let total {
            guard total.row != nil, total.ref == values.ref, total.column != values.column else { throw AnalysisError.invalidPlan }
        }
        let a = try ExactScalar(classes.a), b = try ExactScalar(classes.b)
        guard !a.isNegative, !a.isZero, try b.isAtLeast(a), try ExactScalar("100").isAtLeast(b) else { throw AnalysisError.domain }
        return try AnalysisPlan("concentration.v1", [values] + (total.map { [$0] } ?? []),
                                ["descendingOrder", "share", "cumulativeShare", "herfindahlHirschman", "gini", "abc"],
                                ["unit": unit, "population": total == nil ? "complete column" : "listed rows of a larger total",
                                 "hhi": "sum of squared percentage shares, 0 to 10000",
                                 "gini": "population form without small-sample correction",
                                 "classes": "A starts below \(classes.a)%, B below \(classes.b)% cumulative share"],
                                cells: total == nil ? 64 : 65, work: 4000, scale: scale)
    }

    public func evaluate(_ snapshot: CalculationSnapshot) throws -> AnalysisReport {
        let run = try AnalysisRun(requirements())
        let ids = try snapshot.selection(values).rows.map(\.id)
        let x = try run.read(snapshot, values, unit: unit)
        guard !x.contains(where: { $0.number.isNegative }) else { throw AnalysisError.domain }
        let listed = try run.sum(x)
        let whole = try total.map { try run.read(snapshot, $0, unit: unit)[0] } ?? listed
        let missing = try whole - listed
        // A total below its parts is a data error, not a market without others.
        guard !missing.number.isNegative else { throw AnalysisError.domain }
        try run.emit("total", whole, unit)
        guard !whole.number.isZero else {
            try run.emit("hhi", whole, "points", undefined: .zeroBase)
            return run.report
        }
        // Every rank depends on every row, even if only a few rows enter the sum.
        let order = try run.descending(x)
        let inspected = [listed, whole]
        let hundred = try run.number("100")
        let limits = try (run.number(classes.a), run.number(classes.b))
        var cumulative = try run.number("0"), partial: [Amount] = []
        var groups: [(name: String, count: Int, sum: Amount)] = try ["A", "B", "C"].map { ($0, 0, try run.number("0")) }
        for (rank, index) in order.enumerated() {
            let start = try cumulative / whole * hundred
            let group = try !start.number.isAtLeast(limits.0.number) ? 0 : !start.number.isAtLeast(limits.1.number) ? 1 : 2
            groups[group].count += 1
            groups[group].sum = try groups[group].sum + x[index]
            cumulative = try cumulative + x[index]
            partial.append(cumulative)
            let notes = ["rank": String(rank + 1), "class": groups[group].name]
            try run.emit("share." + ids[index], x[index] / whole * hundred, "%", notes: notes)
            try run.emit("cumulative." + ids[index], (cumulative / whole * hundred).including(inspected), "%", notes: notes)
        }
        for count in top where count <= x.count {
            try run.emit("top.\(count)", (partial[count - 1] / whole * hundred).including(inspected), "%")
        }
        for group in groups {
            try run.emit("class.\(group.name).count", run.number(String(group.count)).including(inspected), "1", scale: 0)
            try run.emit("class.\(group.name).share", (group.sum / whole * hundred).including(inspected), "%")
        }
        let points = try run.number("10000")
        let squares = try run.sum(x.map { try $0 * $0 })
        let hhi = try squares / (whole * whole) * points
        if total == nil {
            try run.emit("hhi", hhi, "points")
            try run.emit("effectiveNumber", points / hhi, "1")
            // Ascending ranks i = 1...n with weight 2i-(n+1).
            var weighted = try run.number("0")
            for (rank, index) in order.reversed().enumerated() {
                weighted = try weighted + run.number(String(2 * rank + 1 - x.count)) * x[index]
            }
            try run.emit("gini", weighted / (run.number(String(x.count)) * listed), "1")
        } else {
            // The unlisted rest is between many tiny holders and a single one.
            try run.emit("other", missing / whole * hundred, "%")
            try run.emit("hhi.minimum", hhi, "points")
            try run.emit("hhi.maximum", (squares + missing * missing) / (whole * whole) * points, "points")
        }
        return run.report
    }
}

extension ExactScalar {
    func isAtLeast(_ other: Self) throws -> Bool { try !adding(other, subtract: true).isNegative }
}

extension AnalysisRun {
    /// Stable insertion sort of indices, at most n(n-1)/2 charged comparisons. Ties keep input order.
    func descending(_ x: [Amount]) throws -> [Int] {
        var order: [Int] = []
        for i in x.indices {
            var j = order.count
            while j > 0, try (x[order[j - 1]] - x[i]).number.isNegative { j -= 1 }
            order.insert(i, at: j)
        }
        return order
    }
}
