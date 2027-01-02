# Swift Analytics Engine

See the [SwiftPM migration guide](Documentation/PackageIdentity.md) for the package URL and both product labels.

The [AN04–AN11 integration acceptance record](Documentation/IntegrationAcceptance-AN04-AN11.md)
pins the six operating analyses and their tool access to `a34d3586`. It includes
the external SwiftPM results, reproduction steps and remaining platform checks.
The [AN01–AN03 record](Documentation/IntegrationAcceptance-AN01-AN03.md)
covers package identity and exact revenue bridges at `c88330c4`.

`Calculation` evaluates bounded v1 requests with exact decimal arithmetic.
It supports scalar arithmetic, sums, means, weighted means, percentage-point
changes and net present value. It has no package dependencies and performs no
I/O. The caller supplies immutable cells or ordered columns.

The separate [CalculationTool adapter](Documentation/ToolAdapter.md)
accepts structured requests for eight tool-v1 analyses. It lets a host
check exact references, overrides and work limits before resolving data.

```sh
head -n 1 Verification/Tool/requests.jsonl | swift run --package-path Verification/Tool ToolExample --plan
head -n 1 Verification/Tool/requests.jsonl | swift run --package-path Verification/Tool ToolExample
```

## From revenue to free cash

The [operating analyses](Documentation/Operating.md) add six separately
authorized operations in a version 2 envelope. Run the independent
[standalone case](Documentation/Operating.md#standalone-acceptance) to trace
how revenue can rise by 48 EUR while profit falls by 12 EUR and free cash
reaches −26 EUR.

```sh
bash Verification/Operating/check.sh
```

## Business, finance and simulation

Four [business analyses](Documentation/Business.md) cover market shares with HHI
and Gini, simple forecasts with holdout errors, ratios with a DuPont breakdown
and loan schedules. Nine [finance analyses](Documentation/Finance.md) add
depreciation, price elasticity, price indices, customer value, modified return,
order quantity, bonds, cost of capital and company value. A seeded
[Monte Carlo simulation](Documentation/Simulation.md) shows the range of an
outcome. All of them share one allowlist in `CalculationTool`.

```sh
bash Verification/Business/check.sh
```

## Evaluate original JSON bytes

```swift
import Calculation

let bytes = #"{"version":1,"expr":{"op":"add","args":[{"decimal":"0.1"},{"decimal":"0.2"}]}}"#.utf8
let request = try CalculationRequest.decode(bytes)
let plan = try request.requirements() // 3 nodes, [.add], no references
let result = request.evaluate()
```

Run `swift run --package-path Verification/Consumer Consumer` to build this
[standalone consumer](Verification/Consumer/Sources/Consumer/main.swift) and
print the [v1 result](Schema/result-v1.schema.json).

```json
{"cells":0,"inputs":[],"nodes":3,"ok":true,"operations":["add"],"precision":"exact","unit":"1","value":"0.3"}
```

For a single step, `CalculationRequest.evaluate(bytes, cells: snapshot)` returns
an encodable `CalculationResult` including typed intake failures. For a typed
request the existing preflight works unchanged.

```swift
let price = InputReference(ref: "orders@3", column: "price", row: "A")
let total = CalculationRequest(.call(.multiply, [.reference(price), .decimal("2")]),
                               halfEvenScale: 2)
let needs = try total.requirements() // references == [price]
let answer = total.evaluate(cells: [price: CalculationCell(decimal: "10.10", unit: "EUR")])
// 20.20 EUR, exact
```

Only the final display can round. For example, 1/3 requires an explicit
`halfEven` rule, while (1/3) × 3 is exactly 1 without a rule.

## Evaluate ordered columns

Omit the row to select an entire column. The caller supplies the requested
revision, column names and ordered row IDs. In this example the two prices have
weights 3 and 1, so the weighted mean is exactly 11.4 EUR.

```swift
let snapshot = CalculationSnapshot(columns: ["orders@3": [
    "price": .init(unit: "EUR", rows: [.init("A", decimal: "10.10"), .init("B", decimal: "15.30")]),
    "weight": .init(rows: [.init("A", decimal: "3"), .init("B", decimal: "1")])
]])
let weighted = CalculationRequest(.call(.weightedMean, [
    .reference(.init(ref: "orders@3", column: "price")),
    .reference(.init(ref: "orders@3", column: "weight"))
]))
let average = weighted.evaluate(snapshot: snapshot)
// 11.4 EUR, 3 nodes, 4 cells, 4 distinct inputs
```

The same snapshot supports single-row selections and the byte entry point
`CalculationRequest.evaluate(bytes, snapshot: snapshot)`. See the
[operation rules and worked examples](Documentation/AgentDeveloperKit.md#operations)
for pairing, rate units and payment timing.

## Verify locally

Swift tools 6.2 in Swift 6 mode, macOS 15+, iOS 18+ or Linux.
The independent oracle needs Node.js 22+.

```sh
swift test
swift test -c release
node Reference/test.mjs
swift run --package-path Verification/Consumer Consumer
node Verification/compare.mjs
```

Run the [paired nursery example](Verification/Consumer/README.md) to trace
percentage-point differences and relative changes back to individual cells.

See the [contract and corpus checks](Documentation/AgentDeveloperKit.md),
[request schema](Schema/calc-v1.schema.json) and
[arithmetic probe](Documentation/ScalarBackend.md). This is an unversioned
development snapshot.

## Typed analyses

Start with the [public comparison client](Verification/Analysis/Sources/Example/Metrics.swift).
It checks the plan against an allowlist before supplying the snapshot.
Keep the plan with the report to interpret result IDs, units, work and
assumptions. All examples use synthetic data.

```sh
swift run --package-path Verification/Analysis Example metrics
swift run --package-path Verification/Analysis Example bridge
swift run --package-path Verification/Analysis Example all
node Verification/Analysis/bridge.mjs
```

The client prints one JSON value per line. Use the individual commands
below to isolate a method. These are Swift analyses alongside the v1
wire format. The library never parses a business question.

- [CAL05 · Add typed comparisons with explicit bases and per-result work](Documentation/BusinessMetrics.md)
- [CAL06 · Reconcile the volume, mix and price bridge](Documentation/RevenueBridge.md)
- [CAL07 · Evaluate bounded operating scenarios and sensitivity grids](Documentation/Scenarios.md)
- [CAL08 · Solve linear targets and verify discrete thresholds](Documentation/Targets.md)
- [CAL12 · Bound rational root and bracket searches](Documentation/Numerics.md)
- [CAL09 · Add calendar comparisons, trend and bounded CAGR](Documentation/Periods.md)
- [CAL10 · Trace periodic cash flows, payback and IRR coverage](Documentation/Investment.md)
- [CAL11 · Add exact descriptive estimators and certified dispersion](Documentation/Statistics.md)
