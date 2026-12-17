#!/usr/bin/env bash
# M3: run the testbench on the ideal reference DUT and on both v1 (legacy) designs, in the
# modes that separate the bug types. Output: results/m3_legacy_seed<seed>.txt
#   normal       : full protocol (random gaps, junk on a/b after handshake, optional backpressure)
#   SERIAL       : one transaction at a time, a/b held  -> numeric bugs only
#   SERIAL+JUNK  : one at a time, junk on a/b after handshake -> adds "reads inputs late" bug
set -u
cd "$(dirname "$0")/.."
SEED=${1:-1}
OUT=results/m3_legacy_seed${SEED}.txt
: > "$OUT"
for d in ref legacy_iter legacy_pipe; do
  python scripts/run_sim.py --dut $d --test smoke --seed $SEED > /dev/null 2>&1
  for t in smoke random_normal random_all backpressure back_to_back; do
    for mode in normal SERIAL SERIAL+JUNK; do
      if [ "$mode" != normal ] && { [ $d = ref ] || [ $t = backpressure ] || [ $t = back_to_back ]; }; then
        continue
      fi
      extra=""
      [ "$mode" = SERIAL ] && extra="--plusarg SERIAL"
      [ "$mode" = SERIAL+JUNK ] && extra="--plusarg SERIAL --plusarg JUNK"
      out=$(python scripts/run_sim.py --dut $d --test $t --seed $SEED --no-compile $extra 2>&1)
      {
        echo "== $d | $t | $mode | $(echo "$out" | grep -oE '(PASSED|FAILED)  ' | head -1)"
        echo "$out" | grep -E "Fatal|SCB: (inputs|match)|SCB:   " | sed 's/^/   /'
      } | tee -a "$OUT"
    done
  done
done
