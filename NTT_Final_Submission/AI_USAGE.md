# AI assistance disclosure

OpenAI Codex assisted with this project. The work in this session included reviewing existing RTL and testbench dependencies, preparing optional waveform capture, debugging the physical design and LVS conversion flow, writing and adapting Tcl, Python and shell scripts, running EDA tools, comparing reports and preparing this submission.

Codex helped identify the SRAM bus-order issue and placement gaps, implement filler and supply fixes, reconstruct the endcap and die-grid changes, and compare the original and diagnostic tap-port interpretations. It also adapted the Makefile and verification paths for this standalone package and prepared the documentation and checksums.

The layout, physical netlist and two timing reports are direct copies of the final EDA outputs. The course PDK and original rule decks stayed external. The diagnostic LEF was used only to investigate the separate PG finding described in the README.

This disclosure covers the assistance observed in this session. It does not establish the development history of earlier team contributions.
