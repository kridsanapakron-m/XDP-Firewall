#!/bin/bash
# Run once on A (client) as root.
set -eu
source $(dirname $0)/../env.sh

command -v wrk2 python3 ssh > /dev/null
ip route replace $VIP/32 dev $A_IFACE mtu lock 1480    # room for the 20-byte IPIP header
ssh $B true
ssh $C true
