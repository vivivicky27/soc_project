#!/bin/bash
set -euo pipefail
flow=$(dirname "$(realpath "$0")")
std=/ip/tsmc/tsmc16adfp/stdcell/SPICE/N16ADFP_StdCell_100b.spi
sram=/ip/tsmc/tsmc16adfp/sram/SPICE/N16ADFP_SRAM_100a.spi
model=/ip/tsmc/tsmc16adfp/sram/VERILOG/N16ADFP_SRAM_100a.v
python3 "$flow/box_deck.py"
v2lvs -v "$1" -s "$std" -lsr "$std" -s "$sram" -lsr "$sram" -s0 VSS -s1 VDD -o v2lvs_raw.cdl > v2lvs.log 2>&1
python3 "$flow/rebind_sram.py" "$1" "$2" "$model" "$sram" v2lvs_raw.cdl sram_corrected.cdl
python3 "$flow/bias.py" sram_corrected.cdl full_source.cdl
python3 "$flow/make_box_source.py" full_source.cdl lvs_box.svrf source.cdl ntt_accelerator
