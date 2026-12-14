-- One VIP in front of the three backends of C, in hash mode (lb.sh adds conf/awfd.sql for awfd).
DELETE FROM device;
DELETE FROM service;
INSERT INTO device (ip_address) VALUES ('192.168.100.20');
INSERT INTO service (vip, port, protocol) VALUES ('192.168.100.100', 8080, 'tcp');
INSERT INTO backend (service_id, address) VALUES
    ((SELECT id FROM service), '192.168.201.2'),
    ((SELECT id FROM service), '192.168.202.2'),
    ((SELECT id FROM service), '192.168.203.2');
