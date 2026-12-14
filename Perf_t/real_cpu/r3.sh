#!/bin/bash
# R3: does the agent report C as the number of CPUs that C really has?
# Run on A after setup_a/b/c.
set -eu
HERE=$(dirname "$0")
source $HERE/../env.sh
OUT=$HERE/../results/real_cpu/$(date +%F)/r3; mkdir -p $OUT

echo "C has $(ssh $C nproc) CPUs" | tee $OUT/nproc.txt
python3 $HERE/probe.py $C_IP 10 | tee $OUT/probe.txt
