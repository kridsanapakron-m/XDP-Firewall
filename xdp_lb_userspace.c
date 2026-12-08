#include <arpa/inet.h>
#include <errno.h>
#include <bpf/bpf.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "xdp_lb_common.h"

#define fail(...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr), 1)

static const char *db_dir = "/var/lib/xdp_lb";
static const char *db_path = "/var/lib/xdp_lb/xdp_lb.db";
static const char *map_dir = "/sys/fs/bpf/xdp_lb_test/maps";

/* xdp_lb_schema.sql, embedded as a NUL-terminated string by the Makefile. */
static const char schema[] = {
#include "xdp_lb_schema.h"
};

/* Backends take slots in id order; a service without backends is not written. */
static const char *select_backends =
    "SELECT vip, port, protocol, address,"
    "       row_number() OVER (PARTITION BY service.id ORDER BY backend.id) - 1"
    " FROM service JOIN backend ON backend.service_id = service.id"
    " ORDER BY service.id, backend.id";

struct service {
    struct vip_key key;
    __u32 count;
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
    int slot = atoi(row[4]);
    struct service *service;

    if (slot == 0) {
        if (service_count == MAX_VIPS)
            return fail("more than %d services", MAX_VIPS);
        service = &services[service_count++];
        service->key.port = htons(atoi(row[1]));
        service->key.protocol = strcmp(row[2], "udp") ? IPPROTO_TCP : IPPROTO_UDP;
        if (parse_ip(row[0], &service->key.address))
            return 1;
    }
    if (slot == MAX_BACKENDS_PER_VIP)
        return fail("%s:%s/%s has more than %d backends", row[0], row[1], row[2],
                    MAX_BACKENDS_PER_VIP);
    service = &services[service_count - 1];
    service->count = slot + 1;
    return parse_ip(row[3], &service->backends[slot].address);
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
    return device.ip_address ? 0 : fail("device ip_address is not set");
}

static int open_map(const char *name)
{
    char path[256];
    int fd;

    snprintf(path, sizeof(path), "%s/%s", map_dir, name);
    fd = bpf_obj_get(path);
    if (fd < 0)
        fprintf(stderr, "cannot open %s: %s\n", path, strerror(errno));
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

/* Deletes the slots no packet can reach: their VIP is gone or counts fewer slots. */
static int remove_unreachable_slots(int vip_fd, int backend_fd)
{
    static struct backend_key unreachable[MAX_BACKEND_SLOTS];
    struct backend_key key, *previous = NULL;
    struct vip_value vip;
    int count = 0;

    while (!bpf_map_get_next_key(backend_fd, previous, &key)) {
        if (bpf_map_lookup_elem(vip_fd, &key.vip, &vip) || key.slot >= vip.backend_count)
            unreachable[count++] = key;
        previous = &key;
    }
    while (count--)
        if (bpf_map_delete_elem(backend_fd, &unreachable[count]))
            return -1;
    return 0;
}

static int write_service(int vip_fd, int backend_fd, const struct service *service, FILE *out)
{
    struct backend_key key = { .vip = service->key };
    struct vip_value vip = { .backend_count = service->count };

    for (key.slot = 0; key.slot < service->count; key.slot++)
        if (bpf_map_update_elem(backend_fd, &key, &service->backends[key.slot], BPF_ANY))
            return -1;
    if (bpf_map_update_elem(vip_fd, &service->key, &vip, BPF_ANY))
        return -1;

    print_vip(out, &service->key);
    fprintf(out, " ->");
    for (__u32 slot = 0; slot < service->count; slot++)
        fprintf(out, " %s", inet_ntoa((struct in_addr){ service->backends[slot].address }));
    fprintf(out, "\n");
    return 0;
}

/*
 * Updates in place instead of flushing, so live traffic never misses a VIP:
 * a VIP's slots are written before its count, and a slot is deleted only
 * after no count reaches it.
 */
static int write_maps(int vip_fd, int backend_fd, int device_fd, FILE *out)
{
    if (remove_stale_vips(vip_fd) || remove_unreachable_slots(vip_fd, backend_fd) ||
        bpf_map_update_elem(device_fd, &(__u32){0}, &device, BPF_ANY))
        return -1;
    fprintf(out, "device %s fragment_handling=%u icmp_pmtu=%u\n",
           inet_ntoa((struct in_addr){ device.ip_address }),
           device.fragment_handling_enabled, device.icmp_pmtu_enabled);

    for (int index = 0; index < service_count; index++)
        if (write_service(vip_fd, backend_fd, &services[index], out))
            return -1;
    return remove_unreachable_slots(vip_fd, backend_fd);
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

/* The configuration lines are collected in memory, then printed and logged. */
static int apply(sqlite3 *db)
{
    char *config = NULL;
    size_t size;
    FILE *out;
    int vip_fd, backend_fd, device_fd, status = 0;

    if (read_db(db))
        return 1;
    vip_fd = open_map("vip_map");
    backend_fd = open_map("backend_map");
    device_fd = open_map("device_ip_map");
    if (vip_fd < 0 || backend_fd < 0 || device_fd < 0)
        return 1;
    out = open_memstream(&config, &size);
    if (write_maps(vip_fd, backend_fd, device_fd, out))
        status = fail("cannot write maps: %s", strerror(errno));
    fclose(out);
    fputs(config, stdout);
    if (!status)
        status = log_apply(db, config);
    free(config);
    return status;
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
    sqlite3 *db;
    int status;

    if (!loading && (argc != 2 || strcmp(argv[1], "apply")))
        return fail("usage: xdp_lb_userspace load FILE.sql... | apply\n"
                    "database: $XDP_LB_DB, default %s", db_path);
    if (!path) {
        mkdir(db_dir, 0755);
        path = db_path;
    }
    if (sqlite3_open(path, &db) != SQLITE_OK) {
        status = fail("cannot open %s: %s", path, sqlite3_errmsg(db));
    } else {
        sqlite3_busy_timeout(db, 5000);
        status = sql(db, schema, NULL) || (loading ? load(db, argv + 2, argc - 2) : apply(db));
    }
    sqlite3_close(db);
    return status;
}
