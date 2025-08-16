#!/bin/bash

# Redroid Compatibility Setup Script for Armbian Ubuntu 22.04
# This script helps configure the system for redroid compatibility

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}Redroid Compatibility Setup for Armbian Ubuntu 22.04${NC}"
echo "================================================================"

# Function to print colored output
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if running as root for some operations
check_root() {
    if [[ $EUID -eq 0 ]]; then
        print_warning "Running as root. Some operations will be performed with elevated privileges."
    fi
}

# Function to backup important files
backup_file() {
    local file=$1
    if [[ -f "$file" ]]; then
        sudo cp "$file" "$file.backup.$(date +%Y%m%d_%H%M%S)"
        print_status "Backed up $file"
    fi
}

# Step 1: Check system compatibility
check_system() {
    print_status "Checking system compatibility..."
    
    # Check if running on ARM64
    if [[ $(uname -m) != "aarch64" ]]; then
        print_error "This script is designed for ARM64 systems"
        exit 1
    fi
    
    # Check if running Ubuntu 22.04
    if ! grep -q "22.04" /etc/os-release 2>/dev/null; then
        print_warning "This script is optimized for Ubuntu 22.04, but will continue"
    fi
    
    # Check if Armbian
    if [[ -f /etc/armbian-release ]]; then
        print_status "Armbian system detected"
        source /etc/armbian-release
        print_status "Board: $BOARD, Branch: $BRANCH"
    else
        print_warning "Armbian not detected, but continuing anyway"
    fi
}

# Step 2: Configure cgroup v1
configure_cgroup_v1() {
    print_status "Configuring cgroup v1..."
    
    local armbian_env="/boot/armbianEnv.txt"
    local grub_default="/etc/default/grub"
    
    if [[ -f "$armbian_env" ]]; then
        backup_file "$armbian_env"
        
        # Check if extraargs already exists
        if grep -q "^extraargs=" "$armbian_env"; then
            # Update existing extraargs
            if ! grep -q "systemd.unified_cgroup_hierarchy=0" "$armbian_env"; then
                sudo sed -i 's/^extraargs=\(.*\)/extraargs=\1 systemd.unified_cgroup_hierarchy=0/' "$armbian_env"
                print_status "Updated existing extraargs in $armbian_env"
            else
                print_status "cgroup v1 already configured in $armbian_env"
            fi
        else
            # Add new extraargs line
            echo "extraargs=systemd.unified_cgroup_hierarchy=0" | sudo tee -a "$armbian_env"
            print_status "Added cgroup v1 configuration to $armbian_env"
        fi
    elif [[ -f "$grub_default" ]]; then
        # Fallback to GRUB configuration
        backup_file "$grub_default"
        
        if ! grep -q "systemd.unified_cgroup_hierarchy=0" "$grub_default"; then
            sudo sed -i 's/GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 systemd.unified_cgroup_hierarchy=0"/' "$grub_default"
            sudo update-grub
            print_status "Updated GRUB configuration for cgroup v1"
        else
            print_status "cgroup v1 already configured in GRUB"
        fi
    else
        print_error "Could not find boot configuration file"
        return 1
    fi
}

# Step 3: Install and configure kernel modules
setup_kernel_modules() {
    print_status "Setting up kernel modules..."
    
    # Update package list
    sudo apt update
    
    # Try to install extra kernel modules
    if sudo apt install -y linux-modules-extra-$(uname -r) 2>/dev/null; then
        print_status "Installed extra kernel modules"
    else
        print_warning "Could not install extra kernel modules package"
    fi
    
    # Try to load binder module
    if sudo modprobe binder_linux devices="binder,hwbinder,vndbinder" 2>/dev/null; then
        print_status "Successfully loaded binder_linux module"
        
        # Add to /etc/modules for persistent loading
        if ! grep -q "^binder_linux" /etc/modules; then
            echo "binder_linux" | sudo tee -a /etc/modules
            print_status "Added binder_linux to /etc/modules"
        fi
    else
        print_warning "Could not load binder_linux module - may need kernel recompilation"
    fi
    
    # Try to load ashmem module
    if sudo modprobe ashmem_linux 2>/dev/null; then
        print_status "Successfully loaded ashmem_linux module"
        
        # Add to /etc/modules for persistent loading
        if ! grep -q "^ashmem_linux" /etc/modules; then
            echo "ashmem_linux" | sudo tee -a /etc/modules
            print_status "Added ashmem_linux to /etc/modules"
        fi
    else
        print_warning "Could not load ashmem_linux module - may need kernel recompilation"
    fi
}

