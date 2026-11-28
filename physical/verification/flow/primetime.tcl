set lib /ip/tsmc/tsmc16adfp/stdcell/CCS/N16ADFP_StdCelltt0p8v25c_ccs.db
set_app_var link_path [list * $lib]
read_verilog $env(RELEASE_NETLIST)
current_design $env(DESIGN_TOP)
if {![link_design $env(DESIGN_TOP)]} {exit 1}
if {![read_sdc $env(RELEASE_SDC)]} {exit 1}
if {![read_parasitics $env(RELEASE_SPEF)]} {exit 1}
set_propagated_clock [all_clocks]
update_timing
redirect check_timing.rpt {check_timing -verbose}
redirect parasitics_coverage.rpt {report_annotated_parasitics -check}
redirect setup.rpt {report_timing -delay_type max -max_paths 10 -input_pins -nets -slack_lesser_than 1000 -significant_digits 4}
redirect hold.rpt {report_timing -delay_type min -max_paths 10 -input_pins -nets -slack_lesser_than 1000 -significant_digits 4}
redirect qor.rpt {report_qor}
redirect constraints.rpt {report_constraint -all_violators}
exit 0
