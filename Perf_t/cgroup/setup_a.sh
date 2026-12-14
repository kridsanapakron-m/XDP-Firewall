#!/bin/bash
# Run once on A (client) as root.
set -eu
source $(dirname $0)/../env.sh

command -v wrk2 curl python3 ssh > /dev/null
ip route replace $VIP/32 dev $A_IFACE mtu lock 1480    # room for the 20-byte IPIP header
ip route replace 192.168.200.0/22 via $C_IP dev $A_IFACE    # c0 and c3 load the backends directly
ssh $B true
ssh $C true
