#!/usr/bin/env python3
# build_export.py: new experiments only -> graph-ready CSVs, per-experiment summaries and the zip.
# README-new-results.md next to this file is the hand-written doc copied into the bundle.
import collections, csv, math, pathlib, re, shutil, statistics as st, zipfile
ROOT = pathlib.Path("/home/ubuntu/XDP-Firewall/Perf_t")
RES = ROOT / "results/20261018"
NAME = "xdp-lb-new-results-20261105"
OUT = ROOT / "export" / NAME
DIRS = ["1.6", "1.1-60s", "3.2", "3.3", "3.5", "0.3", "4.0", "4.1", "4.2", "4.3", "4.5", "4.4",
        "4.1-awfd4s", "4.2-awfd4s", "4.3-awfd4s", "4.5-awfd4s", "4.4-awfd4s",
        "4.0-run1", "4.1-run1", "4.2-run1", "4.3-run1", "4.5-run1", "4.4-run1", "3.2-allcore", "3.3-allcore"]
KEEP = ("report.txt", "summary.csv", "runs.csv", "c0.tsv")
T975 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262}
if OUT.exists():
    shutil.rmtree(OUT)
(OUT / "data").mkdir(parents=True)
for d in DIRS:
    (OUT / "results" / d).mkdir(parents=True)
    for f in KEEP:
        if (RES / d / f).exists():
            shutil.copy2(RES / d / f, OUT / "results" / d / f)
for v in ("awfd4", "awfd4s"):
    (OUT / "results/awfd-verify" / v).mkdir(parents=True)
    shutil.copy2(RES / "awfd-verify" / v / "daemon.log", OUT / "results/awfd-verify" / v / "daemon.log")

def num(r, k):
    try:
        return float(r[k])
    except (KeyError, ValueError, TypeError):
        return None

def stats(rows, metric):
    xs = [x for x in (num(r, metric) for r in rows) if x is not None and not math.isnan(x)]
    if not xs:
        return "", "", 0
    ci = T975.get(len(xs) - 1, 2.0) * st.stdev(xs) / math.sqrt(len(xs)) if len(xs) > 1 else ""
    return st.mean(xs), ci, len(xs)

def runs(run):
    return [r for r in csv.DictReader(open(RES / run / "runs.csv")) if r.get("kind") != "idle" and not r.get("excluded")]

