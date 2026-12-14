"""Summaries of the cgroup tests.
usage: report.py ROUND_DIR      one line for a c1 round, or a timeline of a c2 or c4 run
       report.py RESULTS_DIR    tables of every test in results/cgroup/<date>, and charts (PNG)
                                next to them when matplotlib is installed"""
import glob, os, re, statistics, sys

VARIANTS = "xdp-hash xdp-awfd ipvs-rr ipvs-wlc nft-rr ipt-rr nginx-lc haproxy-lc".split()
SCENARIOS = "1-1-1 1-1-0.5 1-0.5-0.5 1-0.5-0.25".split()
LEVELS = "50 60 70 80 90".split()
UNIT_MS = {"us": 0.001, "ms": 1, "s": 1000, "m": 60000}


def read(path):
    return open(path).read() if os.path.exists(path) else ""


def info(d):
    return dict(field.split("=", 1) for field in read(f"{d}/info.txt").split())


def wrk2(path):
    """Requests/sec, run time, latency percentiles in ms, and failed requests."""
    text = read(path)
    result = {"rps": 0.0, "seconds": 1.0, "errors": 0, "p": {}}
    for line in text.splitlines():
        if m := re.match(r"\s*([\d.]+)%\s+([\d.]+)(us|ms|s|m)\s*$", line):
            result["p"].setdefault(float(m[1]), float(m[2]) * UNIT_MS[m[3]])
    if m := re.search(r"Requests/sec:\s+([\d.]+)", text):
        result["rps"] = float(m[1])
    if m := re.search(r"requests in ([\d.]+)s", text):
        result["seconds"] = float(m[1])
    if m := re.search(r"Socket errors: connect (\d+), read (\d+), write (\d+), timeout (\d+)", text):
        result["errors"] += sum(map(int, m.groups()))
    if m := re.search(r"Non-2xx or 3xx responses: (\d+)", text):
        result["errors"] += int(m[1])
    return result


def counters(line):
    """backends.sh line -> [(requests, cpu_us, throttled_us)] for backends 1 2 3."""
    values = [float(v) for v in line.split()[-9:]]
    return [values[k:k + 3] for k in (0, 3, 6)]


def awfd(path):
    """(time or None, backend 1-3, U %, Us %, w) for every backend in every round of xdp_lb_awfd -v."""
    rows = []
    for line in read(path).splitlines():
        first = line.split()[0] if line.strip() else ""
        for m in re.finditer(r"192\.168\.20(\d)\.2 U=(\d+) Us=(\d+) w=(\d+)", line):
            rows.append((float(first) if "." in first else None, int(m[1]),
                         int(m[2]) / 10, int(m[3]) / 10, int(m[4])))
    return rows


def triple(values, fmt="{:.0f}"):
    return "/".join(fmt.format(v) for v in values)


def percentile(values, p):
    values = sorted(values)
    return values[min(len(values) - 1, int(len(values) * p / 100))] if values else float("nan")


def round_summary(d):
    """The numbers of one c1 round."""
    meta, w = info(d), wrk2(f"{d}/wrk2.txt")
    before = counters(read(f"{d}/c-before.txt"))
    after = counters(read(f"{d}/c-after.txt"))
    quota = [float(q) for q in meta["quota"].split(",")]
    served = [a[0] - b[0] for a, b in zip(after, before)]
    mpstat = [l.split() for l in read(f"{d}/b-mpstat.txt").splitlines() if l.startswith("Average:")]
    weights = {}
    for _, backend, _, _, weight in awfd(f"{d}/awfd.txt"):
        weights.setdefault(backend, []).append(weight)
    return {
        **meta, **w,
        "served_pct": 100 * w["rps"] / float(meta["capacity" if meta["level"] == "sat" else "rate"]),
        "share": [100 * s / max(sum(served), 1) for s in served],
        "fair": [100 * q / sum(quota) for q in quota],
        "cpu": [100 * (a[1] - b[1]) / 1e6 / w["seconds"] / (q / 100) for a, b, q in zip(after, before, quota)],
        "throttled": [100 * (a[2] - b[2]) / 1e6 / w["seconds"] for a, b in zip(after, before)],
        "b_cpu": [100 - float(r[-1]) for r in mpstat if r[1] == "all"][:1] or [float("nan")],
        "b_core": max([100 - float(r[-1]) for r in mpstat if r[1].isdigit()] or [float("nan")]),
        "w": [statistics.mean(weights[b]) for b in (1, 2, 3)] if len(weights) == 3 else None,
    }


