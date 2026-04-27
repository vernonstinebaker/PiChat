#!/bin/bash
# PiChat UI test runner using Tart macOS VM
# Requires: tart, xcodebuild
# VM stored at $TART_HOME (/Volumes/EnvoyUltra/tart-vms)

set -euo pipefail
export TART_HOME="${TART_HOME:-/Volumes/EnvoyUltra/tart-vms}"

VM_NAME="pichat-test-vm"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== PiChat UI Test Runner ==="

# Step 1: Ensure VM exists
if ! TART_HOME="$TART_HOME" tart list 2>/dev/null | grep -q "$VM_NAME"; then
    echo "Creating VM from macOS Sequoia image..."
    TART_HOME="$TART_HOME" tart clone ghcr.io/cirruslabs/macos-sequoia-vanilla:latest "$VM_NAME"
fi

# Step 2: Start VM in headless mode
echo "Starting VM (headless)..."
TART_HOME="$TART_HOME" tart run "$VM_NAME" --no-graphics &
VM_PID=$!
sleep 10

# Step 3: Wait for VM to boot
echo "Waiting for VM to boot..."
for i in $(seq 1 30); do
    if TART_HOME="$TART_HOME" tart ip "$VM_NAME" 2>/dev/null | grep -q '[0-9]'; then
        VM_IP=$(TART_HOME="$TART_HOME" tart ip "$VM_NAME")
        echo "VM ready at $VM_IP"
        break
    fi
    sleep 10
done

if [ -z "${VM_IP:-}" ]; then
    echo "ERROR: VM failed to boot"
    kill $VM_PID 2>/dev/null
    exit 1
fi

# Step 4: Copy project to VM
echo "Syncing project to VM..."
rsync -avz --exclude '.build' --exclude 'DerivedData' --exclude '.swiftpm' \
    "$PROJECT_DIR/" "admin@$VM_IP:/tmp/PiChat/"

# Step 5: Run UI tests in VM
echo "Running UI tests in VM..."
ssh "admin@$VM_IP" << 'ENDSSH'
    cd /tmp/PiChat
    xcodegen generate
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
scp "admin@$VM_IP:/tmp/uitest.log" "$PROJECT_DIR/uitest-results.log"
scp -r "admin@$VM_IP:/tmp/PiChatUI.xcresult" "$PROJECT_DIR/"

# Step 7: Stop VM
echo "Stopping VM..."
TART_HOME="$TART_HOME" tart stop "$VM_NAME" 2>/dev/null
kill $VM_PID 2>/dev/null

echo "=== Done ==="
