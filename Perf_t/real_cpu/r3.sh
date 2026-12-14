#!/bin/bash
# R3: does the agent report C as the number of CPUs that C has? Run on A, 5 seconds.
set -eu
HERE=$(dirname $0)
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r3; mkdir -p $OUT

echo "C has $(ssh $C nproc) CPUs" | tee $OUT/nproc.txt
python3 $HERE/probe.py 10 $C_IP | tee $OUT/probe.txt
