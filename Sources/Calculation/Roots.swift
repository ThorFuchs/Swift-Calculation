extension AnalysisRun {
    /// Keeps a long product short. The absolute error is at most half a unit in the last place.
    func gridded(_ amount: Amount, _ places: Int = 40) throws -> Amount {
        Amount(run: self, number: try amount.number.grid(places), reads: amount.reads, steps: amount.steps)
    }

    /// Integer power by squaring. Every product is rounded to 40 places unless a caller needs fewer.
    func power(_ base: Amount, _ exponent: Int, places: Int = 40) throws -> Amount {
        var result = try number("1"), square = base, rest = exponent
        while rest > 0 {
            if rest % 2 == 1 { result = try gridded(result * square, places) }
            rest /= 2
            if rest > 0 { square = try gridded(square * square, places) }
        }
        return result
    }

    /// Root of a nonnegative value, to 30 places. Newton's method runs on decimal fractions. The result is
    /// returned only if the powers of both neighbors 1e-28 away enclose the value.
    func rootValue(_ value: Amount, degree: Int) throws -> Amount {
        guard (1...64).contains(degree), !value.number.isNegative else { throw AnalysisError.domain }
        if degree == 1 || value.number.isZero { return value }
        let x = try gridded(value), ten = try number("10"), n = try number(String(degree)), less = try number(String(degree - 1))
        // Start less than a third above the root. From there the iteration only falls.
        var estimate = try number("1")
        while try !power(estimate, degree).number.isAtLeast(x.number) { estimate = try estimate * ten }
        let shrink = try number("0.75")
        while true {
            let next = try gridded(estimate * shrink)
            guard try power(next, degree).number.isAtLeast(x.number) else { break }
            estimate = next
        }
        while true {
            let next = try gridded((estimate * less + x / power(estimate, degree - 1)) / n)
            if try next.number.isAtLeast(estimate.number) { break }
            estimate = next
        }
        let root = try gridded(estimate, 30), error = try Amount(run: self, number: ExactScalar("1").divided(by: .tenPower(28)))
        let low = try root - error
        guard try power(root + error, degree).number.isAtLeast(x.number),
              try low.number.isNegative || x.number.isAtLeast(power(low, degree).number) else { throw CalculationError.numericLimit }
        return root.including([value])
    }
}

extension ExactScalar {
    var isPositive: Bool { !isNegative && !isZero }
}

/// Three capital letters, as in the other monetary requests.
func isCurrency(_ text: String) -> Bool { text.utf8.count == 3 && text.utf8.allSatisfy { (65...90).contains($0) } }
