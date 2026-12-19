"""Tables and charts of the cgroup tests.
usage: report.py DIR    DIR is one c1 round, one c2/c4 run, the c3 folder, or
                        results/cgroup/<date> for every test (with charts if matplotlib is installed)"""
import glob, os, re, statistics, sys

VARIANTS = ["xdp-hash", "xdp-awfd", "ipvs-rr", "ipvs-wlc", "nft-rr", "ipt-rr", "nginx-lc", "haproxy-lc"]
SCENARIOS = ["1-1-1", "1-1-0.5", "1-0.5-0.5", "1-0.5-0.25"]
LEVELS = ["50", "60", "70", "80", "90"]
NAN = float("nan")


def read(path):
    return open(path).read() if os.path.exists(path) else ""


def rows(path):
    return [line.split() for line in read(path).splitlines() if line.strip()]


def info(d):
    return dict(field.split("=", 1) for field in read(f"{d}/info.txt").split())


def median(values):
    values = [v for v in values if v == v]  # skip NaN
    return statistics.median(values) if values else NAN


def percentile(values, p):
    values = sorted(values)
    return values[int((len(values) - 1) * p / 100)] if values else NAN


def slash(values, fmt="{:.0f}"):
    return "/".join(fmt.format(v) for v in values)


def wrk2(path):
    text = read(path)
    ms = {"us": 0.001, "ms": 1, "s": 1000, "m": 60000}
    latency = {}
    for p, value, unit in re.findall(r"^\s*([\d.]+)%\s+([\d.]+)(us|ms|s|m) *$", text, re.M):
        latency.setdefault(float(p), float(value) * ms[unit])
    rps = re.search(r"Requests/sec:\s+([\d.]+)", text)
    took = re.search(r"requests in ([\d.]+)(s|m)", text)
    return {
        "rps": float(rps[1]) if rps else 0,
        "seconds": float(took[1]) * (60 if took[2] == "m" else 1) if took else 1,
        "p50": latency.get(50, NAN),
        "p99": latency.get(99, NAN),
        "errors": sum(map(int, re.findall(r"(?:connect|read|write|timeout|responses:) (\d+)", text))),
    }


def backends(fields):
    """A backends.sh line -> [(requests, cpu_us)] of backends 1, 2 and 3."""
    v = [float(x) for x in fields[-6:]]
    return [(v[0], v[1]), (v[2], v[3]), (v[4], v[5])]


# C1: one round

def c1_round(d):
    r = {**info(d), **wrk2(f"{d}/wrk2.txt")}
    before = backends(rows(f"{d}/c-before.txt")[0])
    after = backends(rows(f"{d}/c-after.txt")[0])
    quota = [float(q) / 100 for q in r["quota"].split(",")]
    served = [a[0] - b[0] for a, b in zip(after, before)]
    cores = [(a[1] - b[1]) / 1e6 / r["seconds"] for a, b in zip(after, before)]
    idle = [float(f[-1]) for f in rows(f"{d}/b-mpstat.txt") if f[:2] == ["Average:", "all"]]
    asked = float(r["capacity"] if r["level"] == "sat" else r["rate"])
    r["served"] = 100 * r["rps"] / asked
    r["share"] = [100 * s / max(sum(served), 1) for s in served]
    r["fair"] = [100 * q / sum(quota) for q in quota]
    r["cpu"] = [100 * c / q for c, q in zip(cores, quota)]
    r["b_cpu"] = 100 - idle[0] if idle else NAN
    return r


def print_c1_round(d):
    r = c1_round(d)
    level = r["level"] if r["level"] == "sat" else r["level"] + "%"
    print(f"{r['scenario']} {r['variant']} {level}: {r['rps']:.0f} req/s ({r['served']:.0f}%), "
          f"p50 {r['p50']:.1f} p99 {r['p99']:.1f} ms, errors {r['errors']} | "
          f"share {slash(r['share'])} (fair {slash(r['fair'])}) | cpu of quota {slash(r['cpu'])} | "
          f"B cpu {r['b_cpu']:.0f}%")


# C2 and C4: a timeline of one run, in 5 s windows

def events(d):
    return [(float(f[0]), " ".join(f[1:])) for f in rows(f"{d}/events.txt")]


