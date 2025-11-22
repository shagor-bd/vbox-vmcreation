# Buid K8S

## Metrics Server

Install **Kubernetes Metrics Server (insecure mode)** so it works immediately on kubeadm clusters without TLS verification problems.

### ✔ Disables TLS certificate validation

### ✔ Allows `--kubelet-insecure-tls`

### ✔ Works on Kubernetes 1.30

### ✔ Works on containerd

### ✔ Works on all CNI (Calico/Cilium/Flannel)

---

### ✅ **Step 1: Apply Metrics Server with insecure flags**

Run this:

```bash
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
```

Now patch it to make it "not secure":

```bash
kubectl -n kube-system patch deployment metrics-server \
  --type='json' \
  -p='[
        {"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-insecure-tls"},
        {"op": "add", "path": "/spec/template/spec/containers/0/args/-", "value": "--kubelet-preferred-address-types=InternalIP,ExternalIP,Hostname"}
      ]'
```

---

### ✅ **Step 2: Wait for Metrics Server pods**

```bash
kubectl get pods -n kube-system -w
```

You should see:

```bash
metrics-server-xxxx Running
```

---

### ✅ **Step 3: Test metrics**

Wait 30 seconds, then run:

```bash
kubectl top nodes
kubectl top pods -A
```

Expected output:

```bash
NAME       CPU(cores)   MEMORY(bytes)
kmaster1   120m         800Mi
worker1    60m          500Mi
```

---

### 📝 Why “not secure” mode is required?

Because kubeadm clusters don't use serving certificates on kubelet unless manually configured, so metrics-server cannot verify TLS.

`--kubelet-insecure-tls` bypasses this.

This is fully normal for labs and private clusters.

---

### ⭐ (Optional) Install with one-line insecure YAML

If you prefer, use this *ready-made insecure version*:

```bash
kubectl apply -f https://raw.githubusercontent.com/bitzme/k8s-yamls/main/metrics-server/metrics-server-insecure.yaml
```

---

## Install nginx ingress controller

Deploy an **Ingress Controller** on your Kubernetes cluster (v1.30) using **NGINX Ingress Controller** — the most widely used option.

This setup works with:

✔ kubeadm
✔ Calico CNI
✔ containerd
✔ Multi-master
✔ Worker nodes
✔ Ubuntu 20.04

---

### ✅ **Step 1: Create the ingress-nginx namespace**

```bash
kubectl create namespace ingress-nginx
```

---
    
### ✅ **Step 2: Deploy NGINX Ingress Controller (latest stable)**

Run:

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.11.2/deploy/static/provider/baremetal/deploy.yaml
```

This manifest includes:

* Deployment for ingress-nginx-controller
* ServiceAccount
* ClusterRoles / RoleBindings
* Validating webhook
* Baremetal service (NodePort)
* Works without CloudLB

---

### ❗ Important: It creates a **NodePort** service

After deployment, run:

```bash
kubectl get svc -n ingress-nginx
```

You will see:

```bash
ingress-nginx-controller   NodePort   10.96.x.x   <none>   80:30080/TCP   443:30443/TCP
```

Meaning you can access ingress from any node via:

```bash
http://<node-ip>:30080
https://<node-ip>:30443
```

---

### ✅ **Step 3: Wait for pods to be ready**

```bash 
kubectl get pods -n ingress-nginx -w
```

You should see:

```bash
ingress-nginx-controller-xxxx  Running
```

To run **one Ingress Controller pod on each master node** (kmaster1, kmaster2, kmaster3), you need to:

✔ Make the controller run on master nodes
✔ Allow it to tolerate the control-plane taint
✔ Convert the controller from **Deployment → DaemonSet** OR keep Deployment with anti-affinity

The simplest and best choice for HA is:

### ✅ **Convert Ingress Controller → DaemonSet (one pod per master)**

This guarantees **exactly 1 pod on each master**, automatically.

---

### ✅ **Step 1: Remove toleration and nodeSelector from Deployment**

Let’s patch the deployment first to schedule only on masters.

Check taints:

```bash
kubectl get nodes -o json | jq '.items[].spec.taints'
```

You will likely see:

```bash
node-role.kubernetes.io/control-plane:NoSchedule
```

---

### ⭐ **Step 2: Patch the Deployment to run ONLY on master nodes**

Run:

```bash
kubectl -n ingress-nginx patch deployment ingress-nginx-controller \
  --type='json' \
  -p='[
        {"op": "add", "path": "/spec/template/spec/tolerations", "value":[{"key":"node-role.kubernetes.io/control-plane","operator":"Exists","effect":"NoSchedule"}]},
        {"op": "add", "path": "/spec/template/spec/nodeSelector", "value":{"node-role.kubernetes.io/control-plane":""}}
      ]'
