# Monte Carlo simulation

[`MonteCarlo`](../Sources/Calculation/MonteCarlo.swift) shows the range of an
outcome if its inputs are uncertain. The model is a sum of products.

```swift
func cell(_ input: String, _ row: String) -> InputReference {
    .init(ref: "case@1", column: input, row: row)
}
let simulation = MonteCarlo([
    .init("units", unit: "pieces", .triangular(low: cell("units", "low"), mode: cell("units", "mode"), high: cell("units", "high"))),
    .init("margin", unit: "EUR", .uniform(low: cell("margin", "low"), high: cell("margin", "high"))),
    .init("fixed", unit: "EUR", .fixed(cell("fixed", "value")))
], terms: [.init(["units", "margin"]), .init(["fixed"], subtracted: true)],
   unit: "EUR", thresholds: ["0"], seed: 42)
```

| Distribution | Parameters | Use |
| --- | --- | --- |
| `fixed` | value | known input |
| `uniform` | low, high | only the limits are known |
| `triangular` | low, mode, high | expert estimate with a most likely value |
| `normal` | mean, standard deviation | measured spread. Not truncated, so values can become negative |

One to eight inputs, up to eight terms, 1,000 to 40,000 trials and up to eight
thresholds. Each input occurs at most once per term. Names are ASCII letters and
digits. The caller vouches that every product has the unit of the outcome.

## Results

- `expected` is the exact mean of the model, computed with fractions.
- `mean`, `standardDeviation`, `standardError`, `minimum`, `maximum` and
  `percentile.5` to `percentile.95` describe the sampled outcomes. The distance
  between `mean` and `expected` should be a few standard errors at most.
- `probabilityBelow.N` is the share of outcomes strictly below a threshold. Its
  standard error is in the notes.
- `correlation.<input>` is the linear correlation of an input with the outcome.
  The largest absolute value shows the strongest driver.

Every sampled result carries the note `basis: simulated`. More trials reduce the
sampling error. They do not improve a wrong assumption about an input.

## Limits

Inputs are independent. If price and volume move together, the real spread can be
larger or smaller than shown. Correlated inputs and cash flows over several
periods are planned in
[#60](https://github.com/ThorFuchs/Swift-Analytics-Engine/issues/60).

## Reproducibility

Sampling is the one place in this package that uses binary floating point. It is
limited to IEEE binary64 addition, subtraction, multiplication, division and
square root, with a logarithm built from them. System functions that differ
between platforms are not used. The seed and the number of trials are part of the
plan. Each input has its own stream, so adding one keeps the draws of the others.

Identical output in debug and release is checked on Linux x86_64. Other platforms
follow from the operations used but have not been run.

Random bits come from SplitMix64, tested against published reference values. It is
not suitable for cryptography.
