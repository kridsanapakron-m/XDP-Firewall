#ifndef XDP_LB_COMMON_H
#define XDP_LB_COMMON_H

#include <linux/types.h>

#define MAX_VIPS 1024
#define MAX_BACKENDS_PER_VIP 64
#define MAX_BACKEND_SLOTS (MAX_VIPS * MAX_BACKENDS_PER_VIP)

/* Fragment cache: fixed size, LRU-evicted automatically when full. */
#define FRAG_CACHE_MAX_ENTRIES 65536
#define FRAG_TIMEOUT_NS (30ULL * 1000000000ULL)

/* Types below are the shared ABI of the pinned BPF maps. */
struct vip_key {
    __be32 address;
    __be16 port;
    __u8 protocol;
    __u8 padding;
};

/* How a VIP picks the backend of a new flow; 0 is the default. Every mode keeps flows in conn_map. */
enum lb_mode {
    LB_MODE_HASH = 0, /* find_backend(): flow hash modulo backend_count */
    LB_MODE_AWFD = 1, /* awfd(): awfd_map classes written by xdp_lb_awfd */
};

struct vip_value {
    __u32 backend_count;
    __u32 mode;  /* enum lb_mode */
    __u32 index; /* backend_map holds the VIP's slots from index * MAX_BACKENDS_PER_VIP on */
};

/* backend_map is an array: slot s of a VIP is entry index * MAX_BACKENDS_PER_VIP + s. */

struct backend {
    __be32 address;
};

struct device_config {
    __be32 ip_address;
    __u32 fragment_handling_enabled;
    __u32 icmp_pmtu_enabled;
};

#define LB_XDP_ACTIONS 5 /* XDP_ABORTED .. XDP_REDIRECT */

/* Per-CPU counters of xdp_lb, the single entry of stats_map; user space sums the CPUs. */
struct lb_stats {
    __u64 action[LB_XDP_ACTIONS]; /* indexed by the XDP action returned */
    __u64 conn_hit;               /* packet of a flow already in conn_map */
    __u64 conn_new;               /* new flow written to conn_map */
    __u64 conn_race;              /* conn_map write failed, usually another CPU wrote first */
    __u64 awfd_dispatched;        /* new flow placed by awfd_map classes instead of ECMP */
    __u64 frag_hit;               /* later fragment found in frag_cache_map */
    __u64 frag_miss;              /* later fragment without a live cache entry */
    __u64 frag_store_failed;      /* first fragment that could not be cached */
    __u64 fib_failed;             /* bpf_fib_lookup gave neither success nor frag-needed */
    __u64 frag_needed;            /* packet too big once wrapped in IPIP */
    __u64 icmp_sent;              /* "fragmentation needed" replies sent */
};

/* Datagram identity for a fragment; values come from the original IPv4 header. */
struct frag_key {
    __be32 source_address;
    __be32 destination_address;
    __be16 identification;
    __u8 protocol;
    __u8 padding;
};

/* Cached result of backend selection made for the first fragment. */
struct frag_entry {
    __be32 backend_address;
    __u32 padding;
    __u64 expires_at_ns;
};

/*
 * AWFD, the flow dispatcher of Aghdai et al., "Spotlight"
 * (reseach/1806.08455v3.pdf). The daemon xdp_lb_awfd writes awfd_map, and
 * xdp_lb_agent answers the daemon's probes.
 */
#define AWFD_MAX_WEIGHT 16          /* upper bound of m; Figure 10 tests m up to 16 */
#define AWFD_CONN_MAX_ENTRIES 65536 /* connection table, LRU-evicted when full */
#define AWFD_AGENT_PORT 9900
#define AWFD_MILLI 1000             /* U and C travel as integers x1000 */

/*
 * Priority classes of one VIP (Figure 5). Index k - 1 holds class B_k; B_0 is
 * left out because it is never chosen (footnote 2). In Stage I, B_k owns
 * [range_end[k - 2], range_end[k - 1]), a range k * |B_k| long (eq. 1).
 */
struct awfd_classes {
    __u32 weight_sum;
    __u32 range_end[AWFD_MAX_WEIGHT];
    __u32 class_size[AWFD_MAX_WEIGHT];
    __u8 members[AWFD_MAX_WEIGHT][MAX_BACKENDS_PER_VIP]; /* backend_map slots */
};

/* Agent reply to a probe carrying `sequence`; all fields in network byte order. */
struct awfd_probe_reply {
    __be32 sequence;
    __be32 utilization_milli; /* U x 1000 */
    __be32 capacity_milli;    /* C x 1000, in CPUs */
};

#endif
