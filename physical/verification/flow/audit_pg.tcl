set pdk_root /ip/tsmc/tsmc16adfp
set constraints [file join $::env(RELEASE_FLOW) synth constraints.sdc]
set kit $pdk_root/source/DAFP0203001_2_X/Executable_Package/Collaterals
set apr $kit/Tech/APR/N16ADFP_APR_Innovus
set top $::env(DESIGN_TOP)
if {[catch {
    set_multi_cpu_usage -local_cpu 1
    read_mmmc $::env(RELEASE_FLOW)/physical/mmmc_readback.tcl
    read_physical -lef [list $apr/N16ADFP_APR_Innovus_11M.10a.tlef $pdk_root/stdcell/LEF/lef/N16ADFP_StdCell.lef]
    read_netlist ${top}_final_netlist.v
    init_design
    read_def ${top}_final.def
    foreach supply {VDD VSS} {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    check_connectivity -nets {VDD VSS} -check_pg_ports -error 5000 -out_file pg_with_well_layers.rpt
    check_connectivity -nets {VDD VSS} -check_pg_ports -ignore_soft_pg_connects -error 5000 -out_file pg_routed_layers.rpt
} message details]} {
    puts stderr [dict get $details -errorinfo]
    exit 1
}
exit 0
