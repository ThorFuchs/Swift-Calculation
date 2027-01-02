"""Recompute the fourteen business analyses from textbook definitions and compare every result.

python3 check.py cases > cases.jsonl
python3 check.py compare cases.jsonl results.jsonl

Uses only the standard library and none of the Swift code. Where a second formula exists it is used here:
pairwise differences for Gini, normal equations for the trend, 120-digit decimals for the annuity factor and roots, a term-by-term sum for bonds and
closed book values for depreciation. The simulation is repeated with the same published generator in Python floats.
"""
import json
import math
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

    for method in ("straight", "digits", "declining", "switching"):
        for years, months in ((1, 12), (4, 12), (4, 3), (13, 7), (40, 1)):
            cost = r.randint(1000, 10**6)
            yield {"tool": "depreciation", "method": method, "years": years, "months": months,
                   "columns": {"cost": [f"{cost}.{r.randint(0, 99):02d}"], "salvage": [str(r.choice([0, cost // 9]))], "rate": [f"0.{r.randint(5, 45):02d}"]}}
    for n in (2, 3, 12, 32):
        prices = [f"{v}.{r.randint(0, 99):02d}" for v in r.sample(range(5, 60), n)]
        yield {"tool": "elasticity", "columns": {"price": prices, "quantity": [str(round(9000 - 90 * float(p)) + r.randint(-200, 200)) for p in prices],
                                                 "cost": [str(r.randint(1, 20))]}}
    for n in (1, 2, 9, 32):
        yield {"tool": "priceIndex", "columns": {k: [money(200) for _ in range(n)] for k in ("p0", "p1", "q0", "q1")}}
    for periods in (1, 7, 60):
        yield {"tool": "customerValue", "periods": periods, "columns": {"margin": [money(400)], "retention": [f"0.{r.randint(50, 98)}"],
                                                                        "rate": [f"0.0{r.randint(1, 9999):04d}"], "cost": [money(300)]}}
    for n in (2, 3, 6, 15, 41):
        flows = ["-" + money(9000)] + [r.choice(["", "", "", "-"]) + money(2500) for _ in range(n - 1)]
        flows[-1] = flows[-1].lstrip("-")
        yield {"tool": "modifiedReturn", "columns": {"cash": flows, "finance": [f"0.0{r.randint(1, 999):03d}"], "reinvest": [f"0.0{r.randint(1, 999):03d}"]}}
    for _ in range(5):
        yield {"tool": "orderQuantity", "columns": {"demand": [money(10**r.randint(1, 6))], "order": [money(300)], "holding": [money(40)],
                                                    "current": [money(900)], "lead": [str(r.randint(1, 60))], "reserve": [str(r.randint(0, 90))]}}
    for basis in ("yield", "price"):
        for years, per in ((1, 1), (2, 1), (7, 2), (30, 2), (40, 4)):
            item = {"tool": "bond", "basis": basis, "years": years, "perYear": per, "columns": {"face": ["1000"], "coupon": [f"0.0{r.randint(0, 999):03d}"]}}
            item["columns"]["given"] = [f"0.0{r.randint(1, 999):03d}" if basis == "yield" else str(r.randint(850, 1100))]
            yield item
    yield {"tool": "bond", "basis": "yield", "years": 10, "perYear": 1, "columns": {"face": ["1000"], "coupon": ["0.01"], "given": ["-0.005"]}}
    for _ in range(3):
        yield {"tool": "capitalCost", "columns": {"equity": [money(10**6)], "debt": [money(10**6)], "free": ["0.0231"], "beta": [f"1.{r.randint(0, 99):02d}"],
                                                  "premium": ["0.0555"], "rate": ["0.0417"], "tax": ["0.2983"]}}
    for basis in ("growth", "multiple"):
        for n in (1, 5, 20):
            yield {"tool": "companyValue", "basis": basis, "columns": {
                "cash": [money(5000) for _ in range(n)], "rate": [f"0.{r.randint(70, 130):03d}"], "driver": ["0.015" if basis == "growth" else "7.5"],
                "metric": [money(9000)], "debt": [money(8000)], "shares": [str(r.randint(10, 5000))]}}
    for seed, trials in ((1, 1000), (20270102, 10000), (2**64 - 1, 40000)):
        yield {"tool": "monteCarlo", "seed": seed, "trials": trials, "thresholds": ["0", "1500.5"],
               "inputs": [["units", "triangular", "800", "1000", "1500"], ["price", "uniform", "11", "13"], ["cost", "normal", "7", "0.5"], ["fixed", "fixed", "4000"]],
               "terms": [["+", "units", "price"], ["-", "units", "cost"], ["-", "fixed"]],
               "columns": {"units": ["800", "1000", "1500"], "price": ["11", "13"], "cost": ["7", "0.5"], "fixed": ["4000"]}}


def first(c):
    return {k: F(v[0]) for k, v in c["columns"].items()}


def root(value, degree):
    """120 digits. Returned as a fraction, like every other expected value."""
    d = Decimal(value.numerator) / Decimal(value.denominator)
    return F(d ** (Decimal(1) / degree)) if d else F(0)


def depreciation(c):
    v, years, months = first(c), c["years"], c["months"]
    cost, rest, rate = v["cost"], v["salvage"], v["rate"]
    cent = lambda x: F(math.floor(x * 100 + F(1, 2)), 100)
    ends = [months + 12 * k for k in range(years)] + ([years * 12] if months < 12 else [])
    out, book, total, switched = {}, cost, F(0), False

    def digits(month):
        """Share used up after a number of months, straight-line inside each year of use."""
        full, part = divmod(month, 12)
        used = sum(years - k for k in range(full)) + F(part, 12) * (years - full)
        return F(used) / sum(range(1, years + 1))
    for k, end in enumerate(ends):
        start = ends[k - 1] if k else 0
        if c["method"] == "straight":
            amount = (cost - rest) * F(end - start, 12 * years)
        elif c["method"] == "digits":
            amount = (cost - rest) * (digits(end) - digits(start))
        else:
            amount = book * rate * F(end - start, 12)
            level = (book - rest) * F(end - start, 12 * years - start)
            if c["method"] == "switching" and (switched or level >= amount):
                amount, switched = level, True
        amount = min(cent(amount), book - rest) if end < 12 * years else book - rest
        book, total = book - amount, total + amount
        out |= {f"depreciation.year{k + 1}": amount, f"accumulated.year{k + 1}": total, f"bookValue.year{k + 1}": book}
    return out | {"total": total, "residual": F(0)}


def elasticity(c):
    p, q = ([F(x) for x in c["columns"][k]] for k in ("price", "quantity"))
    n, cost = len(p), F(c["columns"]["cost"][0])
    out = {f"revenue.r{i}": p[i] * q[i] for i in range(n)}
    ranked = sorted(range(n), key=lambda i: p[i])
    for a, b in zip(ranked, ranked[1:]):
        out[f"elasticity.r{b}"] = ((q[b] - q[a]) / ((q[a] + q[b]) / 2)) / ((p[b] - p[a]) / ((p[a] + p[b]) / 2))
    slope = (n * sum(a * b for a, b in zip(p, q)) - sum(p) * sum(q)) / (n * sum(a * a for a in p) - sum(p) ** 2)
    cut = (sum(q) - slope * sum(p)) / n
    out |= {"slope": slope, "intercept": cut, "meanElasticity": slope * sum(p) / sum(q)}
    for name, unit in (("revenue", F(0)), ("profit", cost)):
        best = -(cut - slope * unit) / (2 * slope)
        out |= {name + "Price": best, name + "Quantity": cut + slope * best, "maximum" + name.capitalize(): (best - unit) * (cut + slope * best)}
    return out


def price_index(c):
    p0, p1, q0, q1 = ([F(x) for x in c["columns"][k]] for k in ("p0", "p1", "q0", "q1"))
    dot = lambda a, b: sum(x * y for x, y in zip(a, b))
    old = dot(p0, q0)
    # Laspeyres as a mean of price relatives with old weights, Paasche as a harmonic mean with new ones.
    lp, lq = sum(b / a * a * q / old for a, b, q in zip(p0, p1, q0)), sum(b / a * a * p / old for a, b, p in zip(q0, q1, p0))
    pp = dot(p1, q1) / sum(x * y * a / x for x, y, a in zip(p1, q1, p0))
    pq = dot(p1, q1) / sum(x * y * a / y for x, y, a in zip(p1, q1, q0))
    out = {"oldValue": old, "newValue": dot(p1, q1), "deflatedValue": dot(p0, q1), "valueIndex": 100 * dot(p1, q1) / old, "residual": F(0),
           "laspeyresPrice": 100 * lp, "paaschePrice": 100 * pp, "laspeyresQuantity": 100 * lq, "paascheQuantity": 100 * pq,
           "fisherPrice": 100 * root(lp * pp, 2), "fisherQuantity": 100 * root(lq * pq, 2)}
    return out | {f"contribution.r{i}": 100 * (b - a) * q / old for i, (a, b, q) in enumerate(zip(p0, p1, q0))}


def customer_value(c):
    v = first(c)
    grow, x = 1 + v["rate"], v["retention"] / (1 + v["rate"])
    value = lambda n: v["margin"] / grow * (1 - x**n) / (1 - x)
    out = {f"value.period{n}": value(n) for n in range(1, c["periods"] + 1)}
    end = value(c["periods"])
    out |= {"value": end, "netValue": end - v["cost"], "valueToCost": end / v["cost"], "lifetime": 1 / (1 - v["retention"]),
            "unlimitedValue": v["margin"] / (grow - v["retention"])}
    hits = [n for n in range(1, c["periods"] + 1) if value(n) >= v["cost"]]
    return out | {"payback": F(hits[0]) if hits else None}


def modified_return(c):
    flows = [F(x) for x in c["columns"]["cash"]]
    down, up, last = 1 + F(c["columns"]["finance"][0]), 1 + F(c["columns"]["reinvest"][0]), len(flows) - 1
    present = -sum(f / down**t for t, f in enumerate(flows) if f < 0)
    future = sum((f * up ** (last - t) for t, f in enumerate(flows) if f > 0), F(0))
    return {"presentOutflows": present, "futureInflows": future, "modifiedReturn": 100 * (root(future / present, last) - 1)}


def order_quantity(c):
    v = first(c)
    d, s, h = v["demand"], v["order"], v["holding"]
    cost = lambda lot: d * s / lot + lot * h / 2
    best = root(2 * d * s / h, 2)
    lot = min(range(max(1, int(best) - 2), int(best) + 4), key=cost)
    return {"quantity": best, "ordersPerYear": root(d * h / (2 * s), 2), "daysBetweenOrders": 365 * root(2 * s / (h * d), 2), "cost": root(2 * d * s * h, 2),
            "lot": F(lot), "lotCost": cost(lot), "currentCost": cost(v["current"]), "saving": cost(v["current"]) - cost(lot),
            "reorderPoint": d * v["lead"] / 365 + v["reserve"]}


def bond(c):
    dec = lambda x: Decimal(c["columns"][x][0])
    face, per, n = dec("face"), c["perYear"], c["years"] * c["perYear"]
    flows = [face * dec("coupon") / per + (face if t == n else 0) for t in range(1, n + 1)]
    value = lambda y: sum(f / (1 + y / per) ** t for t, f in enumerate(flows, 1))
    slope = lambda y: -sum(t * f / (1 + y / per) ** (t + 1) for t, f in enumerate(flows, 1)) / per
    y = dec("given")
    if c["basis"] == "price":
        target, y = y, dec("coupon")
        for _ in range(12):
            y -= (value(y) - target) / slope(y)
        # The package reports values at the yield rounded to 12 decimals.
        y = round(y, 12)
    price, step = value(y), 1 + y / per
    modified = -slope(y) / price
    convexity = sum(t * (t + 1) * f / step ** (t + 2) for t, f in enumerate(flows, 1)) / price / per**2
    return {k: F(x) for k, x in {
        "yield": 100 * y, "price": price, "pricePercent": 100 * price / face, "currentYield": 100 * face * dec("coupon") / price,
        "macaulayDuration": modified * step, "modifiedDuration": modified, "convexity": convexity, "basisPointValue": modified * price / 10000}.items()}


def capital_cost(c):
    v = first(c)
    own, after = v["free"] + v["beta"] * v["premium"], v["rate"] * (1 - v["tax"])
    share = v["equity"] / (v["equity"] + v["debt"])
    return {k: 100 * x for k, x in {"equityWeight": share, "debtWeight": 1 - share, "costOfEquity": own, "costOfDebt": after,
                                    "costOfCapital": after + share * (own - after)}.items()}


def company_value(c):
    v, flows = first(c), [F(x) for x in c["columns"]["cash"]]
    n = len(flows)

    def value(rate, driver):
        end = flows[-1] * (1 + driver) / (rate - driver) if c["basis"] == "growth" else v["metric"] * driver
        # Discounted from the last year backwards.
        total = end
        for f in reversed(flows):
            total = (total + f) / (1 + rate)
        return total, end
    total, end = value(v["rate"], v["driver"])
    now = end / (1 + v["rate"]) ** n
    out = {f"present.r{i}": f / (1 + v["rate"]) ** (i + 1) for i, f in enumerate(flows)}
    out |= {"presentCash": total - now, "terminalValue": end, "presentTerminal": now, "enterpriseValue": total, "terminalShare": 100 * now / total,
            "equityValue": total - v["debt"], "valuePerShare": (total - v["debt"]) / v["shares"]}
    for a, x in (("lower", -1), ("base", 0), ("upper", 1)):
        for b, y in (("lower", -1), ("base", 0), ("upper", 1)):
            out[f"table.{a}Rate.{b}Terminal"] = value(v["rate"] + F(x, 100), v["driver"] + F(5 * y, 1000))[0]
    return out


def monte_carlo(c):
    mask = 2**64 - 1

    def stream(state):
        while True:
            state = (state + 0x9E3779B97F4A7C15) & mask
            z = ((state ^ state >> 30) * 0xBF58476D1CE4E5B9) & mask
            z = ((z ^ z >> 27) * 0x94D049BB133111EB) & mask
            yield z ^ z >> 31

    def draws(shape, p, seed):
        bits = stream(seed)
        unit = lambda: (next(bits) >> 11) / 2**53
        while True:
            if shape == "fixed":
                yield p[0]
            elif shape == "uniform":
                yield p[0] + (p[1] - p[0]) * unit()
            elif shape == "triangular":
                u, width = unit(), p[2] - p[0]
                yield p[0] + math.sqrt(u * width * (p[1] - p[0])) if u * width < p[1] - p[0] else p[2] - math.sqrt((1 - u) * width * (p[2] - p[1]))
            else:
                x, y = 2 * unit() - 1, 2 * unit() - 1
                if 0 < x * x + y * y < 1:
                    yield p[0] + p[1] * x * math.sqrt(-2 * math.log(x * x + y * y) / (x * x + y * y))
    keys, n = stream(c["seed"]), c["trials"]
    columns = {}
    for name, shape, *p in c["inputs"]:
        source = draws(shape, [float(x) for x in p], next(keys))
        columns[name] = [next(source) for _ in range(n)]
    means = {name: {"fixed": lambda p: p[0], "uniform": lambda p: sum(p) / 2, "triangular": lambda p: sum(p) / 3, "normal": lambda p: p[0]}[shape]([F(x) for x in p])
             for name, shape, *p in c["inputs"]}
    total = lambda values: sum((1 if sign == "+" else -1) * math.prod(values[f] for f in factors) for sign, *factors in c["terms"])
    y = [total({k: v[i] for k, v in columns.items()}) for i in range(n)]
    ranked, center = sorted(y), math.fsum(y) / n
    spread = math.fsum((v - center) ** 2 for v in y)
    deviation = math.sqrt(spread / (n - 1))
    out = {"expected": total(means), "mean": center, "standardDeviation": deviation, "standardError": deviation / math.sqrt(n), "minimum": ranked[0], "maximum": ranked[-1]}
    for p in (5, 10, 25, 50, 75, 90, 95):
        k, part = divmod(p * (n - 1), 100)
        out[f"percentile.{p}"] = ranked[k] * (1 - part / 100) + ranked[min(k + 1, n - 1)] * part / 100
    for i, limit in enumerate(c["thresholds"]):
        out[f"probabilityBelow.{i}"] = 100 * sum(v < float(limit) for v in y) / n
    for name, shape, *_ in c["inputs"]:
        if shape != "fixed":
            x, middle = columns[name], math.fsum(columns[name]) / n
            out["correlation." + name] = math.fsum((a - middle) * (b - center) for a, b in zip(x, y)) / math.sqrt(math.fsum((a - middle) ** 2 for a in x) * spread)
    # Within four standard errors of the exact mean, or the generator is biased.
    assert abs(center - float(out["expected"])) < 4 * out["standardError"]
    return out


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


TOOLS = {"concentration": concentration, "forecast": forecast, "ratios": ratios, "loan": loan, "depreciation": depreciation, "elasticity": elasticity,
          "priceIndex": price_index, "customerValue": customer_value, "modifiedReturn": modified_return, "orderQuantity": order_quantity, "bond": bond,
          "capitalCost": capital_cost, "companyValue": company_value, "monteCarlo": monte_carlo}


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
        expected = TOOLS[case["tool"]](case)
        missing = {key for key, value in expected.items() if value is None}
        if expected.keys() - missing != result["values"].keys() or missing != result["undefined"].keys():
            failures.append(f"case {number} {case['tool']} ids {sorted((expected.keys() - missing) ^ result['values'].keys())[:5]}")
        for key in expected.keys() & result["values"].keys():
            value = expected[key]
            places = len(result["values"][key].partition(".")[2])
            # Sampled values are floats summed in another order. They agree to a relative 1e-9.
            if isinstance(value, float):
                if abs(value - float(result["values"][key])) > 1e-8 + 1e-9 * abs(value):
                    failures.append(f"case {number} {case['tool']} {key} {result['values'][key]} expected {value}")
                compared += 1
                continue
            # round() on a fraction is half-even, the display rule of the package.
            if round(value * 10**places) != int(result["values"][key].replace(".", "")):
                failures.append(f"case {number} {case['tool']} {key} {result['values'][key]} expected {float(value)}")
            compared += 1
    print(json.dumps({"ok": not failures, "cases": len(given), "values": compared, "failures": failures[:10]}))
    sys.exit(bool(failures))


main()