# Step 4: Install Docker if not present
install_docker() {
    if ! command -v docker &> /dev/null; then
        print_status "Installing Docker..."
        
        # Install Docker using official script
        curl -fsSL https://get.docker.com -o get-docker.sh
        sudo sh get-docker.sh
        
        # Add current user to docker group
        sudo usermod -aG docker $USER
        
        print_status "Docker installed successfully"
        print_warning "Please log out and log back in to use Docker without sudo"
        
        # Clean up
        rm get-docker.sh
    else
        print_status "Docker is already installed"
    fi
}

# Step 5: Verify configuration
verify_setup() {
    print_status "Verifying setup..."
    
    # Check loaded modules
    echo "Checking loaded modules:"
    if lsmod | grep -q binder; then
        print_status "✓ binder module is loaded"
    else
        print_warning "✗ binder module is not loaded"
    fi
    
    if lsmod | grep -q ashmem; then
        print_status "✓ ashmem module is loaded"
    else
        print_warning "✗ ashmem module is not loaded"
    fi
    
    # Check device nodes
    echo "Checking device nodes:"
    for dev in binder hwbinder vndbinder; do
        if [[ -c "/dev/$dev" ]]; then
            print_status "✓ /dev/$dev exists"
        else
            print_warning "✗ /dev/$dev does not exist"
        fi
    done
    
    if [[ -c "/dev/ashmem" ]]; then
        print_status "✓ /dev/ashmem exists"
    else
        print_warning "✗ /dev/ashmem does not exist"
    fi
    
    # Check cgroup version
    echo "Checking cgroup configuration:"
    if mount | grep -q "cgroup2"; then
        if mount | grep -q "cgroup.*tmpfs"; then
            print_status "✓ cgroup v1 is available (hybrid mode)"
        else
            print_warning "✗ Only cgroup v2 detected - reboot may be required"
        fi
    else
        print_status "✓ cgroup v1 is active"
    fi
}

# Step 6: Create test script
create_test_script() {
    print_status "Creating redroid test script..."
    
    cat > test-redroid.sh << 'EOF'
#!/bin/bash

echo "Testing redroid compatibility..."

# Check if Docker is running
if ! docker info >/dev/null 2>&1; then
    echo "Error: Docker is not running or accessible"
    exit 1
fi

# Pull and run redroid
echo "Pulling redroid image..."
docker pull redroid/redroid:11.0.0-latest

echo "Starting redroid container..."
docker run -itd --rm --privileged \
    --name redroid-test \
    -v ~/redroid-data:/data \
    -p 5555:5555 \
    redroid/redroid:11.0.0-latest

echo "Waiting for redroid to start..."
sleep 10

# Check if container is running
if docker ps | grep -q redroid-test; then
    echo "✓ Redroid container is running successfully!"
    echo "You can connect via ADB: adb connect localhost:5555"
    echo "To stop the container: docker stop redroid-test"
else
    echo "✗ Redroid container failed to start"
    echo "Check logs with: docker logs redroid-test"
fi
EOF

    chmod +x test-redroid.sh
    print_status "Created test-redroid.sh script"
}

# Main execution
main() {
    check_root
    check_system
    
    echo
    read -p "Do you want to configure cgroup v1? (y/N): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        configure_cgroup_v1
    fi
    
    echo
    read -p "Do you want to setup kernel modules? (y/N): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        setup_kernel_modules
    fi
    
    echo
    read -p "Do you want to install Docker? (y/N): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        install_docker
    fi
    
    echo
    verify_setup
    create_test_script
    
    echo
    echo "================================================================"
    print_status "Setup completed!"
    echo
    print_warning "IMPORTANT: A reboot is recommended to ensure all changes take effect."
    print_status "After reboot, run './test-redroid.sh' to test redroid compatibility."
    echo
    print_status "If modules are not loading, you may need to recompile the kernel with:"
    print_status "- CONFIG_ANDROID_BINDER_IPC=y"
    print_status "- CONFIG_ASHMEM=y"
    echo
    print_status "For kernel compilation instructions, see: armbian-ubuntu22.04-redroid-compatibility.md"
}

# Run main function
main "$@"