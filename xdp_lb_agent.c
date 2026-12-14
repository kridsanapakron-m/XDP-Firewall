#include <arpa/inet.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "xdp_lb_common.h"

/*
 * Answers AWFD probes with the utilization U and capacity C of one backend,
 * read from a cgroup v2 directory (the paper's DIPs report load and processing
 * time instead, Section IV-B). The cgroup is either the whole machine:
 *   xdp_lb_agent 192.168.100.30 /sys/fs/cgroup
 * or the cgroup the server runs in, here inside the backend's netns:
 *   nsenter --net=/var/run/netns/server_1 -- xdp_lb_agent 192.168.201.2 /sys/fs/cgroup/backend1
 * ip netns exec would remount /sys and hide /sys/fs/cgroup.
 */

static const char *cgroup_dir;

/* fscanf on a file of the cgroup; returns the values read, or -1 if it cannot be read. */
static int scan_cgroup(const char *name, const char *format, ...)
{
    char path[512];
    va_list values;
    FILE *file;
    int count;

    snprintf(path, sizeof(path), "%s/%s", cgroup_dir, name);
    if (!(file = fopen(path, "r")))
        return -1;
    va_start(values, format);
    count = vfscanf(file, format, values);
    va_end(values);
    fclose(file);
    return count;
}

/* CPUs in cpuset.cpus.effective, a list such as "0-3,6"; 0 if the file is missing. */
static __u32 count_cpuset(void)
{
    char list[1024];
    unsigned int first, last;
    __u32 count = 0;

    if (scan_cgroup("cpuset.cpus.effective", "%1023s", list) != 1)
        return 0;
    for (char *range = strtok(list, ","); range; range = strtok(NULL, ","))
        count += sscanf(range, "%u-%u", &first, &last) == 2 ? last - first + 1 : 1;
    return count;
}

/*
 * C in CPUs x1000: the CPUs of the cpuset (every online CPU without one), lowered
 * to the cpu.max quota ("quota period") if that is smaller. The root cgroup has
 * no cpu.max, and "max" means no quota.
 */
static __u32 read_capacity_milli(void)
{
    unsigned long long quota, period;
    __u32 cpus = count_cpuset(), capacity;

    capacity = (cpus ? cpus : sysconf(_SC_NPROCESSORS_ONLN)) * AWFD_MILLI;
    if (scan_cgroup("cpu.max", "%llu %llu", &quota, &period) == 2 && period &&
        quota * AWFD_MILLI / period < capacity)
        capacity = quota * AWFD_MILLI / period;
    return capacity;
}

static unsigned long long now_usec(void)
{
    struct timespec now;

    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec * 1000000ULL + now.tv_nsec / 1000;
}

/* U x1000 over the time since the previous probe; unmeasurable counts as full. */
static __u32 utilization_milli(unsigned long long used_usec, unsigned long long elapsed_usec,
                               __u32 capacity_milli)
{
    unsigned long long offered = elapsed_usec * capacity_milli / AWFD_MILLI;
    unsigned long long utilization = offered ? used_usec * AWFD_MILLI / offered : AWFD_MILLI;

    return utilization < AWFD_MILLI ? utilization : AWFD_MILLI;
}

int main(int argc, char **argv)
{
    struct sockaddr_in address = { .sin_family = AF_INET, .sin_port = htons(AWFD_AGENT_PORT) };
    unsigned long long last_usage_usec, last_time_usec;
    int sock;

    if (argc != 3 || inet_pton(AF_INET, argv[1], &address.sin_addr) != 1) {
        fputs("usage: xdp_lb_agent <backend_ip> <cgroup_dir>\n", stderr);
        return 1;
    }
    cgroup_dir = argv[2];
    if (scan_cgroup("cpu.stat", "usage_usec %llu", &last_usage_usec) != 1) {
        fprintf(stderr, "cannot read %s/cpu.stat\n", cgroup_dir);
        return 1;
    }

    sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0 || bind(sock, (void *)&address, sizeof(address))) {
        fprintf(stderr, "cannot bind %s:%d: %s\n", argv[1], AWFD_AGENT_PORT, strerror(errno));
        return 1;
    }
    last_time_usec = now_usec();

    for (;;) {
        struct sockaddr_in from;
        socklen_t from_length = sizeof(from);
        unsigned long long usage_usec, time_usec;
        struct awfd_probe_reply reply;
        __u32 capacity_milli;

        if (recvfrom(sock, &reply.sequence, sizeof(reply.sequence), 0, (void *)&from,
                     &from_length) != sizeof(reply.sequence) ||
            scan_cgroup("cpu.stat", "usage_usec %llu", &usage_usec) != 1)
            continue;
        time_usec = now_usec();
        capacity_milli = read_capacity_milli();
        reply.utilization_milli = htonl(utilization_milli(usage_usec - last_usage_usec,
                                                          time_usec - last_time_usec,
                                                          capacity_milli));
        reply.capacity_milli = htonl(capacity_milli);
        last_usage_usec = usage_usec;
        last_time_usec = time_usec;
        sendto(sock, &reply, sizeof(reply), 0, (void *)&from, from_length);
    }
}
