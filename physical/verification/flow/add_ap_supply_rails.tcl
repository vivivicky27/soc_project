# Apply to the filled signoff DEF before streaming GDS and generating dummy fill.
proc create_ap_supply_stripe {supply x bottom top} {
    create_shape -net $supply -layer AP -shape stripe -status fixed \
        -path_segment [list $x $bottom $x $top] -width 3.6
    foreach y [list $bottom $top] {
        create_via -net $supply -via_def VIA11AP_1cut -shape stripe -status fixed \
            -location [list $x $y]
    }
}

proc add_ap_supply_rails {} {
    switch -- [get_db current_design .name] {
        butterfly_e2_hy3281 {
            set area {9.000 9.500 79.000 78.000}
            set_db generate_special_via_enable_check_drc true
            set_db add_stripes_stacked_via_bottom_layer M5
            set_db add_stripes_stacked_via_top_layer M10
            add_stripes -nets {VDD VSS} -layer M10 -direction horizontal -area $area \
                -width 0.90 -spacing 3.60 -set_to_set_distance 36.0 \
                -start_from bottom -start_offset 11.626

            set_db add_stripes_stacked_via_bottom_layer M10
            set_db add_stripes_stacked_via_top_layer M11
            add_stripes -nets {VDD VSS} -layer M11 -direction vertical -area $area \
                -width 0.90 -spacing 17.10 -set_to_set_distance 36.0 \
                -start_from left -start_offset 4.95
            foreach {supply x} {VDD 14.4 VSS 32.4 VDD 50.4 VSS 68.4} {
                create_ap_supply_stripe $supply $x 12.6 75.6
            }
            edit_trim_routes -nets {VDD VSS} -layers {M10 M11}
        }
        butterfly_sram_top -
        ntt_accelerator -
        crypto_soc_top {
            # Strap M10 outside the SRAM macro and connect it to the M5 grid.
            set right 149.0
            set ap_bottom 6.5
            set top 156.5
            set m10_stripes {VDD 11.2 VSS 21.0 VDD 140.0 VSS 151.0}
            set m11_stripes {VDD 18.1 VSS 36.8 VDD 54.1 VSS 90.8 VDD 108.1 VSS 144.8}
            if {[get_db current_design .name] eq "crypto_soc_top"} {
                lassign [lindex [get_db current_design .core_bbox] 0] left bottom right core_top
                # Terminate the stacked vias in the die margins, clear of
                # the M6 signals and clock tree in the wider SoC core.
                set ap_bottom 2.4
                set top [expr {$core_top + 6.9}]
                set m10_stripes [list VDD 6.1 VSS 7.6 VDD [expr {$core_top + 1.7}] \
                    VSS [expr {$core_top + 3.2}]]
                lappend m11_stripes VDD 162.1 VSS 180.8
                foreach {supply x} $m11_stripes {
                    create_shape -net $supply -layer M5 -shape stripe -status fixed -width 0.24 \
                        -path_segment [list $x 4.8 $x [expr {$bottom + 1.2}]]
                    create_shape -net $supply -layer M5 -shape stripe -status fixed -width 0.24 \
                        -path_segment [list $x [expr {$core_top - 1.2}] $x [expr {$core_top + 4.8}]]
                }
            }
            set_db generate_special_via_respect_stdcell_geometry true
            set_db generate_special_via_enable_check_drc true
            set_db generate_special_via_extend_out_wire_end false
            set_db add_stripes_stacked_via_bottom_layer M5
            set_db add_stripes_stacked_via_top_layer M10
            foreach {supply y} $m10_stripes {
                set area [list 14.0 [expr {$y - 0.45}] $right [expr {$y + 0.45}]]
                add_stripes -nets $supply -layer M10 -direction horizontal -area $area \
                    -width 0.90 -set_to_set_distance 20 -start_from bottom -start_offset 0
            }

            set_db add_stripes_stacked_via_bottom_layer M10
            set_db add_stripes_stacked_via_top_layer M11
            foreach {supply x} $m11_stripes {
                set area [list [expr {$x - 0.45}] $ap_bottom [expr {$x + 0.45}] $top]
                add_stripes -nets $supply -layer M11 -direction vertical -area $area \
                    -width 0.90 -set_to_set_distance 20 -start_from left -start_offset 0
                create_ap_supply_stripe $supply $x $ap_bottom $top
            }
            edit_trim_routes -nets {VDD VSS} -layers M10
            if {[get_db current_design .name] eq "crypto_soc_top"} {
                edit_trim_routes -nets {VDD VSS} -layers M5
            }
        }
        default {error "AP supply rails require the finalized E2 or SRAM floorplan"}
    }
}
