#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
if ! command -v vivado &> /dev/null; then
    source /tools/Xilinx/2026.1/Vivado/settings64.sh
fi
./mill root.buildCore --target gamebub_rev4
echo "Done! Bitstream at: build/BoogieWingsCore-gamebub_rev4/BoogieWingsCore-gamebub_rev4.bit"
