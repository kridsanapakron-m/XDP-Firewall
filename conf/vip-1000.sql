-- 1000 UDP VIPs from 10.100.0.1, each with one backend taken in turn.
DELETE FROM service;

WITH RECURSIVE n (i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000)
INSERT INTO service (vip, port, protocol) SELECT '10.100.' || (i / 256) || '.' || (i % 256), 8080, 'udp' FROM n;

INSERT INTO backend (service_id, address)
    SELECT id, '192.168.20' || ((row_number() OVER (ORDER BY id) - 1) % 3 + 1) || '.2' FROM service;
