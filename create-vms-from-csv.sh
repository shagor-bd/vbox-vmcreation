#!/bin/bash
set -e

# -------------------------------------------------------------------
# CONFIGURATION
# -------------------------------------------------------------------
CSV_FILE="/home/shagorbd/cloudinit/vms.csv"  # Path to your CSV file
LOCAL_CLOUD_IMG="$HOME/cloudinit/noble-server-cloudimg-amd64.img"
WORKDIR="$HOME/vbox-auto"
BASE_IMG="$WORKDIR/base/ubuntu-base.vdi"
BASE_IMG_RESIZED="$WORKDIR/base/ubuntu-base-12gb.vdi"

HOSTONLY_IFACE="vboxnet5"
HOSTONLY_IP="172.16.16.1"
HOSTONLY_NETMASK="255.255.255.0"

# Starting SSH port for NAT forwarding
START_SSH_PORT=2200

# -------------------------------------------------------------------
# VALIDATE CSV FILE
# -------------------------------------------------------------------
if [ ! -f "$CSV_FILE" ]; then
    echo "[-] Error: CSV file '$CSV_FILE' not found!"
    exit 1
fi

# Check if CSV has the expected header
HEADER=$(head -1 "$CSV_FILE")
EXPECTED_HEADER="vm_name,host_name,cpu_count,memory_gb,ip_address"
if [ "$HEADER" != "$EXPECTED_HEADER" ]; then
    echo "[-] Error: CSV header mismatch!"
    echo "    Expected: $EXPECTED_HEADER"
    echo "    Found:    $HEADER"
    exit 1
fi

# -------------------------------------------------------------------
# CREATE WORKDIR
# -------------------------------------------------------------------
mkdir -p "$WORKDIR/base"
mkdir -p "$WORKDIR/cloudinit"

cd "$WORKDIR"

# -------------------------------------------------------------------
# CHECK / CREATE HOST-ONLY NETWORK
# -------------------------------------------------------------------
echo "[+] Ensuring host-only interface $HOSTONLY_IFACE exists..."

if ! VBoxManage list hostonlyifs | grep -q "$HOSTONLY_IFACE"; then
    echo "[+] Creating $HOSTONLY_IFACE..."
    VBoxManage hostonlyif create
fi

echo "[+] Configuring $HOSTONLY_IFACE..."
VBoxManage hostonlyif ipconfig "$HOSTONLY_IFACE" --ip "$HOSTONLY_IP" --netmask "$HOSTONLY_NETMASK"

# -------------------------------------------------------------------
# DOWNLOAD + CONVERT + RESIZE UBUNTU CLOUD IMAGE IF NOT EXIST
# -------------------------------------------------------------------
if [ ! -f "$BASE_IMG_RESIZED" ]; then
    echo "[+] Using local Ubuntu cloud image: $LOCAL_CLOUD_IMG"
    
    # First convert to VDI if base doesn't exist
    if [ ! -f "$BASE_IMG" ]; then
        qemu-img convert -O vdi "$LOCAL_CLOUD_IMG" "$BASE_IMG"
        echo "[+] Base VDI created at: $BASE_IMG"
    fi
    
    # Resize the base image to 12GB
    echo "[+] Resizing base image to 12GB..."
    VBoxManage clonemedium disk "$BASE_IMG" "$BASE_IMG_RESIZED" --format VDI
    VBoxManage modifymedium disk "$BASE_IMG_RESIZED" --resize 12288  # 12GB in MB
    
    echo "[+] Resized base VDI (12GB) created at: $BASE_IMG_RESIZED"
fi

# -------------------------------------------------------------------
# READ CSV AND CREATE VMS
# -------------------------------------------------------------------
LINE_NUMBER=0
SSH_PORT=$START_SSH_PORT

# Read CSV file line by line (skip header)
tail -n +2 "$CSV_FILE" | while IFS=',' read -r VM_NAME HOST_NAME CPU_COUNT MEMORY_GB IP_ADDRESS; do
    # Remove carriage returns and trim whitespace
    VM_NAME=$(echo "$VM_NAME" | tr -d '\r' | xargs)
    HOST_NAME=$(echo "$HOST_NAME" | tr -d '\r' | xargs)
    CPU_COUNT=$(echo "$CPU_COUNT" | tr -d '\r' | xargs)
    MEMORY_GB=$(echo "$MEMORY_GB" | tr -d '\r' | xargs)
    IP_ADDRESS=$(echo "$IP_ADDRESS" | tr -d '\r' | xargs)
    
    LINE_NUMBER=$((LINE_NUMBER + 1))
    SSH_PORT=$((START_SSH_PORT + LINE_NUMBER))

    # Validate required fields
    if [ -z "$VM_NAME" ] || [ -z "$HOST_NAME" ] || [ -z "$CPU_COUNT" ] || [ -z "$MEMORY_GB" ] || [ -z "$IP_ADDRESS" ]; then
        echo "[-] Error: Missing values in line $LINE_NUMBER. Skipping..."
        continue
    fi

    # Convert memory from GB to MB
    MEMORY_MB=$((MEMORY_GB * 1024))

    echo ""
    echo "--------------------------------------------------------------"
    echo "[+] Creating VM from CSV data:"
    echo "    VM Name:    $VM_NAME"
    echo "    Hostname:   $HOST_NAME"
    echo "    CPUs:       $CPU_COUNT"
    echo "    Memory:     ${MEMORY_GB}GB (${MEMORY_MB}MB)"
    echo "    IP Address: $IP_ADDRESS"
    echo "    SSH Port:   $SSH_PORT"
    echo "--------------------------------------------------------------"

    # Create VM-specific cloud-init directory
    VM_CLOUDINIT_DIR="$WORKDIR/cloudinit/${VM_NAME}"
    mkdir -p "$VM_CLOUDINIT_DIR"

    # Create cloud-init user-data with STATIC IP configuration
    cat > "$VM_CLOUDINIT_DIR/user-data" <<EOF
