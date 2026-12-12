set options {-dt_expand -preservePaths -preserveTextAttributes -preserveProperties}
set layout [layout create filled_cells.gds {*}$options]
set top [$layout topcell]
if {$top ne "crypto_soc_top"} {error "Unexpected design top $top"}
foreach stage {BEOL FEOL} {
    set filename dummy_${stage}/${stage}.gds
    if {![file isfile $filename] || [file size $filename] == 0} {error "Missing $filename"}
    set fill [layout create $filename {*}$options]
    set fill_top [$fill topcell]
    if {$fill_top eq ""} {continue}
    if {$fill_top eq $top} {error "Dummy fill would overwrite $top"}
    $layout import layout $fill FALSE overwrite {*}$options
    $layout create ref $top $fill_top 0 0 0 0 1
}
set coordinates [open die_bbox.txt]
lassign [split [string trim [read $coordinates]]] left bottom right top_edge
close $coordinates
set bounds [$layout bbox $top]
if {$bounds ne [list $left $bottom $right $top_edge]} {
    error "Filled layout bounds $bounds differ from the DEF die"
}
$layout gdsout module.gds $top
$layout create layer 108.250
$layout create polygon $top 108.250 $left $bottom $right $bottom $right $top_edge $left $top_edge
$layout gdsout chip.gds $top
exit 0