def timeline(d, step=5):
    start = events(d)[0][0]
    marks = [(t - start, text) for t, text in events(d)[1:]]
    samples = [(float(f[0]) - start, backends(f)) for f in rows(f"{d}/backends.txt") if len(f) == 7]
    users = [(float(f[0]) - start, float(f[1]) * 1000, f[2]) for f in rows(f"{d}/users.txt")]
    weights = [(float(f[0]) - start, int(b), int(w)) for f in rows(f"{d}/awfd.txt")
               for b, w in re.findall(r"192\.168\.20(\d)\.2 U=\d+ Us=\d+ w=(\d+)", " ".join(f))]
    result = []
    for t0 in range(0, int(samples[-1][0]) if samples else 0, step):
        inside = [s for s in samples if t0 <= s[0] <= t0 + step]
        if len(inside) < 2:
            continue
        now = lambda t: t0 <= t < t0 + step
        if not any(now(t) for t, ms, code in users):
            continue  # the run is over
        (ta, first), (tb, last) = inside[0], inside[-1]
        served = [last[b][0] - first[b][0] for b in range(3)]
        ok = [ms for t, ms, code in users if now(t) and code == "200"]
        w = [[x for t, b, x in weights if now(t) and b == k] for k in (1, 2, 3)]
        result.append({
            "t": t0,
            "share": [100 * s / max(sum(served), 1) for s in served],
            "cpu3": 100 * (last[2][1] - first[2][1]) / 1e6 / (tb - ta),
            "w": [statistics.mean(x) for x in w] if all(w) else None,
            "p90": percentile(ok, 90),
            "max": max(ok, default=NAN),
            "failed": sum(1 for t, ms, code in users if now(t) and code != "200"),
            "events": [text for t, text in marks if now(t)],
        })
    return result


def print_timeline(d):
    print("   s  share b1/b2/b3  b3 cpu  awfd w          users p90    max  failed")
    for r in timeline(d):
        w = slash(r["w"], "{:.1f}") if r["w"] else "-"
        print(f"{r['t']:4}  {slash(r['share']):>14}  {r['cpu3']:5.1f}%  {w:<14} {r['p90']:8.1f} {r['max']:6.1f} "
              f"{r['failed']:7}  {'; '.join(r['events'])}")
    w = wrk2(f"{d}/wrk2.txt")
    print(f"wrk2: {w['rps']:.0f} req/s, p50 {w['p50']:.1f} p99 {w['p99']:.1f} ms, errors {w['errors']}")


def phases(d):
    """Backend 3's share and new users' p90 in the second half of before, during and after the event."""
    start = events(d)[0][0]
    length = round(events(d)[1][0] - start)  # TIME of the test: before, during and after are this long
    windows = timeline(d)
    users = [(float(f[0]) - start, float(f[1]) * 1000) for f in rows(f"{d}/users.txt")]
    result = []
    for stop in (length, 2 * length, 3 * length):
        inside = lambda t: stop - length / 2 <= t < stop
        share = [r["share"][2] for r in windows if inside(r["t"])]
        result.append((statistics.mean(share) if share else NAN, percentile([ms for t, ms in users if inside(t)], 90)))
    return result


# C3

def print_c3(d):
    quota = [float(q) / 100 for q in info(d)["quota"].split(",")]
    for load in ("idle", "full", "half"):
        (t0, *before), (t1, *after) = rows(f"{d}/{load}-cgroup.txt")
        seconds = float(t1) - float(t0)
        used = [(a[1] - b[1]) / 1e6 / seconds for a, b in zip(backends(after), backends(before))]
        answers = rows(f"{d}/{load}-agent.txt")
        for b in range(3):
            # skip the first answer: it covers the time before this step
            mine = [f for f in answers if f[0] == f"192.168.20{b + 1}.2"][1:]
            u = statistics.mean(float(f[1][2:-1]) for f in mine)
            print(f"{load:<4} b{b + 1} quota {quota[b]:.2f} | agent U {u:5.1f}% {mine[-1][2]} | "
                  f"cgroup U {100 * used[b] / quota[b]:5.1f}%")


# all tests of one date