#cloud-config
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $(cat ~/.ssh/id_rsa.pub)

package_update: true
package_upgrade: true

# Write network configuration with STATIC IP
write_files:
  - path: /etc/netplan/99-static-ip.yaml
    content: |
      network:
        version: 2
        ethernets:
          enp0s3:
            dhcp4: true
            optional: true
          enp0s8:
            addresses:
              - ${IP_ADDRESS}/24
            nameservers:
              addresses: [8.8.8.8, 1.1.1.1]
            optional: true

packages:
  - net-tools
  - bind9-utils
  - curl
  - wget
  - git
  - cloud-guest-utils

runcmd:
  # Blacklist problematic vmwgfx driver
  - echo "blacklist vmwgfx" >> /etc/modprobe.d/blacklist-vmwgfx.conf
  - update-initramfs -u
  
  # Apply network configuration
  - echo "Applying static IP configuration..."
  - netplan generate
  - netplan apply
  - systemctl enable systemd-networkd
  - systemctl restart systemd-networkd
  
  # Resize root partition to use all available space
  - echo "Resizing root partition to use all 12GB..."
  - growpart /dev/sda 2
  - pvresize /dev/sda2
  - lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
  - resize2fs /dev/ubuntu-vg/ubuntu-lv
  
  # Verify disk space
  - echo "Disk space after resize:"
  - df -h /
  
  - echo "Cloud-init completed on \$(date)" > /home/ubuntu/cloud-init.log
  - echo "Hostname: $HOST_NAME" >> /home/ubuntu/cloud-init.log
  - echo "Static IP: $IP_ADDRESS" >> /home/ubuntu/cloud-init.log
  - echo "CPUs: $CPU_COUNT" >> /home/ubuntu/cloud-init.log
  - echo "Memory: ${MEMORY_GB}GB" >> /home/ubuntu/cloud-init.log
  - chown ubuntu:ubuntu /home/ubuntu/cloud-init.log

power_state:
  mode: reboot
  timeout: 300
  condition: True
EOF

    # Create meta-data with instance-specific info
    cat > "$VM_CLOUDINIT_DIR/meta-data" <<EOF
instance-id: ${VM_NAME}
local-hostname: ${HOST_NAME}
EOF

    echo "[+] Generating seed.iso for ${VM_NAME}..."
    cloud-localds "$VM_CLOUDINIT_DIR/seed.iso" \
        "$VM_CLOUDINIT_DIR/user-data" \
        "$VM_CLOUDINIT_DIR/meta-data"

    # Clone from RESIZED base disk
    VBoxManage clonemedium disk "$BASE_IMG_RESIZED" "$WORKDIR/${VM_NAME}.vdi" --format VDI

    # Create VM
    VBoxManage createvm --name "$VM_NAME" --register \
        --ostype "Ubuntu_64"

    # Hardware settings
    VBoxManage modifyvm "$VM_NAME" \
        --memory "$MEMORY_MB" \
        --cpus "$CPU_COUNT" \
        --graphicscontroller vboxsvga \
        --accelerate3d off

    # Adapter 1: NAT
    VBoxManage modifyvm "$VM_NAME" \
        --nic1 nat \
        --nictype1 82540EM \
        --cableconnected1 on

    # SSH port forwarding for NAT adapter
    VBoxManage modifyvm "$VM_NAME" --natpf1 "ssh,tcp,,${SSH_PORT},,22"

    # Adapter 2: Host-only (vboxnet5) with static IP
    VBoxManage modifyvm "$VM_NAME" \
        --nic2 hostonly \
        --hostonlyadapter2 "$HOSTONLY_IFACE" \
        --nictype2 82540EM \
        --cableconnected2 on

    # Storage
    VBoxManage storagectl "$VM_NAME" \
        --name "SATA" --add sata --controller IntelAhci

    VBoxManage storageattach "$VM_NAME" \
        --storagectl "SATA" --port 0 --device 0 \
        --type hdd --medium "$WORKDIR/${VM_NAME}.vdi"

    VBoxManage storageattach "$VM_NAME" \
        --storagectl "SATA" --port 1 --device 0 \
        --type dvddrive --medium "$VM_CLOUDINIT_DIR/seed.iso"

    # Start VM headless
    VBoxManage startvm "$VM_NAME" --type headless

    echo "[+] $VM_NAME created and started!"
    echo "    Hostname:    $HOST_NAME"
    echo "    SSH via NAT: ssh ubuntu@127.0.0.1 -p ${SSH_PORT}"
    echo "    Static IP:   $IP_ADDRESS"
    echo "    Direct SSH:  ssh ubuntu@$IP_ADDRESS"
    echo "    CPUs:        $CPU_COUNT"
    echo "    Memory:      ${MEMORY_GB}GB"
    echo "    Disk size:   12GB"

    # Wait a bit before creating next VM
    sleep 10
done

echo ""
echo "[✔] All VMs from CSV created successfully!"
