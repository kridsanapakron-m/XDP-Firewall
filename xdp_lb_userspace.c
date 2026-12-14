#include <arpa/inet.h>
#include <errno.h>
#include <bpf/bpf.h>
#include <ifaddrs.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "xdp_lb_common.h"

#define fail(...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr), 1)

static const char *db_dir = "/var/lib/xdp_lb";
static const char *db_path = "/var/lib/xdp_lb/xdp_lb.db";
static const char *map_dir = "/sys/fs/bpf/xdp_lb_test/maps";

/* The dummy interface that holds the VIPs, so this host answers ARP for them. */
#define VIP_DEVICE "xdp_lb0"
static const char *create_vip_device =
    "ip link show " VIP_DEVICE " >/dev/null 2>&1 || ip link add " VIP_DEVICE " type dummy"
    " && ip link set " VIP_DEVICE " up";

/* xdp_lb_schema.sql, embedded as a NUL-terminated string by the Makefile. */
static const char schema[] = {
#include "xdp_lb_schema.h"
};

/* Backends take slots in id order; a service without backends is not written. */
static const char *select_backends =
    "SELECT vip, port, protocol, mode, address,"
    "       row_number() OVER (PARTITION BY service.id ORDER BY backend.id) - 1"
    " FROM service JOIN backend ON backend.service_id = service.id"
    " ORDER BY service.id, backend.id";

struct service {
    struct vip_key key;
    __u32 mode;
    __u32 count;
    __u32 index; /* see struct vip_value */
    struct backend backends[MAX_BACKENDS_PER_VIP];
};

static struct device_config device;
static struct service services[MAX_VIPS];
static int service_count;

static int sql(sqlite3 *db, const char *text, sqlite3_callback read_row)
{
    char *error = NULL;
    int status = sqlite3_exec(db, text, read_row, NULL, &error);

    if (status != SQLITE_OK && status != SQLITE_ABORT)
        fprintf(stderr, "sqlite: %s\n", error);
    sqlite3_free(error);
    return status != SQLITE_OK;
}

static int parse_ip(const char *text, __be32 *address)
{
    return inet_pton(AF_INET, text, address) == 1 ? 0 : fail("invalid IPv4 address '%s'", text);
}

static int read_device(void *unused, int columns, char **row, char **names)
{
    device.fragment_handling_enabled = atoi(row[1]);
    device.icmp_pmtu_enabled = atoi(row[2]);
    return parse_ip(row[0], &device.ip_address);
}

static int read_backend(void *unused, int columns, char **row, char **names)
{
    int slot = atoi(row[5]);
    struct service *service;

    if (slot == 0) {
        if (service_count == MAX_VIPS)
            return fail("more than %d services", MAX_VIPS);
        service = &services[service_count++];
        service->key.port = htons(atoi(row[1]));
        service->key.protocol = strcmp(row[2], "udp") ? IPPROTO_TCP : IPPROTO_UDP;
        service->mode = strcmp(row[3], "awfd") ? LB_MODE_HASH : LB_MODE_AWFD;
        if (parse_ip(row[0], &service->key.address))
            return 1;
    }
    if (slot == MAX_BACKENDS_PER_VIP)
        return fail("%s:%s/%s has more than %d backends", row[0], row[1], row[2],
                    MAX_BACKENDS_PER_VIP);
    service = &services[service_count - 1];
    service->count = slot + 1;
    return parse_ip(row[4], &service->backends[slot].address);
}

static int is_vip(__be32 address)
{
    for (int index = 0; index < service_count; index++)
        if (services[index].key.address == address)
            return 1;
    return 0;
}

static int check_addresses(void)
{
    if (!device.ip_address)
        return fail("device ip_address is not set");
    if (is_vip(device.ip_address))
        return fail("the device address is also a VIP");
    for (int index = 0; index < service_count; index++)
        for (__u32 slot = 0; slot < services[index].count; slot++)
            if (is_vip(services[index].backends[slot].address))
                return fail("backend %s is also a VIP",
                            inet_ntoa((struct in_addr){ services[index].backends[slot].address }));
    return 0;
}

/*
 * Reads and checks the whole configuration before any map is touched. The
 * database stays locked until apply has logged what it wrote.
 */
static int read_db(sqlite3 *db)
{
    if (sql(db, "BEGIN IMMEDIATE", NULL) ||
        sql(db, "SELECT ip_address, fragment_handling, icmp_pmtu FROM device", read_device) ||
        sql(db, select_backends, read_backend))
        return 1;
    return check_addresses();
}

/* Refuses maps pinned by an xdp_lb.o built with other key or value types. */
static int open_map(const char *name, __u32 key_size, __u32 value_size)
{
    struct bpf_map_info info = {};
    __u32 info_size = sizeof(info);
    char path[256];
    int fd;

    snprintf(path, sizeof(path), "%s/%s", map_dir, name);
    fd = bpf_obj_get(path);
    if (fd < 0)
        return -fail("cannot open %s: %s", path, strerror(errno));
    if (bpf_map_get_info_by_fd(fd, &info, &info_size) || info.key_size != key_size ||
        info.value_size != value_size)
        return -fail("%s does not match this build; load the new xdp_lb.o", path);
    return fd;
}

