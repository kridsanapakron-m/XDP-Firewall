-- No VIP: xdp_lb passes every packet to the kernel, where another load balancer serves the VIP.
DELETE FROM service;
