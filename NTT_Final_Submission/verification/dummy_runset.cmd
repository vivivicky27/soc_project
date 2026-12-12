# Merge the design GDS with the BEOL and FEOL dummy GDS files.

set designName $::env(DESIGN_NAME)
set inputGds   $::env(INPUT_GDS)
set outGds     $::env(OUT_GDS)

# Keep paths, text and properties so labels and net names survive the merge
set opts {-dt_expand -preservePaths -preserveTextAttributes -preserveProperties}

set top [eval layout create [list $inputGds] $opts]
set designTop [$top topcell]
puts "Design top cell: $designTop"

# A different top usually means the wrong GDS was passed in
if {$designTop ne $designName} {
    puts "WARNING: top cell '$designTop' differs from expected '$designName'"
}

# Fill GDS files written by the BEOL and FEOL runs
set dummyFiles [concat [glob -nocomplain dummy_BEOL/*EOL*.gds] \
                       [glob -nocomplain dummy_FEOL/*EOL*.gds]]

if {[llength $dummyFiles] == 0} {
    puts "ERROR: no dummy GDS files found"
    exit 1
}

foreach gdsFile $dummyFiles {
    set src [eval layout create [list $gdsFile] $opts]
    set dTop [$src topcell]

    if {$dTop == ""} {
        puts "skip $gdsFile ... due to 0 cell gds"
        continue
    }
    # The import below overwrites same-named cells, which would destroy the design
    if {$dTop eq $designTop} {
        puts "ERROR: dummy top cell in $gdsFile has the same name as the design top ($designTop);"
        puts "       importing would overwrite the design. Rename the dummy top cell first."
        exit 1
    }

    puts "Importing $gdsFile (top: $dTop)"
    eval $top import layout $src FALSE overwrite $opts
    # Place the dummy cell inside the design top: x y mirror angle magnification
    $top create ref $designTop $dTop 0 0 0 0 1
}

# The DRC deck requires one Chip_Boundary marker (108;250), which Innovus
# does not write. Done after the merge so it is part of the final GDS; the
# bbox includes fill, so check the printed size still matches the die.
puts "bbox: [$top bbox $designTop]"
lassign [$top bbox $designTop] x1 y1 x2 y2
$top create layer 108.250
$top create polygon $designTop 108.250  $x1 $y1  $x2 $y1  $x2 $y2  $x1 $y2

$top gdsout $outGds $designTop
puts "Wrote $outGds"
exit 0