```

Now the ingress controller will schedule **only on master nodes**.

---

### ⭐ **Step 3: Scale to 3 replicas (1 per master)**

Run:

```bash
kubectl -n ingress-nginx scale deployment ingress-nginx-controller --replicas=3
```

---

### ⭐ **Step 4: Add Pod Anti-Affinity (one per node)**

```bash
kubectl -n ingress-nginx patch deployment ingress-nginx-controller \
  --type='json' \
  -p='[
    {
      "op": "add",
      "path": "/spec/template/spec/affinity",
      "value": {
        "podAntiAffinity": {
          "requiredDuringSchedulingIgnoredDuringExecution": [
            {
              "labelSelector": {
                "matchExpressions": [
                  {
                    "key": "app.kubernetes.io/component",
                    "operator": "In",
                    "values": ["controller"]
                  }
                ]
              },
              "topologyKey": "kubernetes.io/hostname"
            }
          ]
        }
      }
    }
  ]'
```

This enforces:

✔ Only 1 Ingress pod per master
✔ Never co-locate 2 pods on the same node

---

### 🔍 **Verify status**

```bash
kubectl get pods -n ingress-nginx -o wide
```

Expected:

```bash
ingress-nginx-controller-xxxxx   Running   kmaster1
ingress-nginx-controller-yyyyy   Running   kmaster2
ingress-nginx-controller-zzzzz   Running   kmaster3
```

---

## TLS with **Cert Manager**:

### ⭐ Use a **local domain** like `example.org` but issue **self-signed TLS** with Cert Manager

(no DNS required, no Let’s Encrypt needed)

You will get:

✔ real TLS certificates
✔ automatic renewal
✔ valid inside the cluster
✔ no dependency on public DNS
✔ works with NGINX ingress
✔ perfect for labs and learning

---

### Option A: Use **self-signed ClusterIssuer**

✔ no DNS
✔ works offline
✔ best for labs
❌ browser will warn unless you import the CA

### Option B: Use **CA Issuer** (your own Root CA)

✔ trusted after importing CA
✔ can issue unlimited certs for example.org
✔ renew automatically

This is the BEST for learning clusters.

---

⭐ I’ll show you Option B: Create your own CA + Cert Manager integration

### Using domain: `example.org`

You will get:

* Root CA
* Cert Manager using the CA
* Automatic TLS for any app:

* `app.example.org`
* `grafana.example.org`
* `prometheus.example.org`
* `dashboard.example.org`

---

### ✅ **Step 1: Create your own CA private key + certificate**

Run on your management node:

```bash
openssl genrsa -out my-root-ca.key 4096
openssl req -x509 -new -nodes -key my-root-ca.key -sha256 -days 3650 -out my-root-ca.crt \
  -subj "/C=BD/ST=Dhaka/O=MyLab/OU=Kubernetes/CN=example.org"
```

This creates:

* `my-root-ca.key` → private CA key
* `my-root-ca.crt` → root CA certificate

---

### ✅ **Step 2: Install Cert Manager (latest stable)**

```bash
kubectl create namespace cert-manager
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/latest/download/cert-manager.yaml
```

Wait until all Cert Manager pods are running:

```bash
kubectl get pods -n cert-manager -w
```

Expected:

```bash
cert-manager-xxxxxxx         Running
cert-manager-cainjector-xxx  Running
cert-manager-webhook-xxx     Running
```

Verify that CRDs exist:

```bash
kubectl get crds | grep cert-manager.io 
```

You should see CRDs like:
    - `clusterissuers.cert-manager.io`
    - `issuers.cert-manager.io`
    - `certificates.cert-manager.io`
    - `certificaterequests.cert-manager.io`

---

### ✅ **Step 3: Upload your CA to Kubernetes as a secret**

```bash
kubectl create secret tls my-root-ca \
  --cert=my-root-ca.crt \
  --key=my-root-ca.key \
  -n cert-manager
```

---

### ✅ **Step 4: Create a CA Issuer in Cert Manager**

Create a `ClusterIssuer`:

```bash
cat <<EOF | kubectl apply -f -
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: my-ca-issuer
spec:
  ca:
    secretName: my-root-ca
EOF
```

This tells Cert Manager:

> “Use this CA for issuing certificates.”

Verify ClusterIssuer:

```bash
kubectl describe clusterissuer my-ca-issuer | grep -A5 Status

Status:
  Conditions:
    Last Transition Time:  2025-11-22T15:27:55Z
    Message:               Signing CA verified
    Observed Generation:   1
    Reason:                KeyPairVerified
    Status:                True
    Type:                  Ready
