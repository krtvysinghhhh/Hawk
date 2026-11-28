#!/bin/bash
set -euo pipefail

echo "=================================================="
echo "      HAWK AUTOMATED VERIFICATION HARNESS         "
echo "=================================================="

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

echo "Running isolated module regression tests..."
swift test

echo ""
echo "Module tests passed. Device, account and CarPlay validation remain separate checks."
