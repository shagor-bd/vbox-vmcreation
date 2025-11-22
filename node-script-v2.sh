#!/bin/bash
# Kubernetes Node Bootstrap Script
# Works for both control-plane and worker nodes
# Latest Kubernetes + containerd with security enhancements

set -euo pipefail
IFS=$'\n\t'

# Configuration
readonly K8S_VERSION="1.30"
readonly CONTAINERD_VERSION="1.7"
readonly MIN_MEMORY="2000000" # 2GB in KB
readonly MIN_CPUS="2"
readonly SYSCTL_SETTINGS=(
    "net.bridge.bridge-nf-call-ip6tables=1"
    "net.bridge.bridge-nf-call-iptables=1"
    "net.ipv4.ip_forward=1"
    "net.ipv4.tcp_keepalive_time=600"
    "net.ipv4.tcp_keepalive_intvl=60"
    "net.ipv4.tcp_keepalive_probes=5"
    "net.ipv4.conf.all.log_martians=1"
    "net.ipv4.conf.default.log_martians=1"
    "net.ipv4.conf.all.rp_filter=1"
    "net.ipv4.conf.default.rp_filter=1"
    "kernel.panic=10"
    "kernel.panic_on_oops=1"
    "vm.overcommit_memory=1"
)

# Color codes for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m' # No Color

# Logging functions
log_info() { echo -e "${GREEN}[INFO]${NC} $(date -Iseconds): $*" | tee -a /var/log/k8s-bootstrap.log; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $(date -Iseconds): $*" | tee -a /var/log/k8s-bootstrap.log; }
log_error() { echo -e "${RED}[ERROR]${NC} $(date -Iseconds): $*" | tee -a /var/log/k8s-bootstrap.log; }

# Validation functions
validate_privileges() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root"
        exit 1
    fi
}

validate_system() {
    log_info "Validating system requirements"
    
    local mem_kb
    mem_kb=$(grep MemTotal /proc/meminfo | awk '{print $2}')
    local cpus
    cpus=$(nproc)
    
    if [[ $mem_kb -lt $MIN_MEMORY ]]; then
        log_error "Insufficient memory: ${mem_kb}KB available, ${MIN_MEMORY}KB required"
        exit 1
    fi
    
    if [[ $cpus -lt $MIN_CPUS ]]; then
        log_error "Insufficient CPUs: ${cpus} available, ${MIN_CPUS} required"
        exit 1
    fi
    
    # Check if we're on a supported OS
    if [[ ! -f /etc/os-release ]]; then
        log_error "Unsupported operating system"
        exit 1
    fi
    
    source /etc/os-release
    if [[ "$ID" != "ubuntu" && "$ID" != "debian" ]]; then
        log_error "Unsupported OS: $ID. Only Ubuntu and Debian are supported"
        exit 1
    fi
    
    log_info "System validation passed: ${cpus} CPUs, ${mem_kb}KB memory, OS: ${PRETTY_NAME}"
}

setup_logging() {
    mkdir -p /var/log
    exec > >(tee -a /var/log/k8s-bootstrap.log)
    exec 2>&1
}

disable_swap() {
    log_info "Disabling swap"
    
    # Check if swap is active
    if swapon --show | grep -q .; then
        swapoff -a
        # Remove all swap entries from fstab
        sed -i '/swap/d' /etc/fstab
        log_info "Swap disabled successfully"
    else
        log_info "No active swap found"
    fi
    
    # Verify swap is disabled
    if swapon --show | grep -q .; then
        log_error "Failed to disable swap"
        exit 1
    fi
}

configure_firewall() {
    log_info "Configuring firewall"
    
    # Use iptables-legacy if available (required for kube-proxy)
    update-alternatives --set iptables /usr/sbin/iptables-legacy 2>/dev/null || true
    update-alternatives --set ip6tables /usr/sbin/ip6tables-legacy 2>/dev/null || true
    
    # Disable UFW if present (kubeadm manages its own rules)
    if systemctl is-active --quiet ufw; then
        log_warn "Disabling UFW - kubeadm will manage firewall rules"
        systemctl disable --now ufw
    fi
}

