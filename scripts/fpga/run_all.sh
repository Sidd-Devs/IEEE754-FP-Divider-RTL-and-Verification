#!/usr/bin/env bash
# M10: build several designs at one clock period, 2 Vivado runs in parallel.
# Usage (from the project root): bash scripts/fpga/run_all.sh <period_ns> <design> [<design> ...]
# Each run writes sim/build/fpga/<design>_<period>/ (reports + summary.txt).
set -u
cd "$(dirname "$0")/../.."
PERIOD=$1; shift
# Vivado install: override with VIVADO_BIN (Git Bash path), e.g. VIVADO_BIN=/c/Xilinx/Vivado/2022.2/bin
VIVADO=${VIVADO_BIN:-/d/Vivado/2022.2/bin}/vivado.bat
for d in "$@"; do echo "$d"; done | xargs -P 2 -I{} bash -c '
  out=sim/build/fpga/{}_'"$PERIOD"'
  rm -rf "$out"; mkdir -p "$out"
  '"$VIVADO"' -mode batch -nojournal -log "$out/vivado.log" -source scripts/fpga/build.tcl \
      -tclargs {} '"$PERIOD"' "$out" . > /dev/null 2>&1
  grep -h "M10 DONE" "$out/vivado.log" | grep -v puts || echo "FAILED {} (see $out/vivado.log)"
'
