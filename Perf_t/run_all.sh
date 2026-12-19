#!/bin/bash
# Run on A as root: every test of the three suites with nobody watching, about 16 hours.
#   nohup ./run_all.sh > run_all.log 2>&1 &
# It stops at the first error. To go on from there, name the steps that are left:
#   DAY=2026-12-17 ./run_all.sh c2 c1
set -eu
cd $(dirname $0)
source env.sh
export DAY
trap 'echo "##### stopped at $step"' EXIT

for step in ${@:-attach real_cpu r1 r2 r3 r4 r5 cgroup c0 c3 c4 c2 c1 s1 s2 s3}; do
    echo "##### $step $(date '+%F %T')"
    case $step in
        attach)
            ssh $B $REPO/Perf_t/attach_b.sh
            ;;
        real_cpu | cgroup)
            ssh $C $REPO/Perf_t/$step/setup_c.sh
            ssh $B $REPO/Perf_t/$step/setup_b.sh
            $step/setup_a.sh
            ;;
        r[1-5]) real_cpu/$step.sh ;;
        c[0-4]) cgroup/$step.sh ;;
        s[1-3]) system/$step.sh ;;    # on the backends of the cgroup setup
        *) echo "unknown step: $step" >&2; exit 1 ;;
    esac
done
ssh $B $REPO/Perf_t/check_b.sh    # the last round is only good if the link stayed up
trap - EXIT
echo "##### all done"
