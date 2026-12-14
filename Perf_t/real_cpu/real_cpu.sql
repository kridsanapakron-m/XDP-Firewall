-- One VIP in awfd mode whose only backend is the whole of machine C.
DELETE FROM device;
DELETE FROM service;

INSERT INTO device (ip_address) VALUES ('192.168.100.20');
INSERT INTO service (vip, port, protocol, mode) VALUES ('192.168.100.100', 8080, 'tcp', 'awfd');
INSERT INTO backend (service_id, address) VALUES (last_insert_rowid(), '192.168.100.30');
