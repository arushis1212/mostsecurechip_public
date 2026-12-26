#!/usr/bin/env bash
# Map the default (LFSR) view or the explicit --ro physical view. Preserve module boundaries until after mapping.
set -euo pipefail
: "${SKY130_LIB:?set SKY130_LIB to the sky130_fd_sc_hd typical corner Liberty file}"
out="${1:-build/synth}"
case "${2:-}" in
  "") define="" ;;
  --ro) define="-DQED_RO" ;;
  *) echo "usage: scripts/synth.sh [output] [--ro]" >&2; exit 2 ;;
esac
mkdir -p "$out"
# Work in a fresh staging directory so inputs never overwrite user sources.
stage="$(mktemp -d "$out/map.XXXXXX")"
cp "$SKY130_LIB" "$stage/tt.lib"
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$stage"
cp "$root"/rtl/*.sv .
yosys -V > version.txt
trap 'tail -30 synth.log >&2' ERR
yosys -Q -l synth.log -s /dev/stdin <<YS > /dev/null
read_liberty -lib -ignore_miss_func tt.lib
read_verilog -sv $define qed_pkg.sv prims.sv prim_ro.sv ascon_lin.sv ascon_dom.sv qed_ctl.sv qed_dp.sv qed_copy.sv qed_merge.sv spi_frame.sv rng_src.sv rng_health.sv rng_cond.sv rng_trivium.sv rng_top.sv qed_top.sv
hierarchy -check -top qed_top
proc
check -assert
design -save original
setattr -mod -unset keep_hierarchy *
flatten
write_json elaborated.json
design -load original
opt -nodffe -nosdff
memory
techmap
opt -nodffe -nosdff
design -save generic
dfflibmap -liberty tt.lib
abc -liberty tt.lib -D 20000
opt_clean
check -assert
tee -o stat.txt stat -liberty tt.lib
setattr -mod -unset keep_hierarchy *
flatten
opt_clean
check -assert
write_json topflat.json
# Only the physical flow reads this purged, scalar Verilog netlist.
clean -purge
splitnets
hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO
insbuf -buf sky130_fd_sc_hd__buf_2 A X
check -assert
write_verilog -noattr -noexpr -nodec -nohex qed_top.nl.v
design -load generic
setattr -mod -unset keep_hierarchy *
flatten
opt_clean
check -assert
write_json generic.json
YS
mv version.txt stat.txt synth.log generic.json elaborated.json topflat.json tt.lib qed_top.nl.v ..
cd ..
echo "Mapped qed_top in $PWD"