def print_round(d):
    r = round_summary(d)
    p = r["p"]
    line = (f"{r['scenario']:<10} {r['variant']:<10} {r['level']:>3}%: served {r['rps']:.0f} req/s "
            f"({r['served_pct']:.0f}%)  p50 {p.get(50.0, float('nan')):.1f} p99 {p.get(99.0, float('nan')):.1f} "
            f"p99.9 {p.get(99.9, float('nan')):.1f} ms  errors {r['errors']} | share {triple(r['share'])}% "
            f"(fair {triple(r['fair'])}) | cpu {triple(r['cpu'])}% of quota, throttled {triple(r['throttled'])}% "
            f"| B {r['b_cpu'][0]:.0f}% (core max {r['b_core']:.0f}%)")
    print(line + (f" | awfd w {triple(r['w'], '{:.1f}')}" if r["w"] else ""))


def events(d):
    return [(float(l.split()[0]), " ".join(l.split()[1:])) for l in read(f"{d}/events.txt").splitlines()]


def users(d):
    """(seconds from start, ms, HTTP code) of every new user of a c2 or c4 run."""
    start = events(d)[0][0]
    return [(float(t) - start, float(s) * 1000, code) for t, s, code in
            (l.split() for l in read(f"{d}/users.txt").splitlines())]


def timeline(d, step=5):
    """5 s windows of a c2 or c4 run: share of each backend, CPU of backend 3, awfd weights, users.
    About 50 users per window, so their p90 is shown, not a p99 that would be the slowest one."""
    start = events(d)[0][0]
    samples = [(float(l.split()[0]) - start, counters(l)) for l in read(f"{d}/backends.txt").splitlines()
               if len(l.split()) == 10]
    users_ = users(d)
    weights = [(t - start, b, w) for t, b, _, _, w in awfd(f"{d}/awfd.txt")]
    rows = []
    for t0 in range(0, int(samples[-1][0]) if samples else 0, step):
        times_inside = [t for t, c in samples if t0 <= t <= t0 + step]
        inside = [c for t, c in samples if t0 <= t <= t0 + step]
        if len(inside) < 2 or inside[-1][0][0] - inside[0][0][0] < 100:
            continue    # no load in this window (each reading of the counters is itself 1 request)
        seconds = times_inside[-1] - times_inside[0]
        served = [inside[-1][b][0] - inside[0][b][0] for b in range(3)]
        times = [s for t, s, code in users_ if t0 <= t < t0 + step and code == "200"]
        window_w = [[w for t, b, w in weights if t0 <= t < t0 + step and b == k] for k in (1, 2, 3)]
        rows.append({
            "t": t0,
            "events": [text for t, text in events(d)[1:] if t0 <= t - start < t0 + step],
            "share": [100 * s / max(sum(served), 1) for s in served],
            "cpu3": 100 * (inside[-1][2][1] - inside[0][2][1]) / 1e6 / seconds,
            "thr3": 100 * (inside[-1][2][2] - inside[0][2][2]) / 1e6 / seconds,
            "w": [statistics.mean(x) for x in window_w] if all(window_w) else None,
            "p50": percentile(times, 50), "p90": percentile(times, 90), "max": max(times, default=float("nan")),
            "failed": sum(1 for t, s, code in users_ if t0 <= t < t0 + step and code != "200"),
        })
    return rows


