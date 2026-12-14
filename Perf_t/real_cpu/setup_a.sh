#!/bin/bash
# A (client): send VIP traffic to B. Run once on A as root.
set -eu
source "$(dirname "$0")/../env.sh"

command -v wrk2 python3 ssh > /dev/null
ip route replace $VIP/32 dev $A_IFACE mtu lock 1480    # B adds a 20-byte IPIP header on the way to C
ssh $B true && ssh $C true