```

---

### ✅ **Step 5: Create an Ingress with TLS using your CA**

Example for app: `app.example.org`

```bash
cat <<EOF | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: app-ing
  namespace: default
  annotations:
    cert-manager.io/cluster-issuer: my-ca-issuer
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - app.example.org
    secretName: app-example-tls
  rules:
  - host: app.example.org
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: app-service
            port:
              number: 80
EOF
```

This will generate the certificate **automatically**.

---

### 🧪 **Step 6: Add local DNS records**

Since this is a home/lab cluster:

#### Edit `/etc/hosts` (on your laptop/PC)

```bash
172.16.16.51   app.example.org
```

(use the **VIP** of your HA load balancers!)

---

### 🧪 **Step 7: Test certificates**

Check cert status:

```bash
kubectl describe certificate app-example-tls -n default
```

View the created secret:

```bash
kubectl get secret app-example-tls -o yaml
```

---

### ⭐ Optional (Highly Recommended):

#### Import `my-root-ca.crt` into your browser system trust store

Then:

* All `*.example.org` SSL sites will be fully trusted
* No warnings
* Works like a real corporate CA

---

### 🎉 You now have a full private PKI inside Kubernetes

Works for any domain you like:

* `grafana.example.org`
* `prometheus.example.org`
* `dashboard.example.org`
* `api.example.org`
* `jenkins.example.org`

and so on.

---

## Install **Kubernetes Dashboard v2.7+ with HTTPS/TLS** using your **Cert-Manager CA (my-ca-issuer)** and your **local domain** (dashboard.example.org)

This works perfectly on your HA setup with:
    - Ingress NGINX
    - Cert-Manager (self-signed CA)
    - Wildcard certificate or per-app certificate
    - Private VIP (keepalived 192.168.0.30 or similar)

---

### ✅ **STEP 1 — Install Kubernetes Dashboard**

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/dashboard/v2.7.0/aio/deploy/recommended.yaml
```

Verify:

```bash
kubectl get pods -n kubernetes-dashboard
```

---

### ✅ **STEP 2 — Create a Service (ClusterIP → NodePort or keep ClusterIP)**

Dashboard already installs a ClusterIP service named:

```bash
kubernetes-dashboard
```

We will expose it via **Ingress**, so **no need** to change it.

---

### ✅ **STEP 3 — Create a TLS Ingress for dashboard**

Example dashboard URL:

```bash
https://dashboard.example.org
```

Apply this ingress:

```bash
cat <<EOF | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: kubernetes-dashboard-ingress
  namespace: kubernetes-dashboard
  annotations:
    cert-manager.io/cluster-issuer: my-ca-issuer
    nginx.ingress.kubernetes.io/backend-protocol: "HTTPS"
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - dashboard.example.org
    secretName: dashboard-example-org-tls
  rules:
  - host: dashboard.example.org
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: kubernetes-dashboard
            port:
              number: 443
EOF
```

This will:

✔ route traffic to the dashboard HTTPS service
✔ issue a TLS certificate using your CA
✔ make the site accessible at `https://dashboard.example.org`

---

### 🟦 **STEP 4 — Add DNS (local hosts entry)**

Since you are using a private cluster, add this to your workstation:

```bash
sudo nano /etc/hosts
```

Add:

```bash
172.16.16.50   dashboard.example.org
```

(Use your **VIP** from Keepalived!)

---

### 🔐 **STEP 5 — Create an Admin Token / Login User**

Create Service Account:

```bash
kubectl create serviceaccount dashboard-admin-sa -n kubernetes-dashboard
```

Bind admin access:

```bash
kubectl create clusterrolebinding dashboard-admin-sa-binding \
  --clusterrole=cluster-admin \
  --serviceaccount=kubernetes-dashboard:dashboard-admin-sa
```

Get login token:

```bash
kubectl -n kubernetes-dashboard create token dashboard-admin-sa
```

Copy the token → use it to log in.

---

### 🧪 **STEP 6 — Test Dashboard**

Open browser:

```bash 
https://dashboard.example.org
```

You should see:

✔ Valid TLS certificate (trusted if you imported CA)
✔ Kubernetes Dashboard login page
✔ No warnings about insecure HTTPS

---

## Install **Loki + Promtail + Grafana**

Add Helm repo and install Loki + Promtail + Grafana:

```bash
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
```

