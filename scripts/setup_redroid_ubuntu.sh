#!/bin/bash
# Setup script for Redroid compatibility on Ubuntu 22.04 (Armbian)
# This script configures the system to run Redroid containers

set -e

echo "=== Redroid Setup for Ubuntu 22.04 (Armbian) ==="
echo

# Check if running as root
if [ "$EUID" -ne 0 ]; then 
    echo "Please run as root (use sudo)"
    exit 1
fi

# Function to check if module exists
check_module() {
    local module=$1
    if modinfo "$module" &>/dev/null; then
        return 0
    else
        return 1
    fi
}

# 1. Configure cgroup v1 (required for Android)
echo "1. Configuring cgroup v1..."
if [ -f /boot/armbianEnv.txt ]; then
    # Check if already configured
    if ! grep -q "systemd.unified_cgroup_hierarchy=0" /boot/armbianEnv.txt; then
        # Backup the original file
        cp /boot/armbianEnv.txt /boot/armbianEnv.txt.backup
        
        # Add or update extraargs
        if grep -q "^extraargs=" /boot/armbianEnv.txt; then
            # Append to existing extraargs
            sed -i 's/^extraargs=\(.*\)/extraargs=\1 systemd.unified_cgroup_hierarchy=0/' /boot/armbianEnv.txt
        else
            # Add new extraargs line
            echo "extraargs=systemd.unified_cgroup_hierarchy=0" >> /boot/armbianEnv.txt
        fi
        echo "   Added cgroup v1 configuration to /boot/armbianEnv.txt"
        echo "   A reboot will be required for this change to take effect"
    else
        echo "   cgroup v1 already configured"
    fi
else
    echo "   WARNING: /boot/armbianEnv.txt not found. You may need to add the following"
    echo "   to your bootloader configuration:"
    echo "   systemd.unified_cgroup_hierarchy=0"
fi

# 2. Load Android kernel modules
echo
echo "2. Loading Android kernel modules..."

# Try to load binder module
if check_module binder_linux; then
    echo "   Loading binder_linux module..."
    modprobe binder_linux devices="binder,hwbinder,vndbinder" || true
    
    # Make it persistent
    echo 'binder_linux' >> /etc/modules-load.d/redroid.conf
    echo 'options binder_linux devices="binder,hwbinder,vndbinder"' > /etc/modprobe.d/redroid-binder.conf
else
    echo "   WARNING: binder_linux module not found in kernel"
    echo "   You may need to recompile kernel with CONFIG_ANDROID_BINDER_IPC=m"
fi

# Try to load ashmem module (may not exist in newer kernels)
if check_module ashmem_linux; then
    echo "   Loading ashmem_linux module..."
    modprobe ashmem_linux || true
    echo 'ashmem_linux' >> /etc/modules-load.d/redroid.conf
else
    echo "   INFO: ashmem_linux module not found (normal for newer kernels)"
    echo "   Redroid will use memfd instead"
fi

# 3. Install udev rules for binder devices
echo
echo "3. Installing udev rules for binder devices..."
if [ -f scripts/99-android-binder.rules ]; then
    cp scripts/99-android-binder.rules /etc/udev/rules.d/
    echo "   Installed udev rules to /etc/udev/rules.d/"
    
    # Create android group
    groupadd -r android 2>/dev/null || true
    echo "   Created android group"
    
    # Reload udev rules
    udevadm control --reload-rules
    udevadm trigger
    echo "   Reloaded udev rules"
else
    echo "   WARNING: udev rules file not found"
fi

# Create binder devices if they don't exist
echo "   Creating binder devices if needed..."
for dev in binder hwbinder vndbinder; do
    if [ ! -e "/dev/$dev" ]; then
        echo "   Creating /dev/$dev"
        mknod /dev/$dev c 511 0
        chmod 666 /dev/$dev
    else
        echo "   /dev/$dev already exists"
    fi
done

# 4. Install Docker if not present
echo
echo "4. Checking Docker installation..."
if ! command -v docker &> /dev/null; then
    echo "   Docker not found. Installing Docker..."
    curl -fsSL https://get.docker.com | sh
    systemctl enable docker
    systemctl start docker
else
    echo "   Docker is already installed"
fi

# 5. Set up permissions
echo
echo "5. Setting up permissions..."
# Ensure docker group exists
groupadd -f docker

# Add current user to docker group if not root
if [ -n "$SUDO_USER" ]; then
    usermod -aG docker "$SUDO_USER"
    echo "   Added $SUDO_USER to docker group"
fi

# 6. Verify kernel configuration
echo
echo "6. Verifying kernel configuration..."
echo "   Checking key kernel features:"

check_kernel_config() {
    local config=$1
    if zcat /proc/config.gz 2>/dev/null | grep -q "^${config}=y" || 
       grep -q "^${config}=y" /boot/config-$(uname -r) 2>/dev/null; then
        echo "   ✓ $config is enabled"
        return 0
    else
        echo "   ✗ $config is not enabled"
        return 1
    fi
}

# Check important configs
configs_ok=true
check_kernel_config "CONFIG_ANDROID_BINDER_IPC" || configs_ok=false
check_kernel_config "CONFIG_MEMCG" || configs_ok=false
check_kernel_config "CONFIG_PSI" || configs_ok=false
check_kernel_config "CONFIG_BPF" || configs_ok=false

if [ "$configs_ok" = false ]; then
    echo
    echo "   WARNING: Some kernel features are missing."
    echo "   You may need to recompile the kernel with the provided configuration."
    echo "   Use: arch/arm64/configs/rockchip_ubuntu_redroid_defconfig"
fi

# 7. Create test script
echo
echo "7. Creating Redroid test script..."
cat > /usr/local/bin/test-redroid.sh << 'EOF'
#!/bin/bash
# Test Redroid installation

echo "Starting Redroid test container..."
echo "This will download and run Redroid 11"
echo

# Stop any existing redroid container
docker stop redroid-test 2>/dev/null || true
docker rm redroid-test 2>/dev/null || true

# Run Redroid
docker run -itd \
    --name redroid-test \
    --privileged \
    -v ~/redroid-data:/data \
    -p 5555:5555 \
    redroid/redroid:11.0.0-latest

echo
echo "Redroid container started!"
echo "Wait a few moments for it to boot, then connect with:"
echo "  adb connect localhost:5555"
echo
echo "To stop the container:"
echo "  docker stop redroid-test"
echo
echo "To view logs:"
echo "  docker logs redroid-test"
EOF

chmod +x /usr/local/bin/test-redroid.sh

echo
echo "=== Setup Complete ==="
echo
echo "Next steps:"
echo "1. REBOOT your system to apply cgroup v1 settings"
echo "2. After reboot, run: sudo /usr/local/bin/test-redroid.sh"
echo "3. Connect with ADB: adb connect localhost:5555"
echo
echo "If you encounter issues:"
echo "- Check kernel logs: dmesg | grep -E 'binder|android'"
echo "- Check Docker logs: docker logs redroid-test"
echo "- Ensure your kernel was compiled with the provided defconfig"
echo
echo "For kernel compilation, use:"
echo "  make rockchip_ubuntu_redroid_defconfig"
echo "  make -j$(nproc)"
echo