def print_timeline(d):
    print("   s   share b1/b2/b3   b3 cpu  b3 throttled   awfd w         users p50/p90/max ms  failed")
    for r in timeline(d):
        w = triple(r["w"], "{:.1f}") if r["w"] else "-"
        print(f"{r['t']:>4}   {triple(r['share']):>14}%   {r['cpu3']:5.1f}%  {r['thr3']:7.1f}%     "
              f"{w:<14} {r['p50']:6.1f} {r['p90']:7.1f} {r['max']:7.1f}  {r['failed']:>5}  {'; '.join(r['events'])}")
    w = wrk2(f"{d}/wrk2.txt")
    print(f"wrk2: {w['rps']:.0f} req/s, p50 {w['p'].get(50.0, float('nan')):.1f} p99 {w['p'].get(99.0, float('nan')):.1f} "
          f"p99.9 {w['p'].get(99.9, float('nan')):.1f} ms, errors {w['errors']}")


def median(values):
    values = [v for v in values if v == v]
    return statistics.median(values) if values else float("nan")


def phases(d, spans):
    """Mean share of backend 3, and the p90 of all new users, in each (from, to) seconds of a run."""
    rows, everyone = timeline(d), users(d)
    return [(statistics.mean([r["share"][2] for r in rows if a <= r["t"] < b] or [float("nan")]),
             percentile([s for t, s, code in everyone if a <= t < b], 90)) for a, b in spans]


def report(results):
    charts = {}
    print(f"# {results}\n\n## C0: req/s the backends serve with no load balancer (median)")
    print(read(f"{results}/c0/capacity.txt") or "(no c0)\n")

    rounds = [round_summary(os.path.dirname(p)) for p in glob.glob(f"{results}/c1/*/*/*/wrk2.txt")]
    for scenario in SCENARIOS:
        mine = [r for r in rounds if r["scenario"] == scenario]
        if not mine:
            continue
        pick = lambda v, l: [r for r in mine if r["variant"] == v and r["level"] == l]
        print(f"## C1 {scenario.replace('-', ':')}: users' p99 (ms) at each load, and what the backends do at 80%")
        print(f"fair share {triple(mine[0]['fair'])}%, C0 {mine[0]['capacity']} req/s, medians of the reps")
        print(f"{'variant':<11}" + "".join(f"{l + '%':>9}" for l in LEVELS) +
              f"{'sat served':>12}  {'share at 80%':>14} {'cpu of quota':>14} {'errors':>7}")
        for v in VARIANTS:
            at80 = pick(v, "80")
            share = [median([r["share"][b] for r in at80]) for b in range(3)]
            cpu = [median([r["cpu"][b] for r in at80]) for b in range(3)]
            p99 = [median([r["p"].get(99.0, float("nan")) for r in pick(v, l)]) for l in LEVELS]
            sat = median([r["served_pct"] for r in pick(v, "sat")])
            errors = sum(r["errors"] for r in mine if r["variant"] == v)
            print(f"{v:<11}" + "".join(f"{x:9.1f}" for x in p99) + f"{sat:11.0f}%  {triple(share):>14} "
                  f"{triple(cpu):>14} {errors:7d}")
            charts.setdefault("c1", {}).setdefault(scenario, {})[v] = (p99, sat)
        print()

    spans = {"c2": [(15, 30), (45, 60), (75, 90)], "c4": [(10, 20), (30, 40), (50, 60)]}
    titles = {"c2": "C2: backend 3 slow from 30 s to 60 s (fair share 33% -> 20% -> 33%)",
              "c4": "C4: agent 3 stopped from 20 s to 40 s (xdp-awfd, 1:1:1)"}
    for test in ("c2", "c4"):
        runs = sorted(glob.glob(f"{results}/{test}/**/events.txt", recursive=True))
        if not runs:
            continue
        print(f"## {titles[test]}\nshare of backend 3 and new users' p90 (ms) before / during the last 15 s "
              f"of the event / after, medians of the reps")
        for name in sorted({info(os.path.dirname(p))["variant"] for p in runs}, key=VARIANTS.index):
            dirs = [os.path.dirname(p) for p in runs if info(os.path.dirname(p))["variant"] == name]
            values = [phases(d, spans[test]) for d in dirs]
            cells = [f"{median([v[k][0] for v in values]):4.0f}% {median([v[k][1] for v in values]):7.1f} ms"
                     for k in range(3)]
            print(f"{name:<11} " + "  |  ".join(cells) +
                  f"  | errors {sum(wrk2(f'{d}/wrk2.txt')['errors'] for d in dirs)}")
            charts.setdefault(test, {})[name] = timeline(dirs[0])
        print()

    if os.path.exists(f"{results}/c3/summary.txt"):
        print("## C3: what the agents report against what the cgroups measured\n" + read(f"{results}/c3/summary.txt"))
    draw(results, charts)