Searching for the Loki Chart:
```bash
helm search repo grafana/loki-stack
# Output
#NAME                              CHART VERSION   APP VERSION     DESCRIPTION
#grafana/loki                     5.10.0          2.8.3          Helm chart for Grafana Loki in simple, scalable...
#grafana/loki-canary              0.13.0          2.8.3          Helm chart for Grafana Loki Canary
#grafana/loki-distributed         0.71.1          2.8.3          Helm chart for Grafana Loki in microservices mode
#grafana/loki-simple-scalable     1.8.11          2.6.1          Helm chart for Grafana Loki in simple, scalable...
#grafana/loki-stack               2.6.1           2.8.3          Loki: like Prometheus, but for logs.
#grafana/fluent-bit               2.6.0           v2.1.0         Uses fluent-bit Loki go plugin for gathering logs...
#grafana/promtail                 6.14.1          2.8.3          Promtail is an agent which ships the contents of log files.
```

Inspecting and Customizing Chart Values:

```bash
helm show values grafana/loki-stack > values.yaml
```

Edit values.yaml to customize the chart, Make sure its look like below:

```yaml
promtail:
  enabled: true
  config:
    logLevel: info
    serverPort: 3101
    clients:
      - url: http://{{ .Release.Name }}:3100/loki/api/v1/push


fluent-bit:
  enabled: false


grafana:
  enabled: true
  sidecar:
    datasources:
      label: ""
      labelValue: ""
      enabled: true
      maxLines: 1000
  image:
    tag: latest
```

Installing the Loki Stack with Helm:

```bash
helm install loki grafana/loki-stack -f values.yaml
#Output
#WARNING: This chart is deprecated
#NAME: loki
#LAST DEPLOYED: Sat Nov 22 22:45:03 2025
#NAMESPACE: default
#STATUS: deployed
#REVISION: 1
#NOTES:
#The Loki stack has been deployed to your cluster. Loki can now be added as a datasource in Grafana.
#
#See http://docs.grafana.org/features/datasources/loki/ for more detail.
```

Already have:

* `service/loki-grafana` (ClusterIP, port 80)
* Cert-manager with `ClusterIssuer my-ca-issuer`
* NGINX ingress controller

Create a certificate for Grafana (via cert-manager):

Pick a host, for example: `logs.example.org` (or `loki-grafana.example.org`).

```bash
cat <<EOF | kubectl apply -f -
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: loki-grafana-cert
  namespace: default
spec:
  secretName: loki-grafana-tls
  dnsNames:
  - logs.example.org
  issuerRef:
    name: my-ca-issuer
    kind: ClusterIssuer
  privateKey:
    rotationPolicy: Never
EOF
```

Check:

```bash
kubectl get certificate -n default
kubectl get secret loki-grafana-tls -n default
```

Create Ingress for `service/loki-grafana`:

```bash
cat <<EOF | kubectl apply -f -
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: loki-grafana-ingress
  namespace: default
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - logs.example.org
    secretName: loki-grafana-tls
  rules:
  - host: logs.example.org
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: loki-grafana
            port:
              number: 80
EOF
```

Check:

```bash
kubectl describe ingress loki-grafana-ingress -n default
```

You should see `logs.example.org` and `loki-grafana-tls` under TLS.

Point the name to your VIP:

On your laptop/PC:

```bash
sudo nano /etc/hosts
```

Add:

```text
172.16.16.100   logs.example.org
```

Then open:

```text
https://logs.example.org
```

You should get the Loki Grafana login with a valid (trusted) certificate.

If you want, next we can do the same for the Prometheus UI or for the Loki API itself.

Do some test from `loki-demo.yaml`:

```bash
kubectl apply -f loki-demo.yaml
```

Redefine promtail config for Application:

```bash
kubectl get secrets loki-promtail -o jsonpath="{.data.promtail\.yaml}" | base64 -d > promtail.yaml
```

Edit `promtail.yaml`:

Only made chages for our deployment application logs. All changes made after `cri: {}`.

```yaml
scrape_configs:
  # See also https://github.com/grafana/loki/blob/master/production/ksonnet/promtail/scrape_config.libsonnet for reference
  - job_name: kubernetes-pods
    pipeline_stages:
      - cri: {}
      - match:
          selector: '{app="api"}'
          stages:
            - json:
                expressions:
                  log:
            - json:
                source: log
                expressions:
                  code: code
                  method: method
            - json:
                code:
                method:
    kubernetes_sd_configs:
      - role: pod
```

Update secret:

```bash
kubectl delete secrets loki-promtail
kubectl create secret generic loki-promtail --from-file=promtail.yaml -n default
```

Restart the promtail pod:

```bash
kubectl rollout restart daemonset/loki-promtail -n default
```

### Add kublet logs in LOKI

Add below lines in `promtail.yaml`:

