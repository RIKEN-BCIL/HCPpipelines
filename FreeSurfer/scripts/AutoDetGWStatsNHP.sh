#!/bin/bash
# Re-compute surf/autodet.gw.stats.?h.dat (FS7+ gray/white statistics used by mris_place_surface for the white and
# pial borders) with the species settings of FreeSurfer/custom/SetUpFSNHP.sh:
#  - VariableSigma (FS6 mris_make_surfaces -variablesigma): min_gray_at_csf_border = gray_mean - VS*gray_std,
#    max_csf = gray_mean - (VS-1)*gray_std, from the subject's own gray_mean/gray_std (FS7 autodet uses VS=3)
#  - explicit thresholds (FS7_AutoDetArgs), which take precedence
# Run after 'recon-all -autodetgwstats' and before the white/pial placement. The default stats are kept once as
# surf/autodet.gw.stats.?h.default.dat. - TH 2026
#
# Usage: AutoDetGWStatsNHP.sh <SubjectDIR> <SubjectID> <VariableSigma|NONE> [mris_autodet_gwstats options]

set -e
SubjectDIR=$1
SubjectID=$2
VariableSigma=$3
shift 3
ExtraArgs=("$@")

if [[ ( -z "$VariableSigma" || "$VariableSigma" == NONE ) && ${#ExtraArgs[@]} -eq 0 ]] ; then
    echo "AutoDetGWStatsNHP.sh: no species settings, keeping the FS7 defaults"
    exit 0
fi

cd "$SubjectDIR"/"$SubjectID"/mri
for hemi in lh rh ; do
    ads=../surf/autodet.gw.stats.$hemi.dat
    [ -e "$ads" ] || { echo "AutoDetGWStatsNHP.sh: ERROR: $ads not found (run recon-all -autodetgwstats first)"; exit 1; }
    [ -e ../surf/autodet.gw.stats.$hemi.default.dat ] || cp -p "$ads" ../surf/autodet.gw.stats.$hemi.default.dat
    args=()
    if [[ -n "$VariableSigma" && "$VariableSigma" != NONE ]] ; then
        gm=$(awk '$1=="gray_mean"{print $2}' ../surf/autodet.gw.stats.$hemi.default.dat)
        gs=$(awk '$1=="gray_std"{print $2}' ../surf/autodet.gw.stats.$hemi.default.dat)
        mgcb=$(echo "$gm - $VariableSigma * $gs" | bc -l)
        mcsf=$(echo "$gm - ($VariableSigma - 1) * $gs" | bc -l)
        # keep the thresholds above zero (very large VariableSigma in small brains)
        mgcb=$(echo "if ($mgcb < 1) 1 else $mgcb" | bc -l)
        mcsf=$(echo "if ($mcsf < 1) 1 else $mcsf" | bc -l)
        args+=(--min_gray_at_csf_border "$mgcb" --max_csf "$mcsf")
    fi
    args+=("${ExtraArgs[@]}")   # explicit thresholds last, so they win
    # the surface recon-all -autodetgwstats used: ?h.orig.premesh (cross/base), ?h.orig (longitudinal timepoints)
    surf=../surf/$hemi.orig.premesh
    [ -e "$surf" ] || surf=../surf/$hemi.orig
    cmd=(mris_autodet_gwstats --o "$ads" --i brain.finalsurfs.mgz --wm wm.mgz --surf "$surf" "${args[@]}")
    echo "${cmd[*]}"
    "${cmd[@]}"
done
