"""Tables of the system tests and the chart of S1.
usage: report.py results/system/<date>"""
import glob, os, re, statistics, sys

OUT = sys.argv[1]


def rows(path):
    return [line.split() for line in open(path).read().splitlines()[1:]] if os.path.exists(path) else []


def median(values):
    return statistics.median(values) if values else float("nan")


def s1():
    rounds = rows(f"{OUT}/s1/rounds.txt")
    if not rounds:
        return
    print("## S1: most kpps with at most 0.1% loss\n" + open(f"{OUT}/s1/capacity.txt").read())
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return
    setups = sorted({(r[0], r[1]) for r in rounds}, key=lambda s: (-int(s[0]), int(s[1])))
    fig, axes = plt.subplots(2, len(setups), figsize=(3.4 * len(setups), 6), sharex=True, sharey="row", squeeze=False)
    for column, (mhz, cores) in enumerate(setups):
        for lb in dict.fromkeys(r[2] for r in rounds):
            mine = sorted((float(r[5]) / 1000, float(r[6]), float(r[9])) for r in rounds if r[:3] == [mhz, cores, lb])
            kpps, loss, busy = zip(*mine) if mine else ([], [], [])
            axes[0][column].plot(kpps, loss, marker=".", label=lb)
            axes[1][column].plot(kpps, busy, marker=".", label=lb)
        axes[0][column].set_title(f"{cores} core(s), {mhz} MHz")
        axes[1][column].set_xlabel("kpps sent")
    axes[0][0].set_ylabel("loss (%)")
    axes[1][0].set_ylabel("busiest core (%)")
    axes[0][0].legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(f"{OUT}/s1.png", dpi=120)


def s2():
    def percentile(text, p):
        value, unit = re.search(rf"^\s+{p}%\s+([\d.]+)(us|ms|s)", text, re.M).groups()
        return float(value) * {"us": 1, "ms": 1000, "s": 1e6}[unit]

    def all_reps(variant, test, value):
        found = []
        for path in glob.glob(f"{OUT}/s2/{variant}-{test}-r?.txt"):
            cores = float((open(path[:-4] + "-b.txt").read().split() + ["nan"] * 6)[3])
            found.append(value(open(path).read(), cores))
        return median(found)

    served = lambda text: float(re.search(r"Requests/sec:\s+([\d.]+)", text)[1])
    gbit = lambda text: float(re.findall(r"([\d.]+) Mbits/sec", text)[-1]) / 1000
    per_request = lambda text, cores: cores * 1e6 / served(text)
    direct = [all_reps("direct", "one", lambda text, cores: percentile(text, p)) for p in (50, 99)]
    if direct[0] != direct[0]:
        return
    print(f"## S2: medians of the reps. Straight to a backend a request takes p50 {direct[0]:.0f} us, p99 {direct[1]:.0f} us")
    print(f"{'':<11}{'added p50':>10}{'added p99':>10}{'CPU/request':>13}{'CPU/conn':>10}{'most conn/s':>12}{'cores then':>11}"
          f"{'Gbit/s':>8}{'cores/Gbit':>11}")
    for v in ("xdp-hash", "ipvs-rr", "nft-rr", "ipt-rr", "nginx-lc", "haproxy-lc"):
        added = [all_reps(v, "one", lambda text, cores: percentile(text, p)) - d for p, d in zip((50, 99), direct)]
        print(f"{v:<11}{added[0]:7.0f} us{added[1]:7.0f} us"
              f"{all_reps(v, 'keep', per_request):10.2f} us{all_reps(v, 'close', per_request):7.1f} us"
              f"{all_reps(v, 'most', lambda text, cores: served(text)):12.0f}{all_reps(v, 'most', lambda text, cores: cores):11.2f}"
              f"{all_reps(v, 'big', lambda text, cores: gbit(text)):8.2f}"
              f"{all_reps(v, 'big', lambda text, cores: cores / gbit(text)):11.3f}")
    print()


def s3():
    times = [r for r in rows(f"{OUT}/s3/times.txt") if len(r) == 5]
    if times:
        print("## S3: mean ns on B for one packet, and packets sent on (medians of the reps)")
    for key in dict.fromkeys((r[0], r[1]) for r in times):
        mine = [r for r in times if (r[0], r[1]) == key]
        print(f"{key[0]:<20}{key[1]:<5}{median([int(r[3]) for r in mine]):7.0f} ns {median([int(r[4]) for r in mine]):5.0f}%")


s1()
s2()
s3()
