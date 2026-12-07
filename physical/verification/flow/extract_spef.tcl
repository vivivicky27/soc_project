if {[catch {
    set flow [file normalize $::env(RELEASE_FLOW)]
    set pdk_root /ip/tsmc/tsmc16adfp
    set constraints [file join $flow synth constraints.sdc]
    set collateral $pdk_root/source/DAFP0203001_2_X/Executable_Package/Collaterals
    set apr $collateral/Tech/APR/N16ADFP_APR_Innovus
    set cells $collateral/IP/stdcell/N16ADFP_StdCell
    set_multi_cpu_usage -local_cpu 1
    read_mmmc [file join $flow physical mmmc.tcl]
    read_physical -lef [list $apr/N16ADFP_APR_Innovus_11M.10a.tlef $cells/LEF/lef/N16ADFP_StdCell.lef]
    read_netlist $::env(RELEASE_NETLIST)
    init_design
    read_def $::env(RELEASE_DEF)
    set_db timing_analysis_type ocv
    set_db timing_analysis_cppr both
    set_db extract_rc_effort_level medium
    extract_rc
    write_parasitics -rc_corner RC_TT -spef_file routed.spef
} problem options]} {puts stderr [dict get $options -errorinfo]; exit 1}
exit 0
