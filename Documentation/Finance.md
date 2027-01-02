# Assets, prices, customers and valuation

Nine typed analyses beside the [business analyses](Business.md). They follow the
same contract: inspect `requirements()`, authorize the references through
[BusinessToolRequest](../Sources/CalculationTool/BusinessTool.swift), then call
`evaluate(snapshot)`. Rates are fractions, so 5% is `0.05`. Results in percent
carry the unit `%`.

| Request | Answers |
| --- | --- |
| [`Depreciation`](#depreciation) | What does an asset cost per year, and what is it still worth? |
| [`PriceElasticity`](#price-elasticity) | How do sales react to the price, and which price earns most? |
| [`PriceIndex`](#price-index) | How much of a change in value is price, how much is quantity? |
| [`CustomerValue`](#customer-value) | Does a customer earn back the cost of winning them? |
| [`ModifiedReturn`](#modified-return) | What is the return if cash flows change sign more than once? |
| [`OrderQuantity`](#order-quantity) | How much should be ordered at a time? |
| [`Bond`](#bond) | What is a bond worth, what does it yield, how sensitive is it? |
| [`CapitalCost`](#cost-of-capital) | Which discount rate fits the financing? |
| [`CompanyValue`](#company-value) | What is a company worth, and how much rests on the terminal value? |

The simulation of uncertain inputs is described in [Simulation.md](Simulation.md).

## Precision

`Depreciation`, `PriceElasticity`, `CapitalCost` and the indices of `PriceIndex`
except Fisher are exact fractions. Square and higher roots are computed on
decimal fractions to 30 places and checked by raising both neighbors to the
power. Long products in `Bond`, `CompanyValue`, `CustomerValue` and
`ModifiedReturn` are rounded to 40 decimal places per step, because the exact
fractions grow too long. Nothing here uses binary floating point.

## Depreciation

Pass cost, an optional salvage value, 1 to 40 years and a method.

- `straightLine` spreads the amount evenly.
- `decliningBalance` takes a fixed fraction of the book value. With `switching`,
  straight-line over the remaining time takes over once it is at least as high.
  Without it, the last year writes off the rest.
- `sumOfYears` uses falling weights n, n − 1, … 1.

`firstMonths` below 12 shortens the first year. The schedule then has one more,
partial year. Amounts are booked half up to 0.01 and the last year settles the
difference. Results are `depreciation`, `accumulated` and `bookValue` per year,
`total` and a zero `residual`. Tax rules of a country are not applied.

10,000 over four years at 40% with the switch gives 4,000, 2,400, 1,800 and 1,800.

## Price elasticity

Pass 2 to 32 observed prices with their quantities, all prices different.
`elasticity.<row>` is the midpoint form between a price and the next lower one,
with `elastic`, `unit` or `inelastic` in the notes.

`slope` and `intercept` describe a least-squares line of quantity over price.
If it falls, `revenuePrice` is the price with the highest revenue and, with a
unit cost, `profitPrice` the one with the highest profit. The notes say whether
it lies inside the observed prices. Outside them the line is an extrapolation.
A flat or rising line has no such price and gives an undefined result.

Observed prices and sales do not prove an effect. Season, advertising and
competitors are not separated.

## Price index

Pass old and new prices and quantities of the same rows, up to 32. Laspeyres
weights with the old basket, Paasche with the new one, and Fisher is the
geometric mean of both. `deflatedValue` is the new basket at old prices.
`contribution.<row>` splits the Laspeyres price change by row. `residual` checks
that Laspeyres prices times Paasche quantities give the value index.

## Customer value

Pass margin, retention rate and discount rate per period and the acquisition
cost. Everyone is active in period 1, margins arrive at the end of each period,
and margin and retention stay constant.

Results are the cumulative value per period, `value` and `netValue` over the
chosen periods (1 to 60), `valueToCost`, `payback` (first period in which the
discounted margin covers the cost), the expected `lifetime` 1 / (1 − retention)
and `unlimitedValue`. Real retention usually rises with customer age, so a
constant rate tends to understate loyal groups.

## Modified return

Pass `t0` to at most `t40`. Outflows are discounted to t0 at the finance rate,
inflows compounded to the last period at the reinvestment rate. The result is
the rate that connects both sums. Unlike the [internal rate of return](Investment.md)
it is always a single figure, but it depends on the two rates.

## Order quantity

Pass yearly demand, cost per order and yearly holding cost per unit. `quantity`
is the square-root formula and `lot` the best whole lot. With the quantity
ordered today, `saving` is the yearly difference to `lot`. With a lead time in
days, `reorderPoint` is the demand in that time plus safety stock. Demand is
constant, delivery complete, and the purchase price does not depend on the lot.

## Bond

Pass face value, yearly coupon rate, 1 to 40 years and 1, 2 or 4 coupons a year,
plus either the yield or the clean price. Valuation is on a coupon date. The
yield is nominal per year and compounded with each coupon.

A given price is solved for the yield by bisection from −10% to 100%, to 12
decimal places. A price outside that range gives an undefined `yield`. `price`
then shows the value at the yield found. `basisPointValue` is the approximate
loss in price if the yield rises by 0.01 percentage points.

Accrued interest, day count, call rights and default are not included.

## Cost of capital

Pass market values of equity and debt, the interest rate on debt and the tax
rate. The cost of equity is given directly or as risk-free rate plus beta times
market risk premium. Interest counts after tax.

## Company value

Pass 1 to 20 yearly free cash flows before interest, a discount rate and a
terminal value: perpetual growth of the last cash flow, or a multiple of a metric
of the last year. Cash flows arrive at year end, and the valuation date is one
year before the first.

Results are present values, `enterpriseValue`, `terminalShare`, and with net debt
and shares `equityValue` and `valuePerShare`. The `table.*` results vary the
discount rate and growth or multiple by one step each. Steps can be chosen. For a
multiple, 0.005 is far too small, so pass a step such as `0.5`. Combinations in
which growth reaches the discount rate are undefined.

The share of the terminal value is often above half. Read the table before
quoting a single value.

## Verification

`bash Verification/Business/check.sh` covers these analyses too. See
[Business.md](Business.md#verification).
