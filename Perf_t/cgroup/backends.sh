#!/bin/bash
# Run on C. Prints, for backends 1 2 3: requests served so far and CPU used so far (us).
for i in 1 2 3; do
    requests=$(curl -s -m 1 http://192.168.20$i.2:8081/status | awk 'NR == 3 {print $3}')
    cpu=$(awk '$1 == "usage_usec" {print $2}' /sys/fs/cgroup/system.slice/backend$i.scope/cpu.stat)
    echo -n "${requests:-nan} $cpu "
done
echo
