#!/bin/bash
# Prints one line of counters, three numbers for each backend 1 2 3: requests nginx has served,
# CPU time used (us) and time held back by the quota (us). Run on C; the tests take the difference.
for i in 1 2 3; do
    requests=$(curl -s -m 1 http://192.168.20$i.2:8081/status | awk 'NR == 3 {print $3}')
    echo -n "${requests:-nan} "
    awk '$1 == "usage_usec" || $1 == "throttled_usec" {printf "%s ", $2}' /sys/fs/cgroup/system.slice/backend$i.scope/cpu.stat
done
echo
