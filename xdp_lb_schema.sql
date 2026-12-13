-- Configuration database of xdp_lb. xdp_lb_userspace runs this file every time
-- it opens the database, so every statement must be safe to repeat.

PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;

-- Single row: written to device_ip_map.
CREATE TABLE IF NOT EXISTS device (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    ip_address TEXT NOT NULL,
    fragment_handling INTEGER NOT NULL DEFAULT 0 CHECK (fragment_handling IN (0, 1)),
    icmp_pmtu INTEGER NOT NULL DEFAULT 0 CHECK (icmp_pmtu IN (0, 1))
);

-- One row per VIP: written to vip_map. mode picks the backend of a new flow.
CREATE TABLE IF NOT EXISTS service (
    id INTEGER PRIMARY KEY,
    vip TEXT NOT NULL,
    port INTEGER NOT NULL CHECK (port BETWEEN 1 AND 65535),
    protocol TEXT NOT NULL CHECK (protocol IN ('tcp', 'udp')),
    mode TEXT NOT NULL DEFAULT 'hash' CHECK (mode IN ('hash', 'awfd')),
    UNIQUE (vip, port, protocol)
);

-- Backends of a service: written to backend_map, taking slots in id order.
CREATE TABLE IF NOT EXISTS backend (
    id INTEGER PRIMARY KEY,
    service_id INTEGER NOT NULL REFERENCES service (id) ON DELETE CASCADE,
    address TEXT NOT NULL,
    UNIQUE (service_id, address)
);

-- History: each apply stores the configuration it wrote to the maps, as the lines
-- it prints, unless it equals the previous entry. "at" is in UTC.
CREATE TABLE IF NOT EXISTS apply_log (
    id INTEGER PRIMARY KEY,
    at TEXT NOT NULL DEFAULT (datetime('now')),
    config TEXT NOT NULL
);
