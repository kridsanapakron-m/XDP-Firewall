DELETE FROM device;
DELETE FROM service;

INSERT INTO device (ip_address, fragment_handling, icmp_pmtu) VALUES ('192.168.100.20', 0, 0);

INSERT INTO service (vip, port, protocol) VALUES
    ('192.168.100.100', 8080, 'tcp'),
    ('192.168.100.100', 8080, 'udp'),
    ('192.168.100.100', 8081, 'udp'),
    ('192.168.100.100', 5001, 'tcp');

WITH backends (address) AS (VALUES ('192.168.201.2'), ('192.168.202.2'), ('192.168.203.2'))
INSERT INTO backend (service_id, address) SELECT service.id, backends.address FROM service, backends;