def report(results):
    print(f"# {results}\n\n## C0: req/s with no load balancer (median of the reps)")
    print(read(f"{results}/c0/capacity.txt") or "no c0\n")

    c1 = {}
    rounds = [c1_round(os.path.dirname(p)) for p in glob.glob(f"{results}/c1/*/*/*/wrk2.txt")]
    for scenario in SCENARIOS:
        mine = [r for r in rounds if r["scenario"] == scenario]
        if not mine:
            continue
        print(f"## C1 {scenario}: fair share {slash(mine[0]['fair'])}, C0 {mine[0]['capacity']} req/s, medians of the reps")
        print("users' p99 (ms) at each load (% of C0), served at sat (% of C0), and the backends at 80%")
        print(f"{'':11}" + "".join(f"{l + '%':>8}" for l in LEVELS) + "  served   share at 80%  cpu of quota  errors")
        for v in VARIANTS:
            pick = lambda level: [r for r in mine if r["variant"] == v and r["level"] == level]
            if not any(r["variant"] == v for r in mine):
                continue
            p99 = [median(r["p99"] for r in pick(l)) for l in LEVELS]
            share = [median(r["share"][b] for r in pick("80")) for b in range(3)]
            cpu = [median(r["cpu"][b] for r in pick("80")) for b in range(3)]
            served = median(r["served"] for r in pick("sat"))
            errors = sum(r["errors"] for r in mine if r["variant"] == v)
            print(f"{v:<11}" + "".join(f"{x:8.1f}" for x in p99) +
                  f"  {served:5.0f}%  {slash(share):>13}  {slash(cpu):>12}  {errors:6}")
            c1.setdefault(scenario, {})[v] = p99
        print()

    timelines = {}
    titles = {"c2": "C2: backend 3 at half CPU in the middle", "c4": "C4: agent 3 stopped in the middle (xdp-awfd)"}
    for test, title in titles.items():
        runs = [os.path.dirname(p) for p in sorted(glob.glob(f"{results}/{test}/**/events.txt", recursive=True))]
        if not runs:
            continue
        print(f"## {title}\nbackend 3's share and new users' p90 at the end of before | during | after, medians of the reps")
        for v in VARIANTS:
            dirs = [d for d in runs if info(d)["variant"] == v]
            if not dirs:
                continue
            p = [phases(d) for d in dirs]
            cells = [f"{median(x[k][0] for x in p):4.0f}% {median(x[k][1] for x in p):7.1f} ms" for k in range(3)]
            errors = sum(wrk2(f"{d}/wrk2.txt")["errors"] for d in dirs)
            print(f"{v:<11} " + " | ".join(cells) + f" | errors {errors}")
            timelines.setdefault(test, {})[v] = (timeline(dirs[0]), events(dirs[0]))
        print()

    if os.path.exists(f"{results}/c3/info.txt"):
        print("## C3: what the agents report against what the cgroups measured")
        print_c3(f"{results}/c3")
    draw(results, c1, timelines)


def draw(results, c1, timelines):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return print("no matplotlib, no charts")
    colors = "#257de0 #f47230 #00b894 #f2a600 #ee7fac #008a17 #6a4ce2 #ec4647".split()
    style = {v: {"color": c, "marker": m} for v, c, m in zip(VARIANTS, colors, "osD^vPX*")}

    if c1:
        fig, axes = plt.subplots(1, len(c1), figsize=(4 * len(c1), 3.5), sharey=True, squeeze=False)
        for ax, (scenario, lines) in zip(axes[0], c1.items()):
            for v, p99 in lines.items():
                ax.plot([int(l) for l in LEVELS], p99, label=v, **style[v])
            ax.set(title=scenario, xlabel="load (% of C0)", yscale="log")
        axes[0][0].set_ylabel("users' p99 (ms)")
        axes[0][0].legend(fontsize=7)
        fig.tight_layout()
        fig.savefig(f"{results}/c1-p99.png", dpi=120)

    for test, runs in timelines.items():
        fig, (top, bottom) = plt.subplots(2, 1, figsize=(9, 6), sharex=True)
        for v, (windows, marks) in runs.items():
            t = [r["t"] + 2.5 for r in windows]
            top.plot(t, [r["share"][2] for r in windows], label=v, **style[v])
            bottom.plot(t, [r["p90"] for r in windows], **style[v])
        start, begin, end = [t for t, _ in marks]
        for ax in (top, bottom):
            ax.axvspan(begin - start, end - start, color="#eeeeee", zorder=0)
        top.set(ylabel="backend 3 share (%)", ylim=(0, None))
        top.legend(ncol=4, fontsize=7)
        bottom.set(ylabel="new users' p90 (ms)", xlabel="seconds (grey: during the event)", yscale="log")
        fig.tight_layout()
        fig.savefig(f"{results}/{test}-timeline.png", dpi=120)


if __name__ == "__main__":
    d = sys.argv[1].rstrip("/")
    if os.path.exists(f"{d}/events.txt"):
        print_timeline(d)
    elif os.path.exists(f"{d}/wrk2.txt"):
        print_c1_round(d)
    elif os.path.exists(f"{d}/idle-agent.txt"):
        print_c3(d)
    else:
        report(d)