static void print_vip(FILE *out, const struct vip_key *key)
{
    fprintf(out, "%s:%u/%s", inet_ntoa((struct in_addr){ key->address }), ntohs(key->port),
           key->protocol == IPPROTO_UDP ? "udp" : "tcp");
}

static int is_configured(const struct vip_key *key)
{
    for (int index = 0; index < service_count; index++)
        if (!memcmp(&services[index].key, key, sizeof(*key)))
            return 1;
    return 0;
}

static int remove_stale_vips(int vip_fd)
{
    struct vip_key stale[MAX_VIPS], key, *previous = NULL;
    int count = 0;

    while (!bpf_map_get_next_key(vip_fd, previous, &key)) {
        if (!is_configured(&key))
            stale[count++] = key;
        previous = &key;
    }
    while (count--) {
        if (bpf_map_delete_elem(vip_fd, &stale[count]))
            return -1;
        printf("removed ");
        print_vip(stdout, &stale[count]);
        printf("\n");
    }
    return 0;
}

/* A VIP already in vip_map keeps its index; a new VIP takes the lowest free one. */
static void assign_indexes(int vip_fd)
{
    char used[MAX_VIPS] = {};
    struct vip_value vip;
    __u32 free_index = 0;

    for (int index = 0; index < service_count; index++) {
        struct service *service = &services[index];

        service->index = MAX_VIPS;
        if (!bpf_map_lookup_elem(vip_fd, &service->key, &vip) && vip.index < MAX_VIPS &&
            !used[vip.index])
            used[service->index = vip.index] = 1;
    }
    for (int index = 0; index < service_count; index++) {
        if (services[index].index < MAX_VIPS)
            continue;
        while (used[free_index])
            free_index++;
        used[services[index].index = free_index] = 1;
    }
}

static int write_service(int vip_fd, int backend_fd, const struct service *service, FILE *out)
{
    struct vip_value vip = { .backend_count = service->count, .mode = service->mode,
                             .index = service->index };

    for (__u32 slot = 0; slot < service->count; slot++) {
        __u32 key = service->index * MAX_BACKENDS_PER_VIP + slot;

        if (bpf_map_update_elem(backend_fd, &key, &service->backends[slot], BPF_ANY))
            return -1;
    }
    if (bpf_map_update_elem(vip_fd, &service->key, &vip, BPF_ANY))
        return -1;
    if (!out)
        return 0;

    print_vip(out, &service->key);
    fprintf(out, " %s ->", service->mode == LB_MODE_AWFD ? "awfd" : "hash");
    for (__u32 slot = 0; slot < service->count; slot++)
        fprintf(out, " %s", inet_ntoa((struct in_addr){ service->backends[slot].address }));
    fprintf(out, "\n");
    return 0;
}

/*
 * Updates in place instead of flushing, so live traffic never misses a VIP: a
 * VIP's slots are written before its vip_map entry. Slots past a VIP's count are
 * never read, so they are left as they are.
 */
static int write_maps(int vip_fd, int backend_fd, int device_fd, FILE *out)
{
    assign_indexes(vip_fd);
    if (remove_stale_vips(vip_fd) || bpf_map_update_elem(device_fd, &(__u32){0}, &device, BPF_ANY))
        return -1;
    fprintf(out, "device %s fragment_handling=%u icmp_pmtu=%u\n",
           inet_ntoa((struct in_addr){ device.ip_address }),
           device.fragment_handling_enabled, device.icmp_pmtu_enabled);

    for (int index = 0; index < service_count; index++)
        if (write_service(vip_fd, backend_fd, &services[index], out))
            return -1;
    return 0;
}

/* VIP_DEVICE holds nothing but VIPs, so any other address on it is an old one. */
static int remove_old_addresses(void)
{
    FILE *ip = popen("ip -force -batch -", "w");
    struct ifaddrs *list = NULL;

    getifaddrs(&list);
    for (struct ifaddrs *entry = list; entry; entry = entry->ifa_next) {
        struct sockaddr_in *address = (struct sockaddr_in *)entry->ifa_addr;

        if (address && address->sin_family == AF_INET && !strcmp(entry->ifa_name, VIP_DEVICE) &&
            !is_vip(address->sin_addr.s_addr))
            fprintf(ip, "addr del %s/32 dev " VIP_DEVICE "\n", inet_ntoa(address->sin_addr));
    }
    freeifaddrs(list);
    return pclose(ip) ? fail("cannot remove old VIPs from " VIP_DEVICE) : 0;
}

static int add_addresses(void)
{
    FILE *ip = popen("ip -force -batch -", "w");

    for (int index = 0; index < service_count; index++)
        fprintf(ip, "addr replace %s/32 dev " VIP_DEVICE "\n",
                inet_ntoa((struct in_addr){ services[index].key.address }));
    return pclose(ip) ? fail("cannot add VIPs to " VIP_DEVICE) : 0;
}

