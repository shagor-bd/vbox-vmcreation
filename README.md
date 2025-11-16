# VirtualBox VM Automation with Cloud-Init

A powerful Bash script to automatically create and configure multiple VirtualBox virtual machines using Ubuntu cloud images with cloud-init.

## 🚀 Features

- **Automated VM Creation**: Bulk create VMs from CSV configuration
- **Cloud-Init Integration**: Automated initial setup and configuration
- **Customizable Specifications**: Define CPU, memory, and disk per VM
- **Dual Networking**: NAT for internet access + Host-only for static IPs
- **SSH Auto-Configuration**: Automatic key injection and port forwarding
- **Root Partition Resizing**: Automatic disk expansion to 12GB
- **Static IP Management**: Assign specific IP addresses via CSV

## 📋 Prerequisites

- VirtualBox 6.0+
- `qemu-img` and `cloud-localds` utilities
- Ubuntu cloud image (noble-server-cloudimg-amd64.img)
- SSH keys configured

## 🛠️ Usage

### 1. Create CSV Configuration

Create `vms.csv` with your VM specifications:

```csv
vm_name,host_name,cpu_count,memory_gb,ip_address
web-server,web1,2,4,172.16.16.10
db-server,db1,4,8,172.16.16.11
app-server,app1,2,2,172.16.16.12
```

### 2. Run the Script

```bash
./create-vms-from-csv.sh
```

### 3. Access Your VMs

```bash
# Via NAT with port forwarding
ssh ubuntu@127.0.0.1 -p 2201

# Direct via host-only network
ssh ubuntu@172.16.16.10
```

## 📁 Project Structure

```plaintext
vbox-auto/
├── create-vms-from-csv.sh    # Main automation script
├── vms.csv                   # VM configuration template
├── cloudinit/               # Cloud-init files
│   ├── user-data            # Cloud-config template
│   └── meta-data            # Instance metadata
└── base/                    # Base VM images
    └── ubuntu-base.vdi      # Converted base image
```

## ⚙️ Configuration

The script supports:

- **Custom VM specifications** via CSV
- **Flexible networking** (NAT + Host-only)
- **Automatic package installation**
- **Custom cloud-init configurations**
- **Disk resizing** (12GB default)

## 🎯 Use Cases

- **Development Environments**: Quick VM provisioning for testing
- **Homelabs**: Manage multiple services in isolated VMs
- **Education**: Classroom environments with identical setups
- **CI/CD**: Automated testing environments

## 🔧 Customization

Modify the script to:
- Use different base images
- Change network configurations
- Add additional software packages
- Modify storage settings
- Implement custom cloud-init modules

## 📝 License

MIT License - feel free to use and modify for your projects.

## 🤝 Contributing

Contributions welcome! Please feel free to submit pull requests or open issues for bugs and feature requests.

---

## Additional README.md Content:

You can also create a detailed `README.md` file with these sections:

## Quick Start

1. **Clone the repository**

   ```bash
   git clone https://github.com/yourusername/vbox-vm-automation.git
   cd vbox-vm-automation
   ```

2. **Prepare your environment**

   ```bash
   # Install required packages (Ubuntu/Debian)
   sudo apt update
   sudo apt install virtualbox virtualbox-ext-pack qemu-utils cloud-image-utils
   ```

3. **Configure your VMs**

   ```bash
   # Edit the CSV file with your VM specifications
   cp vms.example.csv vms.csv
   nano vms.csv
   ```

4. **Run the automation**

   ```bash
   chmod +x create-vms-from-csv.sh
   ./create-vms-from-csv.sh
   ```

## CSV Format

| Column | Description | Example |
|--------|-------------|---------|
| `vm_name` | VirtualBox VM name | `web-server` |
| `host_name` | Internal hostname | `web1` |
| `cpu_count` | Number of CPUs | `2` |
| `memory_gb` | RAM in GB | `4` |
| `ip_address` | Static IP address | `172.16.16.10` |

## Network Configuration

- **Adapter 1**: NAT with SSH port forwarding (ports 2200+)
- **Adapter 2**: Host-only network with static IPs
- **Automatic DNS**: Google DNS (8.8.8.8, 1.1.1.1)

## Troubleshooting

### Common Issues

1. **VM won't start**: Check VirtualBox installation and VT-x/AMD-v enablement
2. **Network issues**: Verify host-only network configuration
3. **Cloud-init failures**: Check `/var/log/cloud-init.log` in the VM

### Debug Mode

Run with debug output:

```bash
bash -x create-vms-from-csv.sh
```

## Related Projects

- [cloud-init documentation](https://cloud-init.io/)
- [VirtualBox manual](https://www.virtualbox.org/wiki/Manual)
- [Ubuntu cloud images](https://cloud-images.ubuntu.com/)

```text
## Recommended GitHub Topics:

Add these topics to your repository for better discoverability:
```

virtualbox automation cloud-init bash-script vm-management devops homelab infrastructure-as-code ubuntu virtualization

```text
This description clearly communicates the purpose, features, and usage of your script, making it easy for others to understand and use your project!
```