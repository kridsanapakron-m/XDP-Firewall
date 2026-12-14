#!/bin/bash
# R2: when the load jumps from 20% to 80% and back, how many rounds does awfd take to notice?
# Run on A as root after r1 (it reuses r1's max.txt).
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r2; mkdir -p $OUT
URL=http://$VIP:$PORT/ok
MAX=$(awk '/^Requests\/sec/ {printf "%d", $2}' $OUT/../r1/max.txt)

for rep in 1 2 3; do
    name=$OUT/r$rep
    # Every awfd line gets A's clock, so it lines up with the step times below.
    ssh $B timeout 62 tail -n 0 -f /var/log/xdp_lb_awfd.log |
        while read -r line; do echo "$(date +%s.%N) $line"; done > $name-awfd.txt &
    wrk2 -t 2 -c 64 -d 60s -R $((MAX * 20 / 100)) $URL > $name-base.txt &
    sleep 20
    echo "$(date +%s.%N) up" > $name-steps.txt
    wrk2 -t 2 -c 64 -d 20s -R $((MAX * 60 / 100)) $URL > $name-step.txt
    echo "$(date +%s.%N) down" >> $name-steps.txt
    wait
    # Seconds from each step until the smoothed Us has covered 90% of the change.
    awk 'NR == FNR {step[$2] = $1; next}
         {sub("Us=", "", $5); t[++n] = $1; us[n] = $5}
         END {
             for (i = 1; i <= n; i++) {
                 if (t[i] < step["up"] - 5) {low += us[i]; nl++}
                 if (t[i] > step["down"] - 5 && t[i] < step["down"]) {high += us[i]; nh++}
             }
             low /= nl; high /= nh
             for (i = 1; i <= n; i++) {
                 if (!up && t[i] > step["up"] && us[i] >= low + 0.9 * (high - low)) up = t[i] - step["up"]
                 if (!down && t[i] > step["down"] && us[i] <= high - 0.9 * (high - low)) down = t[i] - step["down"]
             }
             printf "r'$rep': Us %.0f%% -> %.0f%%, noticed the rise after %.1f s and the fall after %.1f s\n", low / 10, high / 10, up, down
         }' $name-steps.txt $name-awfd.txt
done
