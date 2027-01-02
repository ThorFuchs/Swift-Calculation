# Concentration, forecasts, statement ratios and loans

Four typed analyses for common questions in a business case. More are in
[Finance.md](Finance.md) and [Simulation.md](Simulation.md). They follow the
[plan and report contract](AgentDeveloperKit.md) of the other analyses: inspect
`requirements()`, authorize the references, then call `evaluate(snapshot)`.
Arithmetic is rational. Only the display is rounded, half to even, except where
a method books money as described below.

| Request | Answers |
| --- | --- |
| [`Concentration`](#concentration) | How much do the largest suppliers, customers or regions account for? |
| [`Forecast`](#forecast) | Where does a series go next, and which simple method would have predicted the last periods best? |
| [`StatementRatios`](#statement-ratios) | How profitable, liquid and indebted is a company, and what drives its return on equity? |
| [`Loan`](#loan) | What does a loan cost, and how much is left at the end of the term? |

[BusinessToolRequest](../Sources/CalculationTool/BusinessTool.swift) puts all
of them behind a separate allowlist. A grant for a v1 or operating tool does not
open them. Requests are typed. There is no JSON envelope yet.

```swift
let request = BusinessToolRequest.concentration(
    .init(.init(ref: "market@1", column: "revenue"), unit: "EUR"))
let approved = try request.authorize(.init(allowed: [.concentration], access: cellPolicy))
let report = try approved.evaluate(resolve(approved.plan.references))
```

## Concentration

Pass one column with 1 to 64 nonnegative values. Results are the share, rank,
cumulative share and ABC class of every row, `top.N`, and measures for the
whole column. Ties keep their input order.

- `hhi` is the sum of squared percentage shares, from near 0 to 10,000.
  `effectiveNumber` is 10,000 / HHI, the number of equal holders with the same
  concentration. No threshold for a concentrated market is applied.
- `gini` uses the population form Σ(2i − n − 1)xᵢ / (n Σx) over ascending ranks.
  With few rows it cannot reach 1. Its maximum is (n − 1)/n.
- A row is in class A if the cumulative share before it is below 80%, in B if
  below 95%, otherwise in C. Both limits can be changed.

If the column lists only part of a market, pass the market total. Shares then
refer to that total and `other` is the rest. The HHI is not known in this case.
`hhi.minimum` assumes a rest of very many tiny holders, `hhi.maximum` a single
one. Gini is left out. A total below the listed sum fails with `domain`.

Shares of 50, 30 and 20 give HHI 3,800, 2.63 effective holders and Gini 0.2.

## Forecast

Pass consecutive periods as in [PeriodSeries](Periods.md), up to five methods,
a horizon of 1 to 12 periods and the number of final observations to hold back.

| Method | Rule | Observations |
| --- | --- | --- |
| `naive` | last value, always included as the benchmark | 1 |
| `seasonalNaive` | value of the same slot one year earlier | 1 year |
| `trend` | least-squares line | 3 |
| `seasonalTrend` | least-squares line, then the mean deviation of each slot, centered to zero | 2 years |
| `smoothing` | simple exponential smoothing from the first value | 2 |
| `holt` | level and slope, starting at the second value with the first difference | 3 |

Weights are greater than 0, at most 1 and have up to two decimals. The caller
chooses them. They are not optimized.

With a holdout, each method is fitted once without the held-back values and
then compared with them. `meanAbsoluteError`, `bias` (forecast minus actual) and
`meanAbsolutePercentageError` describe that comparison. `rank` orders methods by
mean absolute error. The forecasts themselves use all observations. A percentage
error is undefined if a held-back value is zero or negative.

These are point forecasts without a probability interval. One holdout window is
weak evidence for choosing a method, and a rank above `naive` is the minimum a
method should achieve. `seasonalTrend` is a two-step procedure and differs from
a joint regression if the series does not cover whole years.

## Statement ratios

Each position is one cell in a column named after a `StatementItem`, in the row
of the period. Supply what is known. A ratio appears only if all its positions
are there, so a missing ratio means missing data and never zero.

| Group | Results |
| --- | --- |
| Margins | `grossMargin`, `operatingMargin`, `netMargin` |
| Liquidity | `workingCapital`, `currentRatio`, `quickRatio`, `cashRatio` |
| Debt | `equityRatio`, `debtToEquity` (all liabilities), `interestCoverage`, `balanceDifference` |
| Return | `returnOnCapitalEmployed`, `returnOnAssets`, `returnOnEquity` |
| DuPont | `netMargin` × `assetTurnover` × `equityMultiplier` = `returnOnEquity` |

With an `opening` row, asset turnover, equity multiplier, return on assets and
return on equity use the average of opening and closing balances. All others use
closing balances. Flows are not annualized. A zero or negative denominator gives
an undefined ratio, for example the return on negative equity.
`balanceDifference` is assets less liabilities less equity. It is nonzero if the
statement does not balance or a position is missing from the liabilities.

For days of receivables, inventory and payables use
[working capital](Operating.md#working-capital).

## Loan

Pass the principal, the nominal annual rate as a fraction from 0 to 1, the term
(1 to 40 years) and 1, 2, 4 or 12 payments a year.

| Repayment | Payment |
| --- | --- |
| `annuity` | level payment that clears the loan over the term |
| `equalPrincipal` | equal principal portions plus falling interest |
| `bullet` | interest only, principal at the end |
| `initialRepayment` | level payment from interest rate plus initial repayment rate, both on the principal. A balance can remain |

Payments fall at the end of each period. Payment and interest are booked half up
to 0.01 per period, as on a loan statement, and the last payment settles the
difference. Results are interest, principal and closing balance per year,
`payment`, `lastPayment`, `payments`, `totalInterest`, `totalPaid`,
`remainingBalance` and `effectiveRate`, the annual rate with compounding.
`residual` checks principal + interest − paid − balance and is zero.

Fees, a disbursement discount and day-count rules are not included, so
`effectiveRate` is not the legally defined annual percentage rate.

The power in the annuity formula is rounded to 60 decimal places per step,
because the exact fraction of a 30-year monthly loan is too long. The payment is
returned only if both ends of the error interval book to the same hundredth.
Otherwise the request fails with `numericLimit`.

2,100 EUR at 10% over two years costs 1,210 EUR a year, of which 210 and 110 EUR
are interest.

## Verification

```sh
bash Verification/Business/check.sh
```

The [client](../Verification/Business/Sources/Business/main.swift) authorizes and
runs 109 synthetic cases in debug and release.
[check.py](../Verification/Business/check.py) recomputes all 3,606 results from
the definitions with Python's standard library, by a different formula where one
exists. Sampled values are compared to a relative 1e-9, all others to the last
digit. Formulas come from standard textbook definitions. No third-party source
code was used.
