-- One VIP whose backends are the three namespaces of C, in hash mode (lb.sh adds conf/awfd.sql for awfd).
DELETE FROM device;
DELETE FROM service;

INSERT INTO device (ip_address) VALUES ('192.168.100.20');
INSERT INTO service (vip, port, protocol) VALUES ('192.168.100.100', 8080, 'tcp');

WITH backends (address) AS (VALUES ('192.168.201.2'), ('192.168.202.2'), ('192.168.203.2'))
INSERT INTO backend (service_id, address) SELECT service.id, backends.address FROM service, backends;
