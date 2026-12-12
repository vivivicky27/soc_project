#!/bin/bash
set -euo pipefail
flow=$(dirname "$(realpath "$0")")
root=$(realpath "$flow/..")
tech=/ip/tsmc/tsmc16adfp/tech
top=ntt_accelerator
mode=$1
unset MGC_FDI_OA_VERSION
mkdir -p "$root/build"
case "$mode" in
  submitted) inputs=$root; logical=$flow/$top.v ;;
  rebuild) inputs=$root/build/final; logical=$inputs/$top.v ;;
  *) exit 2 ;;
esac
mkdir "$root/build/signoff_$mode"
cd "$root/build/signoff_$mode"
merge=$flow/dummy_runset.cmd
gds=$inputs/$top.gds
if [[ $mode == submitted ]]; then
    filled=$PWD/$top.filled.gds
    gzip -dc "$inputs/$top.filled.gds.gz" > "$filled"
else
    test -s "$gds"
for stage in BEOL FEOL; do
    dir=$PWD/dummy_$stage
    mkdir -p "$dir/output"
    deck=$tech/DUMMY/N16ADFP_Dummy_Calibre/$stage/Dummy_${stage}_CalibreYE_16nm_ADFP_FFP.10a.encrypt
    sed -E \
        -e 's@^(LAYOUT (PRIMARY|PATH|SYSTEM)|DRC SUMMARY REPORT|DRC RESULTS DATABASE[[:blank:]]+")@//\1@' \
        -e 's|^([[:blank:]]*)#DEFINE WITH_SEALRING|\1//#DEFINE WITH_SEALRING|' \
        -e 's|^//#DEFINE UseprBoundary|#DEFINE UseprBoundary|' \
        "$deck" > "$dir/fill.svrf"
    cat > "$dir/runset.svrf" <<EOF
LAYOUT SYSTEM GDSII
LAYOUT PATH "$gds"
LAYOUT PRIMARY "$top"
DRC RESULTS DATABASE "output/$stage.db"
DRC SUMMARY REPORT "output/$stage.sum"
INCLUDE "$dir/fill.svrf"
EOF
    (
        cd "$dir"
        calibre -drc -hier runset.svrf > run.log 2>&1
        compgen -G '*EOL*.gds' > /dev/null || {
            echo "Calibre did not emit $stage fill. Inspect $dir/run.log" >&2
            exit 1
        }
    )
done

filled=$PWD/$top.filled.gds
DESIGN_NAME=$top INPUT_GDS=$gds OUT_GDS=$filled calibredrv "$merge" > merge.log 2>&1
test -s "$filled"
gzip -k "$filled"
fi
mkdir chip box_chip
(
  cd box_chip
  bash "$flow/prepare_box.sh" "$inputs/$top.lvsvg" "$logical"
  cp "$filled" routed.gds
)
(
    cd chip
    deck=$tech/DRC/N16ADFP_DRC_Calibre/LOGIC_TopMr_DRC/N16ADFP_DRC_Calibre_11M.11_1a.encrypt
    sed -E \
        -e 's@^#DEFINE DUMMY_PRE_CHECK([[:blank:]]|$)@//#DEFINE DUMMY_PRE_CHECK\1@' \
        -e 's|^//#DEFINE UseprBoundary|#DEFINE UseprBoundary|' \
        -e 's@^(LAYOUT (PRIMARY|PATH|SYSTEM)|DRC SUMMARY REPORT|DRC RESULTS DATABASE[[:blank:]]+"|VARIABLE VDD_TEXT)@//\1@' \
        "$deck" > chip.svrf
    cat > runset.svrf <<EOF
LAYOUT SYSTEM GDSII
LAYOUT PATH "$filled"
LAYOUT PRIMARY "$top"
DRC RESULTS DATABASE "DRC_RES.db" ASCII
DRC SUMMARY REPORT "DRC.rep"
VARIABLE VDD_TEXT "?VDD?"
INCLUDE "chip.svrf"
EOF
)

(cd chip && calibre -drc -hier runset.svrf > run.log 2>&1)
(cd box_chip && calibre -lvs -hier lvs_box.svrf > run.log 2>&1)
(
    mkdir antenna
    cd antenna
    deck=/ip/tsmc/tsmc16adfp/tech/DRC/N16ADFP_DRC_Calibre/ANTENNA_DRC/N16ADFP_DRC_Calibre_11M_ANT.11_1a.encrypt
    sed -e 's@^LAYOUT PATH "GDSFILENAME"@LAYOUT PATH "../ntt_accelerator.filled.gds"@' \
        -e 's@^LAYOUT PRIMARY "TOPCELLNAME"@LAYOUT PRIMARY "ntt_accelerator"@' "$deck" > antenna.svrf
    diff -u "$deck" antenna.svrf > antenna_io.diff || [[ $? == 1 ]]
    sha256sum "$deck" antenna.svrf ../ntt_accelerator.filled.gds > inputs.sha256
    calibre -drc -hier antenna.svrf > run.log 2>&1
    grep 'TOTAL DRC' DRC.rep
)
grep 'TOTAL DRC' chip/DRC.rep
grep 'TOTAL ERC' box_chip/calibre_erc.sum
grep -E '^ +CORRECT +ntt_accelerator +ntt_accelerator' box_chip/lvs.rep
grep -Eq 'TOTAL DRC Results Generated: +0 \(0\)' chip/DRC.rep
grep -Eq 'TOTAL DRC Results Generated: +0 \(0\)' antenna/DRC.rep
grep -Eq 'TOTAL ERC RuleCheck Results Generated: +0 \(0\)' box_chip/calibre_erc.sum
