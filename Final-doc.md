# Final Doc for HAProxy, Keepalived and Kubernetes

```bash
apt install keepalivd haproxy -y
```

## Keepalived

```bash

cat >> /etc/keepalived/check_apiserver.sh <<EOF 
#!/bin/sh

errorExit() {
  echo "*** " 1>&2
  exit 1
}

curl --silent --max-time 2 --insecure https://localhost:6443/ -o /dev/null || errorExit "Error GET https://localhost:6443/"
if ip addr | grep -q 172.16.16.100; then
  curl --silent --max-time 2 --insecure https://172.16.16.100:6443/ -o /dev/null || errorExit "Error GET https://172.16.16.100:6443/"
fi
EOF

# Execute Permission
chmod +x /etc/keepalived/check_apiserver.sh

cat >> /etc/keepalived/keepalived.conf <<EOF
vrrp_script check_apiserver {
  script "/etc/keepalived/check_apiserver.sh"
  interval 3
  timeout 10
  fall 5
  rise 2
  weight -2
}

vrrp_instance VI_1 {
    state BACKUP
    interface eth1
    virtual_router_id 1
    priority 100
    advert_int 5
    authentication {
        auth_type PASS
        auth_pass mysecret
    }
    virtual_ipaddress {
        172.16.16.100
    }
    track_script {
        check_apiserver
    }
}
EOF
# Start Keepalived
systemctl enable --now keepalived
```

## HAProxy

Update **/etc/haproxy/haproxy.cfg**

```bash
cat >> /etc/haproxy/haproxy.cfg <<EOF
frontend kubernetes-frontend
  bind *:6443
  mode tcp
  option tcplog
  default_backend kubernetes-backend

backend kubernetes-backend
  option httpchk GET /healthz
  http-check expect status 200
  mode tcp
  option ssl-hello-chk
  balance roundrobin
    server kmaster1 172.16.16.101:6443 check fall 3 rise 2
    server kmaster2 172.16.16.102:6443 check fall 3 rise 2
    server kmaster3 172.16.16.103:6443 check fall 3 rise 2


frontend ingress-https
  bind *:443
  mode tcp
  option tcplog
  default_backend ingress-https-backend

backend ingress-https-backend
  mode tcp
  balance roundrobin
  option tcp-check
  server kmaster1 172.16.16.101:32593 check
  server kmaster2 172.16.16.102:32593 check
  server kmaster3 172.16.16.103:32593 check
EOF

# Enable & restart haproxy service
systemctl enable haproxy && systemctl restart haproxy
```

## Kubernetes Initial Script

```bash
#!/bin/bash
# Kubernetes Node Bootstrap Script
# Works for both master and worker
# Latest Kubernetes + containerd

set -e

echo "[1] Disable Swap"
swapoff -a
sed -i '/swap/d' /etc/fstab

echo "[2] Disable UFW Firewall (if enabled)"
if systemctl is-active --quiet ufw; then
  systemctl disable --now ufw
fi

echo "[3] Enable Kernel Modules"
cat >/etc/modules-load.d/containerd.conf <<EOF
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

echo "[4] Apply Kernel Settings"
cat >/etc/sysctl.d/kubernetes.conf <<EOF
net.bridge.bridge-nf-call-ip6tables = 1
net.bridge.bridge-nf-call-iptables  = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system

echo "[5] Install containerd runtime"
apt update -y
apt install -y containerd

mkdir -p /etc/containerd
containerd config default >/etc/containerd/config.toml

# Systemd cgroup driver (recommended by Kubernetes)
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml

systemctl restart containerd
systemctl enable containerd

echo "[6] Add Kubernetes apt repository"
apt install -y apt-transport-https ca-certificates curl

mkdir -p /etc/apt/keyrings
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.30/deb/Release.key \
  | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

cat >/etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] \
https://pkgs.k8s.io/core:/stable:/v1.30/deb/ /
EOF

echo "[7] Install latest Kubernetes components"
apt update -y
apt install -y kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl

echo "------------------------------------------------------"
echo "Kubernetes latest version installed successfully!"
echo "Run this script on all nodes before kubeadm init/join."
echo "------------------------------------------------------"
```