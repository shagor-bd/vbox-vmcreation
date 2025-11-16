#!/bin/bash

echo "=== VirtualBox VM Status ==="
echo ""

# All VMs
echo "All Registered VMs:"
VBoxManage list vms
echo ""

# Running VMs
echo "Currently Running VMs:"
VBoxManage list runningvms
echo ""

# Detailed status
echo "Detailed VM Status:"
VBoxManage list vms | while read line; do
    vm_name=$(echo "$line" | cut -d'"' -f2)
    if VBoxManage list runningvms | grep -q "$vm_name"; then
        echo "🟢 RUNNING: $vm_name"
    else
        echo "🔴 STOPPED: $vm_name"
    fi
done
