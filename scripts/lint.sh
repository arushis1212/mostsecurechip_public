#!/usr/bin/env bash
# Lint rtl/ with the three front ends the project depends on.
#
#   Verilator  --lint-only -Wall, any warning is an error
#   Icarus     -g2012 -Wall must compile
#   Yosys      read_verilog -sv, then hierarchy and check -assert
#
# Each runs on three views: default, QED_FORMAL (dbg ports) and QED_RO (ring
# oscillators, with empty stand-ins for the two sky130 cells). At the end a file
# with a planted width error must be rejected, which shows that lint is awake.
#
# Usage: OSS_CAD=/path/to/oss-cad-suite scripts/lint.sh
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. scripts/env.sh

RTL="rtl/qed_pkg.sv rtl/prims.sv rtl/prim_ro.sv rtl/ascon_lin.sv rtl/ascon_dom.sv
     rtl/qed_ctl.sv rtl/qed_dp.sv rtl/qed_copy.sv rtl/qed_merge.sv rtl/spi_frame.sv
     rtl/rng_src.sv rtl/rng_health.sv rtl/rng_cond.sv rtl/rng_trivium.sv
     rtl/rng_top.sv rtl/qed_top.sv"

# Every file in rtl/ must be in the list, so a new file cannot escape lint.
for file in rtl/*.sv; do
  case " $(echo $RTL) " in
    *" $file "*) ;;
    *) echo "FAIL: $file is not in the lint list"; exit 1 ;;
  esac
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/qed_lint.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Port-only stand-ins. The real cells come from the PDK.
cat > "$TMP/cells.sv" <<'CELLS'
/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off UNDRIVEN */
(* blackbox *) module sky130_fd_sc_hd__nand2_1 (input wire A, input wire B, output wire Y);
endmodule
(* blackbox *) module sky130_fd_sc_hd__inv_2 (input wire A, output wire Y);
endmodule
CELLS

failures=0
run() {
  local name="$1"
  shift
  # A warning is a failure in every tool. Yosys, for example, only warns when a
  # package constant is used before qed_pkg.sv has been read, and then ties it off.
  if "$@" > "$TMP/log" 2>&1 && ! grep -qi warning "$TMP/log"; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    cat "$TMP/log"
    failures=$((failures + 1))
  fi
}

lint_view() {
  local view="$1"
  local define="$2"
  local extra="$3"
  # Word splitting of $RTL, $define and $extra is intended.
  # shellcheck disable=SC2086
  run "verilator $view" verilator --lint-only -Wall $define --top-module qed_top $extra $RTL
  # shellcheck disable=SC2086
  run "iverilog  $view" iverilog -g2012 -Wall $define -s qed_top -o "$TMP/out.vvp" $extra $RTL
  # shellcheck disable=SC2086
  run "yosys     $view" yosys -Q -q -p \
    "read_verilog -sv $define $(echo $extra $RTL); hierarchy -check -top qed_top; proc; check -assert"
}

lint_view default "" ""
lint_view QED_FORMAL "-DQED_FORMAL" ""
lint_view QED_RO "-DQED_RO" "$TMP/cells.sv"

cat > "$TMP/planted.sv" <<'BAD'
module planted (input logic [7:0] a, output logic [3:0] y);
  assign y = a;
endmodule
BAD
if verilator --lint-only -Wall "$TMP/planted.sv" > /dev/null 2>&1; then
  echo "FAIL negative control: planted width error was accepted"
  failures=$((failures + 1))
else
  echo "ok   negative control: planted width error rejected"
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures lint failures"
  exit 1
fi
echo "lint clean"