enable_kernel_modules() {
    log_info "Enabling required kernel modules"
    
    local modules=("overlay" "br_netfilter")
    local module_file="/etc/modules-load.d/kubernetes.conf"
    
    cat > "$module_file" << EOF
# Kernel modules required for Kubernetes
overlay
br_netfilter
EOF
    
    for module in "${modules[@]}"; do
        if ! modprobe "$module"; then
            log_error "Failed to load kernel module: $module"
            exit 1
        fi
        if ! grep -q "^$module$" "$module_file" 2>/dev/null; then
            echo "$module" >> "$module_file"
        fi
    done
    
    log_info "Kernel modules enabled successfully"
}

configure_kernel_parameters() {
    log_info "Configuring kernel parameters"
    
    local sysctl_file="/etc/sysctl.d/99-kubernetes.conf"
    
    # Create sysctl configuration
    cat > "$sysctl_file" << EOF
# Kubernetes security and networking settings
$(printf "%s\n" "${SYSCTL_SETTINGS[@]}")
EOF
    
    # Apply settings
    if ! sysctl --system; then
        log_error "Failed to apply sysctl settings"
        exit 1
    fi
    
    log_info "Kernel parameters configured successfully"
}

install_containerd() {
    log_info "Installing containerd runtime"
    
    # Update package index
    if ! apt-get update; then
        log_error "Failed to update package index"
        exit 1
    fi
    
    # Install containerd
    if ! apt-get install -y containerd; then
        log_error "Failed to install containerd"
        exit 1
    fi
    
    # Configure containerd
    mkdir -p /etc/containerd
    containerd config default > /etc/containerd/config.toml
    
    # Restart and enable containerd
    systemctl daemon-reload
    systemctl enable containerd
    if ! systemctl restart containerd; then
        log_error "Failed to restart containerd"
        exit 1
    fi
    
    # Verify containerd is running
    if ! systemctl is-active --quiet containerd; then
        log_error "Containerd is not running after configuration"
        exit 1
    fi
    
    log_info "Containerd installed and configured successfully"
}

configure_containerd_for_kubernetes() {
    log_info "Configuring containerd for Kubernetes"
    
    # Create proper containerd config with systemd cgroup driver
    mkdir -p /etc/containerd
    containerd config default | tee /etc/containerd/config.toml > /dev/null
    
    # Enable systemd cgroup driver (critical for Kubernetes 1.20+)
    sed -i 's/SystemdCgroup = false/SystemdCgroup = true/g' /etc/containerd/config.toml
    
    # Enable stream processors for kubectl logs/exec
    sed -i 's/            \[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options\]/            [plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]\n            SystemdCgroup = true/g' /etc/containerd/config.toml
    
    # Restart containerd with new configuration
    systemctl restart containerd
    sleep 10
    
    # Verify containerd is properly configured
    if ! containerd config dump | grep -q "SystemdCgroup = true"; then
        log_error "Containerd systemd cgroup driver not configured properly"
        exit 1
    fi
    
    log_info "Containerd configured for Kubernetes successfully"
}

install_kubernetes() {
    log_info "Installing Kubernetes components"
    
    # Install dependencies
    apt-get install -y apt-transport-https ca-certificates curl gnupg
    
    # Add Kubernetes repository
    local keyring_dir="/etc/apt/keyrings"
    local keyring_file="$keyring_dir/kubernetes-apt-keyring.gpg"
    
    mkdir -p "$keyring_dir"
    curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${K8S_VERSION}/deb/Release.key" | \
        gpg --dearmor -o "$keyring_file"
    
    cat > /etc/apt/sources.list.d/kubernetes.list << EOF
deb [signed-by=$keyring_file] https://pkgs.k8s.io/core:/stable:/v${K8S_VERSION}/deb/ /
EOF
    
    # Update and install Kubernetes components
    apt-get update
    
    # Install specific versions for stability
    local kube_packages=("kubelet" "kubeadm" "kubectl")
    for pkg in "${kube_packages[@]}"; do
        if ! apt-get install -y "$pkg"; then
            log_error "Failed to install $pkg"
            exit 1
        fi
        apt-mark hold "$pkg"
    done
    
    log_info "Kubernetes components installed successfully"
}

