# Web UI

Edits the configuration database and runs `xdp_lb_userspace apply`. If that fails, the old configuration is kept.

## Setup on the load balancer (once)

The UI runs as a normal user, here `ubuntu`. XDP must already be loaded, with its maps pinned.

```sh
sudo apt install python3-flask
sudo install -d -o ubuntu /var/lib/xdp_lb
sudo install -o root -m 755 xdp_lb_userspace /usr/local/sbin/     # repeat after every make
echo 'ubuntu ALL=(root) NOPASSWD: /usr/local/sbin/xdp_lb_userspace apply' | sudo tee /etc/sudoers.d/xdp_lb
sudo chmod 440 /etc/sudoers.d/xdp_lb
sysctl net.ipv4.conf.all.arp_ignore                               # must be 0
```

## Run

```sh
python3 webui/app.py                              # on the load balancer
ssh -L 8080:127.0.0.1:8080 ubuntu@LOAD_BALANCER   # on your computer, then open http://127.0.0.1:8080
```

There is no login: anyone who can use port 8080 of the load balancer itself can change the configuration.
