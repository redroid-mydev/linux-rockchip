# Redroid Compatibility for Ubuntu 22.04 (Armbian)

This guide helps you configure your RK3588 system running Ubuntu 22.04 (Armbian) to support Redroid (Android in container).

## Background

Recent kernel commits for Redroid compatibility may have issues with Ubuntu systems. This is because:

1. **Binder driver configuration**: While the kernel includes Android binder support, it may not be properly configured as a module
2. **Cgroup v2 vs v1**: Ubuntu 22.04 uses cgroup v2 by default, but Android requires cgroup v1
3. **Missing kernel features**: Some kernel features required by Android may not be enabled in standard Ubuntu configurations

## Quick Setup

For most users, run the automated setup script:

```bash
sudo ./scripts/setup_redroid_ubuntu.sh
```

This script will:
- Configure cgroup v1
- Load necessary kernel modules
- Create binder devices
- Install Docker (if needed)
- Create a test script

After running the script, **reboot your system** and then test with:

```bash
sudo /usr/local/bin/test-redroid.sh
```

## Manual Kernel Compilation

If the automated setup reports missing kernel features, you'll need to compile a new kernel:

### 1. Use the provided kernel configuration

```bash
# Clean any existing config
make mrproper

# Use the Redroid-compatible configuration
make rockchip_ubuntu_redroid_defconfig

# Optional: Customize further
make menuconfig
```

### 2. Compile the kernel

```bash
# Compile with all CPU cores
make -j$(nproc)

# Install modules
sudo make modules_install

# Install kernel
sudo make install
```

### 3. Update bootloader

For Armbian:
```bash
# Copy kernel to /boot
sudo cp arch/arm64/boot/Image /boot/vmlinuz-redroid

# Update boot configuration
# Edit /boot/armbianEnv.txt and ensure it includes:
# extraargs=systemd.unified_cgroup_hierarchy=0
```

## Key Configuration Options

The custom kernel configuration (`rockchip_ubuntu_redroid_defconfig`) includes:

### Android-specific:
- `CONFIG_ANDROID_BINDER_IPC=y` - Android Binder IPC
- `CONFIG_ANDROID_BINDERFS=y` - Binderfs filesystem
- `CONFIG_PSI=y` - Pressure Stall Information

### Memory and Cgroups:
- `CONFIG_MEMCG=y` - Memory cgroup
- `CONFIG_CGROUP_FREEZER=y` - Freezer cgroup
- `CONFIG_TMPFS=y` - Tmpfs support

### Security and Namespaces:
- All namespace types enabled
- BPF support
- Security infrastructure

## Troubleshooting

### 1. Binder devices not found

If `/dev/binder` doesn't exist after reboot:

```bash
# Check if module is loaded
lsmod | grep binder

# Load manually
sudo modprobe binder_linux devices="binder,hwbinder,vndbinder"

# Create devices manually
sudo mknod /dev/binder c 511 0
sudo chmod 666 /dev/binder
```

### 2. Cgroup v1 not active

Verify with:
```bash
mount | grep cgroup
```

If you see `cgroup2`, add to `/boot/armbianEnv.txt`:
```
extraargs=systemd.unified_cgroup_hierarchy=0
```

Then reboot.

### 3. Container fails to start

Check logs:
```bash
docker logs redroid-test
dmesg | grep -E 'binder|android'
```

Common issues:
- Missing kernel features (recompile with provided config)
- SELinux conflicts (set to permissive mode)
- Insufficient permissions (run with --privileged)

## Testing Redroid

Once everything is set up:

```bash
# Start Redroid
docker run -itd \
    --name redroid \
    --privileged \
    -v ~/redroid-data:/data \
    -p 5555:5555 \
    redroid/redroid:11.0.0-latest

# Connect with ADB
adb connect localhost:5555
adb shell

# Install apps
adb install your-app.apk
```

## Files Created

- `arch/arm64/configs/ubuntu_redroid_compat.config` - Kernel config fragment
- `arch/arm64/configs/rockchip_ubuntu_redroid_defconfig` - Complete kernel config
- `scripts/setup_redroid_ubuntu.sh` - Automated setup script
- `/usr/local/bin/test-redroid.sh` - Test script (created by setup)

## References

- [Redroid Project](https://github.com/remote-android/redroid)
- [Issue #42](https://github.com/CNflysky/redroid-rk3588/issues/42)
- [Armbian Documentation](https://docs.armbian.com/)

## Notes for Developers

The main compatibility issues between Redroid-optimized kernels and Ubuntu are:

1. **Module vs Built-in**: Ubuntu may expect binder as a module, while Android builds often compile it built-in
2. **Device node creation**: Ubuntu's udev rules may not create Android-specific device nodes
3. **Cgroup hierarchy**: The systemd in Ubuntu 22.04 defaults to unified (v2) hierarchy
4. **Security policies**: Ubuntu's AppArmor may conflict with Android's security model

This configuration addresses these issues while maintaining compatibility with standard Ubuntu userspace.