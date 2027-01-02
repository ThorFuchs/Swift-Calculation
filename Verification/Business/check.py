"""Recompute the four business analyses from textbook definitions and compare every result.

python3 check.py cases > cases.jsonl
python3 check.py compare cases.jsonl results.jsonl

Uses only the standard library and none of the Swift code. Where a second formula exists it is used here:
pairwise differences for Gini, normal equations for the trend, 120-digit decimals for the annuity factor.
"""
import json
import random
import sys
from decimal import Decimal, ROUND_HALF_UP, getcontext
from fractions import Fraction as F

getcontext().prec = 120
CENT = Decimal("0.01")


def cases():
    r = random.Random(20270102)
    money = lambda top: f"{r.randint(1, top)}.{r.randint(0, 99):02d}"
    for n in (1, 2, 5, 16, 64):
        for part in (False, True):
            values = [money(10**r.randint(1, 7)) for _ in range(n)]
            if n > 2:
                values[1] = values[0]
                values[2] = "0"
            item = {"tool": "concentration", "columns": {"value": values}, "top": [1, 3, 5]}
            if part:
                item["columns"]["total"] = [str(int(sum(map(F, values))) + r.randint(1, 10**6))]
            yield item
    for size, n in ((1, 6), (1, 15), (4, 13), (4, 30), (12, 40), (12, 64)):
        values = [f"{1000 + 13 * i + (i % size) * 40 + r.randint(-60, 60)}.{r.randint(0, 9)}" for i in range(n)]
        yield {"tool": "forecast", "columns": {"value": values}, "year": 2020, "slot": r.randint(1, size),
               "frequency": size, "horizon": r.randint(1, 12), "holdout": min(12, n // 3),
               "alpha": f"0.{r.randint(1, 9)}", "beta": f"0.{r.randint(10, 99)}"}
    for _ in range(4):
        assets = [r.randint(5000, 9000) for _ in range(2)]
        debt = [r.randint(1000, 4000) for _ in range(2)]
        names = {"revenue": 12000, "costOfSales": 7000, "operatingProfit": 1500, "interest": 200, "netIncome": 900,
                 "currentAssets": 3000, "inventory": 900, "cash": 500, "currentLiabilities": 1400}
        columns = {k: [str(v + r.randint(-99, 99)), "1"] for k, v in names.items()}
        columns |= {"totalAssets": list(map(str, assets)), "totalLiabilities": list(map(str, debt)),
                    "equity": [str(a - d) for a, d in zip(assets, debt)]}
        yield {"tool": "ratios", "columns": columns}
    for repayment in ("annuity", "equal", "bullet", "initial"):
        for years, per in ((1, 1), (10, 1), (7, 2), (5, 4), (30, 12), (40, 12)):
            item = {"tool": "loan", "repayment": repayment, "years": years, "perYear": per,
                    "columns": {"principal": [money(10**6)], "rate": [f"0.0{r.randint(1, 9999):04d}"]}}
            if repayment == "initial":
                item["columns"]["initial"] = [f"0.0{r.randint(1, 9)}"]
            yield item
    yield {"tool": "loan", "repayment": "annuity", "years": 3, "perYear": 12, "columns": {"principal": ["1000"], "rate": ["0"]}}


def concentration(c):
    x = [F(v) for v in c["columns"]["value"]]
    listed = sum(x)
    total = F(c["columns"]["total"][0]) if "total" in c["columns"] else listed
    out = {"total": total}
    ranked = sorted(range(len(x)), key=lambda i: (-x[i], i))
    members = {"A": [], "B": [], "C": []}
    for place, i in enumerate(ranked):
        before = 100 * sum(x[j] for j in ranked[:place]) / total
        members["A" if before < 80 else "B" if before < 95 else "C"].append(x[i])
        out[f"share.r{i}"] = 100 * x[i] / total
        out[f"cumulative.r{i}"] = before + 100 * x[i] / total
    for k in c["top"]:
        if k <= len(x):
            out[f"top.{k}"] = 100 * sum(sorted(x)[-k:]) / total
    for name, group in members.items():
        out[f"class.{name}.count"] = F(len(group))
        out[f"class.{name}.share"] = 100 * sum(group, F(0)) / total
    hhi = sum((100 * v / total) ** 2 for v in x)
    if total == listed and "total" not in c["columns"]:
        out |= {"hhi": hhi, "effectiveNumber": 10000 / hhi,
                "gini": sum(abs(a - b) for a in x for b in x) / (2 * len(x) * listed)}
    else:
        other = 100 * (1 - listed / total)
        out |= {"other": other, "hhi.minimum": hhi, "hhi.maximum": hhi + other**2}
    return out


def project(y, method, size, steps, alpha, beta):
    n = len(y)
    if method == "naive":
        return [y[-1]] * steps
    if method == "seasonalNaive":
        full = list(y)
        for _ in range(steps):
            full.append(full[-size])
        return full[n:]
    if method in ("trend", "seasonalTrend"):
        sx, sy = F(n * (n - 1), 2), sum(y)
        sxx, sxy = F(sum(i * i for i in range(n))), sum(i * v for i, v in enumerate(y))
        slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
        cut = (sy - slope * sx) / n
        season = [F(0)] * size
        if method == "seasonalTrend":
            for s in range(size):
                group = [y[i] - cut - slope * i for i in range(n) if i % size == s]
                season[s] = sum(group) / len(group)
            season = [s - sum(season) / size for s in season]
        return [cut + slope * i + season[i % size] for i in range(n, n + steps)]
    if method == "smoothing":
        # Closed weights instead of the recursion.
        level = (1 - alpha) ** (n - 1) * y[0] + sum(alpha * (1 - alpha) ** (n - 1 - i) * y[i] for i in range(1, n))
        return [level] * steps
    # Holt in error-correction form.
    level, slope = y[1], y[1] - y[0]
    for v in y[2:]:
        error = v - level - slope
        level, slope = level + slope + alpha * error, slope + alpha * beta * error
    return [level + h * slope for h in range(1, steps + 1)]


def forecast(c):
    y, size, hold = [F(v) for v in c["columns"]["value"]], c["frequency"], c["holdout"]
    alpha, beta = F(c["alpha"]), F(c["beta"])
    unit = {1: "year", 4: "quarter", 12: "month"}[size]
    methods = ["naive", "trend", "smoothing", "holt"] + (["seasonalNaive", "seasonalTrend"] if size > 1 else [])
    out, mean = {}, {}
    for m in methods:
        for h, v in enumerate(project(y, m, size, c["horizon"], alpha, beta)):
            years, slot = divmod(c["slot"] - 1 + len(y) + h, size)
            out[f"{m}.y{c['year'] + years}{unit}{slot + 1}"] = v
        errors = [p - a for p, a in zip(project(y[:-hold], m, size, hold, alpha, beta), y[-hold:])]
        mean[m] = sum(map(abs, errors)) / hold
        out["meanAbsoluteError." + m] = mean[m]
        out["bias." + m] = sum(errors) / hold
        out["meanAbsolutePercentageError." + m] = 100 * sum(abs(e) / a for e, a in zip(errors, y[-hold:])) / hold
    for m in methods:
        out["rank." + m] = F(1 + sum(v < mean[m] for v in mean.values()))
    return out


def ratios(c):
    v = {k: F(x[0]) for k, x in c["columns"].items()}
    avg = {k: (F(c["columns"][k][0]) + F(c["columns"][k][1])) / 2 for k in ("totalAssets", "equity")}
    return {
        "grossMargin": 100 - 100 * v["costOfSales"] / v["revenue"],
        "operatingMargin": 100 * v["operatingProfit"] / v["revenue"],
        "netMargin": 100 * v["netIncome"] / v["revenue"],
        "workingCapital": v["currentAssets"] - v["currentLiabilities"],
        "currentRatio": v["currentAssets"] / v["currentLiabilities"],
        "quickRatio": (v["currentAssets"] - v["inventory"]) / v["currentLiabilities"],
        "cashRatio": v["cash"] / v["currentLiabilities"],
        "equityRatio": 100 * v["equity"] / v["totalAssets"],
        "debtToEquity": v["totalLiabilities"] / v["equity"],
        "interestCoverage": v["operatingProfit"] / v["interest"],
        "balanceDifference": F(0),
        "returnOnCapitalEmployed": 100 * v["operatingProfit"] / (v["totalAssets"] - v["currentLiabilities"]),
        "returnOnAssets": 100 * v["netIncome"] / avg["totalAssets"],
        "returnOnEquity": 100 * v["netIncome"] / avg["equity"],
        "assetTurnover": v["revenue"] / avg["totalAssets"],
        "equityMultiplier": avg["totalAssets"] / avg["equity"],
    }


def loan(c):
    cent = lambda v: v.quantize(CENT, ROUND_HALF_UP)
    amount, annual = (Decimal(c["columns"][k][0]) for k in ("principal", "rate"))
    per, n = c["perYear"], c["years"] * c["perYear"]
    kind, out, level = c["repayment"], {}, None
    if kind == "annuity":
        # Present value of an ordinary annuity, summed term by term.
        level = cent(amount / sum((1 + annual / per) ** -k for k in range(1, n + 1)))
    if kind == "initial":
        level = cent(amount * (annual + Decimal(c["columns"]["initial"][0])) / per)
    if level is not None:
        out["payment"] = F(level)
    balance, interest_sum, paid, number, last = amount, 0, 0, 0, 0
    for k in range(n):
        interest = cent(balance * annual / per)
        part = level - interest if level is not None else cent(amount / n) if kind == "equal" else Decimal(0)
        if part >= balance or (k == n - 1 and kind != "initial"):
            part = balance
        balance -= part
        last, number = interest + part, number + 1
        interest_sum, paid = interest_sum + interest, paid + last
        year = k // per + 1
        for key, v in (("interest", interest), ("principal", part)):
            out[f"{key}.year{year}"] = out.get(f"{key}.year{year}", 0) + F(v)
        out[f"balance.year{year}"] = F(balance)
        if balance == 0:
            break
    return out | {"payments": F(number), "lastPayment": F(last), "totalInterest": F(interest_sum), "totalPaid": F(paid),
                  "remainingBalance": F(balance), "residual": F(0),
                  "effectiveRate": 100 * ((1 + F(annual) / per) ** per - 1)}


def main():
    if sys.argv[1] == "cases":
        for item in cases():
            print(json.dumps(item))
        return
    given, results = ([json.loads(line) for line in open(p)] for p in sys.argv[2:4])
    compared, failures = 0, []
    if len(given) != len(results) or not given:
        failures.append("case count")
    for number, (case, result) in enumerate(zip(given, results)):
        expected = {"concentration": concentration, "forecast": forecast, "ratios": ratios, "loan": loan}[case["tool"]](case)
        if expected.keys() != result["values"].keys() or result["undefined"]:
            failures.append(f"case {number} {case['tool']} ids {sorted(expected.keys() ^ result['values'].keys())[:5]}")
        for key in expected.keys() & result["values"].keys():
            value = expected[key]
            places = len(result["values"][key].partition(".")[2])
            # round() on a fraction is half-even, the display rule of the package.
            if round(value * 10**places) != int(result["values"][key].replace(".", "")):
                failures.append(f"case {number} {case['tool']} {key} {result['values'][key]} expected {float(value)}")
            compared += 1
    print(json.dumps({"ok": not failures, "cases": len(given), "values": compared, "failures": failures[:10]}))
    sys.exit(bool(failures))


main()