```yaml
scrape_configs:
  - job_name: kubelet-journal
    journal:
      max_age: 12h
      path: /var/log/journal
      labels:
        job: kubelet
    relabel_configs:
      - source_labels: ['__journal__systemd_unit']
        regex: 'kubelet.service'
        action: keep
      - source_labels: ['__journal__hostname']
        target_label: instance
```

Update secret:

```bash
kubectl delete secrets loki-promtail
kubectl create secret generic loki-promtail --from-file=promtail.yaml -n default
```

Applying DaemonSet patch and updating configuration:

```bash
kubectl -n default patch ds loki-promtail --patch-file promtail-journal-patch.yaml
```

Restart the promtail pod:

```bash
kubectl rollout restart daemonset/loki-promtail -n default
```

Checking Promtail logs for kubelet journal scraping:

```bash
kubectl logs loki-promtail-v68fw --tail=50 | grep -i journal || kubectl logs loki-promtail-v68fw --tail=50
```

## Install OpenEBS using helm

### **Add Extra Disk to Worker VM:**

```bash
# Check current disks on worker node
lsblk
df -h

# Add new disk (20-50GB recommended for testing)
# Via VirtualBox: 
#   - Stop VM
#   - Settings → Storage → Add Hard Disk
#   - Create VDI (20GB, dynamically allocated)
#   - Start VM
```

### **Prepare the New Disk:**

```bash
# On worker node, identify new disk
sudo fdisk -l

# Format the disk (example for /dev/sdb)
sudo parted /dev/sdb mklabel gpt
sudo parted -a optimal /dev/sdb mkpart primary 0% 100%
sudo mkfs.ext4 /dev/sdb1

# Create mount point and mount
sudo mkdir /mnt/openebs-storage
sudo mount /dev/sdb1 /mnt/openebs-storage

# Add to fstab for persistence
echo '/dev/sdb1 /mnt/openebs-storage ext4 defaults 0 0' | sudo tee -a /etc/fstab
```

### OpenEBS Installation with Node Configuration

### **Use Worker Node for Storage**

```bash
# Label your worker node for OpenEBS storage
kubectl label nodes <worker-node-name> openebs.io/engine=mayastor
# or for cStor:
kubectl label nodes <worker-node-name> openebs.io/storage-pool=default
```

### ❌ **Avoid Using Master Nodes for Storage:**

```bash
# Don't do this for production/test clusters
kubectl taint nodes <master-node-name> openebs.io/engine:NoSchedule-
```


### **1. Install OpenEBS with Node Selector:**

```bash
# Create namespace
kubectl create namespace openebs

# Install OpenEBS with node selector for worker node
helm install openebs openebs/openebs \
  --namespace openebs \
  --set analytics.enabled=false \
  --set localprovisioner.enabled=true \
  --set localprovisioner.basePath="/mnt/openebs-storage" \
  --set ndm.enabled=true \
  --set ndm.nodeSelector."openebs\.io/storage-pool"=default \
  --set cstor.enabled=true \
  --set jiva.enabled=true \
  --set mayastor.enabled=false  # Disable mayastor for simplicity
```

### **2. Create Storage Pool on Worker Node:**

```yaml
# openebs-storage-pool.yaml
apiVersion: openebs.io/v1alpha1
kind: StoragePool
metadata:
  name: cstor-disk-pool
  namespace: openebs
spec:
  type: hostdir
  path: "/mnt/openebs-storage"
---
apiVersion: openebs.io/v1alpha1
kind: StoragePoolClaim
metadata:
  name: cstor-disk-pool
  namespace: openebs
spec:
  name: cstor-disk-pool
  type: hostdir
  maxPools: 1
  poolSpec:
    poolType: striped
```

### **Verify Installation:**

```bash
# Check pods (should be only on worker node)
kubectl get pods -n openebs -o wide

# Check storage classes
kubectl get storageclass

# Check nodes with storage labels
kubectl get nodes --show-labels | grep openebs
```

### Test Storage Configuration

**Create Test PVC:**

```yaml
# test-pvc.yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: test-pvc
spec:
  storageClassName: openebs-hostpath
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 5Gi
```

**Test Pod:**

```yaml
# test-pod.yaml
apiVersion: v1
kind: Pod
metadata:
  name: test-storage-pod
spec:
  containers:
  - name: test-container
    image: busybox
    command: ["/bin/sh"]
    args: ["-c", "while true; do echo $(date) >> /mnt/store/data.txt; sleep 5; done"]
    volumeMounts:
    - name: storage-volume
      mountPath: /mnt/store
  volumes:
  - name: storage-volume
    persistentVolumeClaim:
      claimName: test-pvc
```