static int log_apply(sqlite3 *db, const char *config)
{
    char *insert = sqlite3_mprintf("INSERT INTO apply_log (config) SELECT %Q WHERE %Q IS NOT"
                                   " (SELECT config FROM apply_log ORDER BY id DESC LIMIT 1)",
                                   config, config);
    int status = sql(db, insert, NULL) || sql(db, "COMMIT", NULL);

    sqlite3_free(insert);
    return status;
}

/*
 * A VIP's address is added after its maps are written and removed before them, so
 * traffic only arrives while the maps are ready. The configuration lines are
 * collected in memory, then printed and logged. Returns 1 if nothing was changed,
 * 2 if it failed after it began to write.
 */
static int apply(sqlite3 *db)
{
    char *config = NULL;
    size_t size;
    FILE *out;
    int vip_fd, backend_fd, device_fd, status;

    if (read_db(db))
        return 1;
    vip_fd = open_map("vip_map", sizeof(struct vip_key), sizeof(struct vip_value));
    backend_fd = open_map("backend_map", sizeof(__u32), sizeof(struct backend));
    device_fd = open_map("device_ip_map", sizeof(__u32), sizeof(struct device_config));
    if (vip_fd < 0 || backend_fd < 0 || device_fd < 0)
        return 1;
    if (system(create_vip_device))
        return fail("cannot create " VIP_DEVICE);

    out = open_memstream(&config, &size);
    status = remove_old_addresses() ||
             (write_maps(vip_fd, backend_fd, device_fd, out) &&
              fail("cannot write maps: %s", strerror(errno))) ||
             add_addresses();
    fclose(out);
    fputs(config, stdout);
    if (!status)
        status = log_apply(db, config);
    free(config);
    return status ? 2 : 0;
}

/* Leaves out TCP backends that refused connections for limit seconds, unless none is left. */
static int watch(sqlite3 *db, int limit)
{
    static const struct timeval timeout = { .tv_usec = 500000 };
    static time_t seen[MAX_VIPS][MAX_BACKENDS_PER_VIP];
    int vip_fd = open_map("vip_map", sizeof(struct vip_key), sizeof(struct vip_value));
    int backend_fd = open_map("backend_map", sizeof(__u32), sizeof(struct backend));
    struct vip_value vip;

    for (; vip_fd >= 0 && backend_fd >= 0 && !read_db(db); service_count = 0, sleep(1)) {
        for (int index = 0; index < service_count; index++) {
            struct service *service = &services[index];
            __u32 alive = 0;

            for (__u32 slot = 0; slot < service->count; slot++) {
                struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = service->key.port,
                                          .sin_addr = { service->backends[slot].address } };
                int sock = socket(AF_INET, SOCK_STREAM, 0);

                setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
                if (service->key.protocol == IPPROTO_UDP || !connect(sock, (void *)&to, sizeof(to)))
                    seen[index][slot] = time(NULL);
                close(sock);
                if (time(NULL) - seen[index][slot] < limit)
                    service->backends[alive++] = service->backends[slot];
            }
            if (alive)
                service->count = alive;
            if (bpf_map_lookup_elem(vip_fd, &service->key, &vip))
                continue;
            service->index = vip.index;
            if (write_service(vip_fd, backend_fd, service,
                              vip.backend_count == service->count ? NULL : stdout))
                return fail("cannot write maps: %s", strerror(errno));
        }
        fflush(stdout);
        sql(db, "COMMIT", NULL);
    }
    return 1;
}

/* Runs the SQL files in one transaction; closing the database rolls back a failed load. */
static int load(sqlite3 *db, char **paths, int count)
{
    char *text = NULL;
    size_t size = 0;
    int status = sql(db, "BEGIN", NULL);

    for (int index = 0; index < count && !status; index++) {
        FILE *file = fopen(paths[index], "r");

        if (!file) {
            status = fail("cannot open %s: %s", paths[index], strerror(errno));
            break;
        }
        if (getdelim(&text, &size, '\0', file) > 0 && sql(db, text, NULL))
            status = fail("in %s", paths[index]);
        fclose(file);
    }
    free(text);
    return status || sql(db, "COMMIT", NULL);
}

int main(int argc, char **argv)
{
    const char *path = getenv("XDP_LB_DB");
    int loading = argc > 2 && !strcmp(argv[1], "load");
    int watching = argc == 3 && !strcmp(argv[1], "watch") && atoi(argv[2]) > 0;
    sqlite3 *db;
    int status;

    if (!loading && !watching && (argc != 2 || strcmp(argv[1], "apply")))
        return fail("usage: xdp_lb_userspace load FILE.sql... | apply | watch SECONDS\n"
                    "database: $XDP_LB_DB, default %s", db_path);
    if (!path) {
        mkdir(db_dir, 0755);
        path = db_path;
    }
    if (sqlite3_open(path, &db) != SQLITE_OK) {
        status = fail("cannot open %s: %s", path, sqlite3_errmsg(db));
    } else {
        sqlite3_busy_timeout(db, 5000);
        status = sql(db, schema, NULL);
        if (!status)
            status = loading ? load(db, argv + 2, argc - 2) :
                     watching ? watch(db, atoi(argv[2])) : apply(db);
    }
    sqlite3_close(db);
    return status;
}
