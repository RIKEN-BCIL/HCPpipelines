#!/bin/bash
# Recompute ?h.thickness of a finished NHP FreeSurfer subject with the species max thickness. FS7 recon-all used a
# fixed max of 5mm in the scaled space (5/ScaleFactor mm native), which truncated NHP thickness. The thickness is
# computed on the native surfaces with MaxThickness/ScaleFactor (thickness scales with the geometry, so this equals
# the scaled computation divided by ScaleFactor, as RescaleVolumeAndSurfaceNHP.sh does). The previous file is kept
# once as ?h.thickness.max5. Surfaces are not changed. Re-run the thickness/myelin part of PostFreeSurfer afterwards
# (PostFreeSurfer/scripts/PostFreeSurferThicknessMyelinNHP.sh). - TH 2026
#
# Usage: RecomputeThicknessNHP.sh <SubjectDIR (T1w folder)> <SubjectID> <MaxThickness (mm, scaled space)> <ScaleFactor> [--scaled-too]
#   --scaled-too: also recompute it in <SubjectID>_scaled with MaxThickness (only when the native subject was made
#                 from it by the rescale; not e.g. after surfaces were re-placed in native space)
set -e
SubjectDIR=$1; SubjectID=$2; MaxThickness=$3; ScaleFactor=$4; ScaledToo=${5:-}
[ -n "$ScaleFactor" ] || { echo "Usage: $(basename $0) <SubjectDIR> <SubjectID> <MaxThickness> <ScaleFactor> [--scaled-too]"; exit 1; }
N="$SubjectDIR/$SubjectID"; S="$SubjectDIR/${SubjectID}_scaled"
maxnative=$(echo "$MaxThickness / $ScaleFactor" | bc -l)
for hemi in lh rh; do
    [ -e "$N/surf/$hemi.thickness.max5" ] || cp -p "$N/surf/$hemi.thickness" "$N/surf/$hemi.thickness.max5"
    mris_place_surface --thickness "$N/surf/$hemi.white" "$N/surf/$hemi.pial" 20 "$maxnative" "$N/surf/$hemi.thickness"
    if [[ "$ScaledToo" == "--scaled-too" && -d "$S" ]]; then
        [ -e "$S/surf/$hemi.thickness.max5" ] || cp -p "$S/surf/$hemi.thickness" "$S/surf/$hemi.thickness.max5"
        mris_place_surface --thickness "$S/surf/$hemi.white" "$S/surf/$hemi.pial" 20 "$MaxThickness" "$S/surf/$hemi.thickness"
    fi
done
echo "thickness recomputed: $N (max $maxnative mm native = $MaxThickness / $ScaleFactor)"
