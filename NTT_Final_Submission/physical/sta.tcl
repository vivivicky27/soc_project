# Run in a fresh build directory with FINAL_DB pointing to the repaired Innovus checkpoint.
proc append_timing_summary {mode} {
    set summaries [glob -nocomplain -directory $mode *.summary *.summary.gz]
    if {[llength $summaries] != 1} {error "Expected one timing summary under $mode"}
    set summary [lindex $summaries 0]
    set source [open $summary rb]
    if {[string match *.gz $summary]} {zlib push gunzip $source}
    set report [open $mode.rpt a]
    puts $report "\nTiming summary"
    fcopy $source $report
    close $report
    close $source
}

if {[catch {
    set top ntt_accelerator
    set pdk /ip/tsmc/tsmc16adfp
    set apr $pdk/tech/APR/N16ADFP_APR_Innovus
    set_multi_cpu_usage -local_cpu 1
    read_db [file normalize $::env(FINAL_DB)]
    if {[get_db current_design .name] ne $top} {error "Expected $top"}
    set_db timing_analysis_type ocv
    set_db timing_analysis_cppr both
    set_db extract_rc_effort_level signoff
    extract_rc
    time_design -post_route -report_dir setup
    report_timing -late -view TT -max_paths 1 -path_type full_clock -nets > setup.rpt
    append_timing_summary setup
    time_design -post_route -hold -report_dir hold
    report_timing -early -view TT -max_paths 1 -path_type full_clock -nets > hold.rpt
    append_timing_summary hold

} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