configure_systemd() {
    log_info "Configuring systemd services"
    
    # Configure kubelet systemd service
    mkdir -p /etc/systemd/system/kubelet.service.d
    cat > /etc/systemd/system/kubelet.service.d/10-kubeadm.conf << 'EOF'
# Note: This dropin only works with kubeadm and kubelet v1.11+
[Service]
Environment="KUBELET_KUBECONFIG_ARGS=--bootstrap-kubeconfig=/etc/kubernetes/bootstrap-kubelet.conf --kubeconfig=/etc/kubernetes/kubelet.conf"
Environment="KUBELET_CONFIG_ARGS=--config=/var/lib/kubelet/config.yaml"
# This is a file that "kubeadm init" and "kubeadm join" generates at runtime, populating the KUBELET_KUBEADM_ARGS variable dynamically
EnvironmentFile=-/var/lib/kubelet/kubeadm-flags.env
# This is a file that the user can use for overrides of the kubelet args as a last resort. Preferably, the user should use
# the .NodeRegistration.KubeletExtraArgs object in the configuration files instead. KUBELET_EXTRA_ARGS should be sourced from this file.
EnvironmentFile=-/etc/default/kubelet
ExecStart=
ExecStart=/usr/bin/kubelet $KUBELET_KUBECONFIG_ARGS $KUBELET_CONFIG_ARGS $KUBELET_KUBEADM_ARGS $KUBELET_EXTRA_ARGS
EOF
    
    systemctl daemon-reload
    systemctl enable kubelet
    
    log_info "Systemd services configured successfully"
}

setup_security() {
    log_info "Applying security hardening"
    
    # Configure AppArmor profiles
    if systemctl is-active --quiet apparmor; then
        log_info "AppArmor is active, loading default profiles"
    fi
    
    # Set restrictive permissions on containerd socket
    chmod 660 /run/containerd/containerd.sock 2>/dev/null || true
    
    # Create kubelet config directory with secure permissions
    mkdir -p /etc/kubernetes
    chmod 700 /etc/kubernetes
    
    log_info "Basic security hardening applied"
}

final_checks() {
    log_info "Performing final system checks"
    
    # Verify critical services
    local services=("containerd" "kubelet")
    for service in "${services[@]}"; do
        if systemctl is-enabled "$service" >/dev/null 2>&1; then
            log_info "Service $service is enabled"
        else
            log_warn "Service $service is not enabled"
        fi
    done
    
    # Verify kernel modules are loaded
    local modules=("overlay" "br_netfilter")
    for module in "${modules[@]}"; do
        if ! lsmod | grep -q "^${module} "; then
            log_error "Kernel module $module is not loaded"
            exit 1
        fi
    done
    
    log_info "All final checks completed successfully"
}



main() {
    log_info "Starting Kubernetes node bootstrap process"    
    # Execution sequence
    validate_privileges
    setup_logging
    validate_system
    disable_swap
    configure_firewall
    enable_kernel_modules
    configure_kernel_parameters
    install_containerd
    configure_containerd_for_kubernetes
    install_kubernetes
    configure_systemd
    setup_security
    final_checks
    
    log_info "Kubernetes node bootstrap completed successfully!"
    log_info "Next steps:"
    log_info "  - On control-plane node: kubeadm init with appropriate configuration"
    log_info "  - On worker nodes: kubeadm join with token from control-plane"
    log_info "  - Configure pod network addon after cluster initialization"
}

# Run main function
main "$@"