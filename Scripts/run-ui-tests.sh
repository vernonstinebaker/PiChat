#!/bin/bash
# PiChat UI test runner using Lume macOS VM
# Requires: lume (brew install lume)
# VM stored at default Lume storage, IPSW cached locally

set -euo pipefail

VM_NAME="pichat-ui-test"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== PiChat UI Test Runner (Lume) ==="

# Step 1: Ensure VM exists
if ! lume ls 2>/dev/null | grep -q "$VM_NAME"; then
    echo "VM '$VM_NAME' not found. Create it first:"
    echo "  lume create $VM_NAME --os macos --ipsw latest --cpu 4 --memory 8 --disk-size 50 --display 1200x800"
    echo "  # Then run setup automation:"
    echo "  lume run $VM_NAME --no-display"
    echo "  lume setup $VM_NAME  # Completes Setup Assistant"
    exit 1
fi

# Step 2: Start VM in headless mode with shared project directory
echo "Starting VM (headless, shared dir)..."
lume run "$VM_NAME" --no-display --shared-dir "$PROJECT_DIR:/PiChat:ro" &
VM_PID=$!
sleep 5

# Step 3: Wait for VM to boot and get IP
echo "Waiting for VM to boot..."
VM_IP=""
for i in $(seq 1 60); do
    IP=$(lume ls 2>/dev/null | awk -v name="$VM_NAME" '$1==name {print $12}')
    if [ -n "$IP" ] && [ "$IP" != "-" ]; then
        VM_IP="$IP"
        echo "VM ready at $VM_IP"
        break
    fi
    sleep 5
done

if [ -z "$VM_IP" ]; then
    echo "ERROR: VM failed to boot"
    lume stop "$VM_NAME" 2>/dev/null
    exit 1
fi

# Step 4: Set up Xcode project in VM via SSH
echo "Setting up project in VM..."
lume ssh "$VM_NAME" << 'ENDSSH'
    # Shared project is at /PiChat (read-only)
    # Copy to writable location
    rm -rf /tmp/PiChat
    cp -R /PiChat /tmp/PiChat
    cd /tmp/PiChat
    xcodegen generate
ENDSSH

# Step 5: Run UI tests in VM
echo "Running UI tests..."
lume ssh "$VM_NAME" << 'ENDSSH'
    cd /tmp/PiChat
    xcodebuild test \
        -project PIChat.xcodeproj \
        -scheme PIChat \
        -destination 'platform=macOS' \
        -only-testing PIChatUITests \
        -derivedDataPath /tmp/PiChatDerived \
        -resultBundlePath /tmp/PiChatUI.xcresult \
        2>&1 | tee /tmp/uitest.log
ENDSSH

# Step 6: Copy results back
echo "Copying results..."
lume ssh "$VM_NAME" "cat /tmp/uitest.log" > "$PROJECT_DIR/uitest-results.log" 2>/dev/null || true

# Step 7: Stop VM
echo "Stopping VM..."
lume stop "$VM_NAME" 2>/dev/null
kill $VM_PID 2>/dev/null

echo "=== Done. Results: uitest-results.log ==="
