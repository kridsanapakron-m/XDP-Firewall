#!/bin/bash
# Run on B: empty xdp_lb's conn_map. xdp_lb sends a client port it has seen before to the same
# backend, even for a new connection, so without this one round would decide the next.
set -eu
MAP=/sys/fs/bpf/xdp_lb_test/maps/conn_map
BATCH=/tmp/clear_conn_map.batch

bpftool -j map dump pinned $MAP | python3 -c '
import json, sys
for entry in json.load(sys.stdin):
    print(sys.argv[1], " ".join(byte[2:] for byte in entry["key"]))
' "map delete pinned $MAP key hex" > $BATCH
if [ -s $BATCH ]; then
    bpftool batch file $BATCH > /dev/null
fi
rm -f $BATCH