def draw(results, charts):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("(no matplotlib: no charts)")
        return
    colors = dict(zip(VARIANTS, "#257de0 #f47230 #00b894 #f2a600 #ee7fac #008a17 #6a4ce2 #ec4647".split()))
    markers = dict(zip(VARIANTS, "o s ^ D v P X *".split()))
    plt.rcParams.update({"font.size": 9, "axes.edgecolor": "#9c9c9c", "axes.labelcolor": "#333333",
                         "xtick.color": "#555555", "ytick.color": "#555555", "axes.grid": True,
                         "grid.color": "#e6e6e6", "axes.spines.top": False, "axes.spines.right": False})

    if "c1" in charts:
        fig, axes = plt.subplots(1, len(charts["c1"]), figsize=(4 * len(charts["c1"]), 3.6), sharey=True, squeeze=False)
        axes = axes[0]
        for ax, (scenario, lines) in zip(axes, charts["c1"].items()):
            for v, (p99, _) in lines.items():
                ax.plot([int(l) for l in LEVELS], p99, color=colors[v], marker=markers[v], lw=2, ms=6, label=v)
            ax.set(title=scenario.replace("-", ":"), xlabel="load (% of C0)", yscale="log")
        axes[0].set_ylabel("users' p99 latency (ms)")
        fig.legend(*axes[0].get_legend_handles_labels(), loc="lower center", ncol=8, frameon=False)
        fig.tight_layout(rect=(0, 0.08, 1, 1))
        fig.savefig(f"{results}/c1-p99.png", dpi=130)

        fig, axes = plt.subplots(1, len(charts["c1"]), figsize=(4 * len(charts["c1"]), 3.2), sharex=True, squeeze=False)
        for ax, (scenario, lines) in zip(axes[0], charts["c1"].items()):
            names = list(lines)[::-1]
            ax.barh(names, [lines[v][1] for v in names], color=[colors[v] for v in names], height=0.6)
            ax.axvline(100, color="#555555", lw=1, ls="--")
            ax.set(title=scenario.replace("-", ":"), xlabel="served at saturation (% of C0)")
        fig.tight_layout()
        fig.savefig(f"{results}/c1-saturation.png", dpi=130)

    for test in ("c2", "c4"):
        if test not in charts:
            continue
        fig, (top, bottom) = plt.subplots(2, 1, figsize=(9, 6), sharex=True)
        for v, rows in charts[test].items():
            t = [r["t"] + 2.5 for r in rows]
            top.plot(t, [r["share"][2] for r in rows], color=colors[v], marker=markers[v], lw=2, ms=5, label=v)
            bottom.plot(t, [r["p90"] for r in rows], color=colors[v], marker=markers[v], lw=2, ms=5)
        span = (30, 60) if test == "c2" else (20, 40)
        for ax in (top, bottom):
            ax.axvspan(*span, color="#f2f2f2", zorder=0)
        top.set(ylabel="share of backend 3 (%)", ylim=(0, None))
        bottom.set(ylabel="new users' p90 (ms)", xlabel="seconds (shaded: " +
                   ("backend 3 at half CPU)" if test == "c2" else "agent 3 stopped)"), yscale="log")
        top.legend(loc="upper right", ncol=4, frameon=False)
        fig.tight_layout()
        fig.savefig(f"{results}/{test}-timeline.png", dpi=130)
    print(f"charts: {', '.join(sorted(os.path.basename(p) for p in glob.glob(f'{results}/*.png')))}")


if __name__ == "__main__":
    target = sys.argv[1].rstrip("/")
    if os.path.exists(f"{target}/events.txt"):
        print_timeline(target)
    elif os.path.exists(f"{target}/wrk2.txt"):
        print_round(target)
    else:
        report(target)