def write(name, rows, keys, metrics, medians=()):
    groups = collections.OrderedDict()
    for r in rows:
        groups.setdefault(tuple(r.get(k, "") for k in keys), []).append(r)
    with open(OUT / "data" / name, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(keys + ["n"] + [x for m in metrics for x in (m, m + "_ci95")] + [m + "_median" for m in medians])
        for key, group in groups.items():
            vals = [stats(group, m) for m in metrics]
            med = [st.median(x) if (x := [v for v in (num(r, m) for r in group) if v is not None]) else "" for m in medians]
            w.writerow(list(key) + [max(v[2] for v in vals)] + [x for v in vals for x in v[:2]] + med)

def per_fwd(r):
    fwd = num(r, "b_fwd") or 0
    if fwd:
        r["fwd_pps"] = fwd / num(r, "fire_s")
        r["cycles_per_fwd_pkt"] = num(r, "b_cpu0_cycles") / fwd
        r["ns_per_fwd_pkt"] = num(r, "b_cpu0_busy_s") * 1e9 / fwd
    return r

one = sorted((per_fwd(r) for r in runs("1.6")), key=lambda r: (r["mode"], int(r["pps"])))
write("1.6_cpu_one_core.csv", one, ["mode", "pps"],
      ["sent_pps", "fwd_pps", "loss_lb", "b_cpu0_busy_pct", "b_cpu4_busy_pct", "cycles_per_fwd_pkt", "ns_per_fwd_pkt"])
ladder = sorted((r for r in runs("1.1-60s") if r.get("size") == "64"), key=lambda r: (r["mode"], int(r["pps"])))
write("1.1_udp_64b_all_cores.csv", ladder, ["mode", "pps"], ["sent_pps", "loss_lb", "loss_e2e", "lb_cores", "ns_per_fwd_pkt"])
write("3.2_fragment_off_on_plain_udp_one_core.csv", sorted(runs("3.2"), key=lambda r: (r["fragment"], int(r["pps"]))),
      ["fragment", "pps"], ["sent_pps", "cpu0_pct", "cpu_ns_per_pkt", "loss_lb", "b_cpu4_busy_pct"])
write("3.3_fragment_only_off_on_one_core.csv", sorted(runs("3.3"), key=lambda r: (r["fragment"], int(r["dps"]))),
      ["fragment", "dps", "pps"], ["frag_dps", "frag_delivery_pct", "cpu0_pct", "cpu_ns_per_pkt", "cpu_ns_per_datagram",
                                   "loss_lb", "c_rx_drops", "frag_miss"])
write("3.5_fragments_per_datagram.csv", sorted(runs("3.5"), key=lambda r: int(r["frags"])), ["frags", "pps", "dps"],
      ["frag_dps", "frag_delivery_pct", "frag_miss", "cpu_cores", "cpu_ns_per_pkt", "cpu_ns_per_datagram"],
      ["cpu_ns_per_pkt", "cpu_ns_per_datagram"])
LAT = ["req_s", "p50_ms", "p99_ms", "p999_ms", "error_rate", "balance", "b1_req_pct", "b2_req_pct", "b3_req_pct",
       "b1_util", "b2_util", "b3_util", "b1_throttled_pct", "b2_throttled_pct", "b3_throttled_pct"]
base = [r for r in runs("4.0") if r.get("baseline") in ("fit", "equal")]
write("4.0_baseline_no_lb.csv", base, ["baseline", "scenario", "level", "rate"], LAT, ["p99_ms"])
write("4.0_single_backend.csv", [r for r in runs("4.0-run1") if r.get("baseline") == "single"], ["quota_pct"], ["req_s", "thr", "b1_util"])
SCEN = {"4.1": "1-1-1", "4.2": "1-1-0.5", "4.3": "1-0.5-0.5", "4.5": "1-0.5-0.25", "4.4": "1-1-1 to 1-1-0.5"}
for t, label in SCEN.items():
    rows = [dict(r, scenario=label) for r in runs(t) + runs(f"{t}-awfd4s") if r["level"] != "sat"]
    write(f"{t}_algorithms.csv", rows, ["scenario", "mode", "algo", "level", "rate"],
          LAT + ["b1_conn_pct", "b2_conn_pct", "b3_conn_pct"] + (["convergence_s"] if t == "4.4" else []), ["p99_ms"])
sat = []
for t, label in SCEN.items():
    sat += [dict(r, scenario=label) for r in runs(f"{t}-run1") + runs(f"{t}-awfd4s") if r["level"] == "sat"]
write("4_omega_sat.csv", sat, ["scenario", "mode", "algo"], ["thr", "omega"])
shutil.copy2(RES / "0.3/c0.tsv", OUT / "data/0.3_c0.tsv")
with open(OUT / "data/awfd_weights_timeline.csv", "w", newline="") as f:
    w = csv.writer(f)
    w.writerow(["variant", "round", "backend", "U_milli", "Us_milli", "weight"])
    for v in ("awfd4", "awfd4s"):
        lines = [re.findall(r"192\.168\.20(\d)\.2 U=(\d+) Us=(\d+) w=(\d+)", x) for x in open(RES / "awfd-verify" / v / "daemon.log")]
        lines = [x for x in lines if len(x) == 3][::4]
        for i, line in enumerate(lines):
            for b, u, us, weight in line:
                w.writerow([v, i, b, u, us, weight])
shutil.copy2(ROOT / "00_overview.txt", OUT / "00_overview.txt")
shutil.copy2(ROOT / "export/README-new-results.md", OUT / "README.md")
with zipfile.ZipFile(ROOT / "export" / f"{NAME}.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for f in sorted(OUT.rglob("*")):
        if f.is_file():
            z.write(f, f.relative_to(OUT.parent).as_posix())
print(NAME, sum(1 for f in OUT.rglob("*") if f.is_file()), "files")
