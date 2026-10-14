#!/bin/bash
# =============================================================================
# flirt_scale.sh - FLIRT with header-only pre-scaling for non-human brains
#
# Takuya Hayashi, RIKEN BCIL, 2024-2026
#
# Scales the image headers (sform/qform, pixdim; voxel data untouched) so the brain is
# human-sized for FLIRT's mm-tuned subsampling, smoothing and search, runs FLIRT, and returns
# -omat / -out in the original space (-init is given in the original space too):
#     M_orig = D(1/refscale) . M_scaled . D(inscale),   D(s) = diag(s,s,s,1)
#
# Header scaling rather than a scaled -schedule: FLIRT hard-codes the 80 mm radius that prunes
# near-duplicate search candidates (miscmaths rms_deviation) and the 2 mm BBR distance
# (newimage costfns bbr_dist), which a schedule cannot change. (Tested: -cost bbr itself gives
# the same result with or without scaling.)
#
# Messages go to stderr; stdout is FLIRT's own output.
# =============================================================================
set -euo pipefail

usage() {
    cat << USAGE
Usage: $(basename "$0") -in <img> -ref <img> [flirt options] [--bothscale S | --inscale N --refscale M]

FLIRT with header-only pre-scaling for non-human brains (Takuya Hayashi, RIKEN BCIL).
All FLIRT options are accepted; -omat, -out/-o and -init are in the original space.
Reference-space images (-wmseg, -fieldmap, -fieldmapmask) and mm values (-minsampling,
-applyisoxfm) are scaled with the reference.

  --bothscale S   scale both headers by S (e.g. BrainScaleFactor; 'auto' = from the
                  reference brain volume, (1.6e6 mm3 / V)^(1/3)). --scale is the old name.
  --autoscale     same as --bothscale=auto (brain from --refmask, -refweight or non-zero)
  --inscale N     scale the input header only     [1]
  --refscale M    scale the reference header only [1]
  -h, --help      this help (also without arguments)

Example:
  $(basename "$0") -in b0_brain -ref T1w_brain -dof 6 -cost corratio --bothscale=2 -omat init.mat
USAGE
    exit 1
}

# -----------------------------------------------------------------------------
# Embedded header-only scaler (from topup_scale.sh / mmorf_scale.sh, T. Hayashi)
# -----------------------------------------------------------------------------
scale_volume() {
    # scale_volume <src> <scale> <dst> : copy src->dst, multiply sform/qform &
    # pixdim1-3 by scale (header only; voxel data untouched; lossless).
    local src="$1" scale="$2" dst="$3"
    ${FSLDIR}/bin/imcp "${src}" "${dst}"
    local new_sform new_qform
    new_sform=$(${FSLDIR}/bin/fslorient -getsform "${dst}" | tr '\n' ' ' \
        | awk -v s="${scale}" '{ for(i=1;i<=12;i++) printf "%.10g ", $i*s; printf "0 0 0 1" }')
    ${FSLDIR}/bin/fslorient -setsform ${new_sform} "${dst}"
    new_qform=$(${FSLDIR}/bin/fslorient -getqform "${dst}" | tr '\n' ' ' \
        | awk -v s="${scale}" '{ for(i=1;i<=12;i++) printf "%.10g ", $i*s; printf "0 0 0 1" }')
    ${FSLDIR}/bin/fslorient -setqform ${new_qform} "${dst}"
    local d old_pix new_pix
    for d in 1 2 3; do
        old_pix=$(${FSLDIR}/bin/fslval "${dst}" "pixdim${d}")
        new_pix=$(awk -v p="${old_pix}" -v s="${scale}" 'BEGIN{ printf "%.10g", p*s }')
        ${FSLDIR}/bin/fslmodhd "${dst}" "pixdim${d}" "${new_pix}"
    done
}

diag_mat() {  # diag_mat <s> <out.mat> : write diag(s,s,s,1) as a FLIRT matrix
    local s="$1" out="$2"
    printf "%s 0 0 0\n0 %s 0 0\n0 0 %s 0\n0 0 0 1\n" "$s" "$s" "$s" > "$out"
}

ne1() { awk -v v="$1" 'BEGIN{ print (v!=1)?1:0 }'; }  # 1 if arg != 1

# -----------------------------------------------------------------------------
# Parse args
# -----------------------------------------------------------------------------
[[ $# -eq 0 ]] && usage
INSCALE=1
REFSCALE=1
AUTOSCALE=0
AS_INMASK=""
AS_REFMASK=""
# Reference human brain volume for --autoscale (as mmorf_scale.sh)
V_HUMAN_REF="${V_HUMAN_REF:-1600000}"

# autoscale_of <image> [mask] -> (V_HUMAN_REF / brain volume)^(1/3); mask, else non-zero voxels
autoscale_of () {
    local img="$1" msk="${2:-}" v src
    if [[ -n "$msk" ]]; then
        v=$("${FSLDIR}/bin/fslstats" "$msk" -V | awk '{print $2}'); src="mask"
    else
        v=$("${FSLDIR}/bin/fslstats" "$img" -l 0 -V | awk '{print $2}'); src="non-zero voxels"
    fi
    awk -v V="$V_HUMAN_REF" -v v="$v" -v s="$src" -v n="$(basename "$img")" 'BEGIN{
        if (v <= 0) { print "ERROR: empty brain volume for " n > "/dev/stderr"; exit 1 }
        printf "    %-34s %10.1f mm3 (%s)\n", n, v, s > "/dev/stderr"
        if (s != "mask")
            print "    [WARN] no mask given for " n " - it must be brain-extracted" > "/dev/stderr"
        printf "%.6f", (V/v)^(1.0/3.0) }'
}
WORKDIR=$(mktemp -d)
trap 'rm -rf "${WORKDIR}"' EXIT

IN=""; REF=""; OMAT=""; OUT=""; INWEIGHT=""; REFWEIGHT=""; INIT=""
MINSAMP=""; ISOXFM=""; WMSEG=""; FMAP=""; FMAPMASK=""
WM_TEXT=()
PASSTHROUGH=()

i=0
ARGS=("$@")
while [[ $i -lt ${#ARGS[@]} ]]; do
    case "${ARGS[$i]}" in
        -in)        IN="${ARGS[$((i+1))]}";        (( i+=2 )) ;;
        -ref)       REF="${ARGS[$((i+1))]}";       (( i+=2 )) ;;
        -omat)        OMAT="${ARGS[$((i+1))]}";        (( i+=2 )) ;;
        # -out and -o both name the output image
        -out|-o)      OUT="${ARGS[$((i+1))]}";         (( i+=2 )) ;;
        # mm values are restated in the scaled world
        -minsampling)  MINSAMP="${ARGS[$((i+1))]}";     (( i+=2 )) ;;
        -applyisoxfm)  ISOXFM="${ARGS[$((i+1))]}";      (( i+=2 )) ;;
        # reference-space images are scaled as -ref
        -wmseg)        WMSEG="${ARGS[$((i+1))]}";       (( i+=2 )) ;;
        -fieldmap)     FMAP="${ARGS[$((i+1))]}";        (( i+=2 )) ;;
        -fieldmapmask) FMAPMASK="${ARGS[$((i+1))]}";    (( i+=2 )) ;;
        # mm coordinate files are not transformed (warned)
        -wmcoords|-wmnorms)
            WM_TEXT+=("${ARGS[$i]}")
            PASSTHROUGH+=("${ARGS[$i]}" "${ARGS[$((i+1))]}"); (( i+=2 )) ;;
        -init)      INIT="${ARGS[$((i+1))]}";      (( i+=2 )) ;;
        -inweight)  INWEIGHT="${ARGS[$((i+1))]}";  (( i+=2 )) ;;
        -refweight) REFWEIGHT="${ARGS[$((i+1))]}"; (( i+=2 )) ;;
        --inscale=*)  INSCALE="${ARGS[$i]#--inscale=}";   (( i+=1 )) ;;
        --refscale=*) REFSCALE="${ARGS[$i]#--refscale=}"; (( i+=1 )) ;;
        --bothscale=*) INSCALE="${ARGS[$i]#--bothscale=}"; REFSCALE="${ARGS[$i]#--bothscale=}"; (( i+=1 )) ;;
        --bothscale)   INSCALE="${ARGS[$((i+1))]}"; REFSCALE="${ARGS[$((i+1))]}"; (( i+=2 )) ;;
        # --scale: old name of --bothscale
        --scale=*)  INSCALE="${ARGS[$i]#--scale=}"; REFSCALE="${ARGS[$i]#--scale=}"; (( i+=1 )) ;;
        --inscale)  INSCALE="${ARGS[$((i+1))]}";   (( i+=2 )) ;;
        --refscale) REFSCALE="${ARGS[$((i+1))]}";  (( i+=2 )) ;;
        --scale)    INSCALE="${ARGS[$((i+1))]}"; REFSCALE="${ARGS[$((i+1))]}"; (( i+=2 )) ;;
        --autoscale)  AUTOSCALE=1; (( i+=1 )) ;;
        --inmask=*)   AS_INMASK="${ARGS[$i]#--inmask=}";   (( i+=1 )) ;;
        --refmask=*)  AS_REFMASK="${ARGS[$i]#--refmask=}"; (( i+=1 )) ;;
        --inmask)     AS_INMASK="${ARGS[$((i+1))]}";       (( i+=2 )) ;;
        --refmask)    AS_REFMASK="${ARGS[$((i+1))]}";      (( i+=2 )) ;;
        -h|--help)  usage ;;
        *)          PASSTHROUGH+=("${ARGS[$i]}");  (( i+=1 )) ;;
    esac
done

# 'auto' only for both sides: the images must be scaled together
case "${INSCALE}:${REFSCALE}" in
    auto:auto) AUTOSCALE=1; INSCALE=1; REFSCALE=1 ;;
    auto:*|*:auto)
        echo "ERROR: only --bothscale=auto is supported here." >&2
        echo "       This wrapper scales the images, so one side alone cannot be" >&2
        echo "       auto-scaled without breaking the size match between them." >&2
        exit 1 ;;
esac

if [ "$AUTOSCALE" = 1 ]; then
    # one factor from the reference brain (mask > weight > non-zero), applied to both sides
    echo "  Auto scale (V_HUMAN_REF=${V_HUMAN_REF}):" >&2
    REFSCALE=$(autoscale_of "$REF" "${AS_REFMASK:-$REFWEIGHT}") || exit 1
    INSCALE="$REFSCALE"
    echo "    -> in x${INSCALE}   ref x${REFSCALE}" >&2
fi

[[ -z "$IN"  ]] && { echo "ERROR: -in is required" >&2;  exit 1; }
[[ -z "$REF" ]] && { echo "ERROR: -ref is required" >&2; exit 1; }

# -----------------------------------------------------------------------------
# Scale images (header only)
# -----------------------------------------------------------------------------
FLIRT_IN="$IN"
FLIRT_REF="$REF"
FLIRT_INWEIGHT="$INWEIGHT"
FLIRT_REFWEIGHT="$REFWEIGHT"

if [ "$(ne1 "$INSCALE")" = 1 ]; then
    echo "  Scaling input header x${INSCALE}..." >&2
    FLIRT_IN="${WORKDIR}/in_scaled"
    scale_volume "$IN" "$INSCALE" "$FLIRT_IN"
    if [[ -n "$INWEIGHT" ]]; then
        FLIRT_INWEIGHT="${WORKDIR}/inweight_scaled"
        scale_volume "$INWEIGHT" "$INSCALE" "$FLIRT_INWEIGHT"
    fi
fi

if [ "$(ne1 "$REFSCALE")" = 1 ]; then
    echo "  Scaling reference header x${REFSCALE}..." >&2
    FLIRT_REF="${WORKDIR}/ref_scaled"
    scale_volume "$REF" "$REFSCALE" "$FLIRT_REF"
    if [[ -n "$REFWEIGHT" ]]; then
        FLIRT_REFWEIGHT="${WORKDIR}/refweight_scaled"
        scale_volume "$REFWEIGHT" "$REFSCALE" "$FLIRT_REFWEIGHT"
    fi
fi

# -----------------------------------------------------------------------------
# Reference-space images and mm values carry the reference scale (voxel, degree,
# second and intensity options are unchanged)
# -----------------------------------------------------------------------------
FLIRT_REFSPACE_ARGS=()
scale_refspace () {   # scale_refspace <flag> <path> <tag>
    local flag="$1" img="$2" tag="$3"
    [[ -z "$img" ]] && return 0
    if [ "$(ne1 "$REFSCALE")" = 1 ]; then
        scale_volume "$img" "$REFSCALE" "${WORKDIR}/${tag}_scaled"
        FLIRT_REFSPACE_ARGS+=("$flag" "${WORKDIR}/${tag}_scaled")
    else
        FLIRT_REFSPACE_ARGS+=("$flag" "$img")
    fi
}
scale_refspace -wmseg        "$WMSEG"    wmseg
scale_refspace -fieldmap     "$FMAP"     fmap
scale_refspace -fieldmapmask "$FMAPMASK" fmapmask

FLIRT_MM_ARGS=()
if [[ -n "$MINSAMP" ]]; then
    FLIRT_MM_ARGS+=(-minsampling "$(awk -v v="$MINSAMP" -v s="$REFSCALE" 'BEGIN{printf "%.10g", v*s}')")
fi
if [[ -n "$ISOXFM" ]]; then
    FLIRT_MM_ARGS+=(-applyisoxfm "$(awk -v v="$ISOXFM" -v s="$REFSCALE" 'BEGIN{printf "%.10g", v*s}')")
fi
if [ ${#WM_TEXT[@]} -gt 0 ] && { [ "$(ne1 "$INSCALE")" = 1 ] || [ "$(ne1 "$REFSCALE")" = 1 ]; }; then
    echo "  [WARN] ${WM_TEXT[*]} hold coordinates in mm and are passed through" >&2
    echo "         unchanged; they will not match the scaled images." >&2
fi

# -----------------------------------------------------------------------------
# Scale -init into the scaled space:  M_scaled = D(refscale) . M_orig . D(1/inscale)
# -----------------------------------------------------------------------------
FLIRT_INIT_ARG=()
if [[ -n "$INIT" ]]; then
    [[ -f "$INIT" ]] || { echo "ERROR: -init matrix not found: $INIT" >&2; exit 1; }
    FLIRT_INIT="$INIT"
    if [ "$(ne1 "$INSCALE")" = 1 ] || [ "$(ne1 "$REFSCALE")" = 1 ]; then
        echo "  Scaling -init into the scaled space..." >&2
        diag_mat "$REFSCALE" "${WORKDIR}/d_ref.mat"
        INVIN=$(awk -v s="$INSCALE" 'BEGIN{ printf "%.10g", 1.0/s }')
        diag_mat "$INVIN" "${WORKDIR}/d_invin.mat"
        ${FSLDIR}/bin/convert_xfm -omat "${WORKDIR}/init_s1.mat" -concat "$INIT" "${WORKDIR}/d_invin.mat"
        ${FSLDIR}/bin/convert_xfm -omat "${WORKDIR}/init_scaled.mat" -concat "${WORKDIR}/d_ref.mat" "${WORKDIR}/init_s1.mat"
        FLIRT_INIT="${WORKDIR}/init_scaled.mat"
    fi
    FLIRT_INIT_ARG=(-init "$FLIRT_INIT")
fi

# -----------------------------------------------------------------------------
# Build optional args and run FLIRT
# -----------------------------------------------------------------------------
FLIRT_OMAT_ARG=()
FLIRT_OUT_ARG=()
FLIRT_WEIGHT_ARGS=()
[[ -n "$OMAT" ]] && FLIRT_OMAT_ARG=(-omat "${WORKDIR}/out.mat")
[[ -n "$OUT"  ]] && FLIRT_OUT_ARG=(-out "${WORKDIR}/out_warped")
[[ -n "$FLIRT_INWEIGHT"  ]] && FLIRT_WEIGHT_ARGS+=(-inweight  "$FLIRT_INWEIGHT")
[[ -n "$FLIRT_REFWEIGHT" ]] && FLIRT_WEIGHT_ARGS+=(-refweight "$FLIRT_REFWEIGHT")

${FSLDIR}/bin/flirt \
    -in  "$FLIRT_IN" \
    -ref "$FLIRT_REF" \
    "${FLIRT_OMAT_ARG[@]+"${FLIRT_OMAT_ARG[@]}"}" \
    "${FLIRT_OUT_ARG[@]+"${FLIRT_OUT_ARG[@]}"}" \
    "${FLIRT_INIT_ARG[@]+"${FLIRT_INIT_ARG[@]}"}" \
    "${FLIRT_WEIGHT_ARGS[@]+"${FLIRT_WEIGHT_ARGS[@]}"}" \
    "${FLIRT_REFSPACE_ARGS[@]+"${FLIRT_REFSPACE_ARGS[@]}"}" \
    "${FLIRT_MM_ARGS[@]+"${FLIRT_MM_ARGS[@]}"}" \
    "${PASSTHROUGH[@]+"${PASSTHROUGH[@]}"}"

# -----------------------------------------------------------------------------
# Output matrix, corrected to original space:
#   M_orig = D(1/refscale) . M_scaled . D(inscale)
# -----------------------------------------------------------------------------
if [[ -n "$OMAT" ]]; then
    [[ -f "${WORKDIR}/out.mat" ]] || { echo "ERROR: FLIRT failed - matrix not produced" >&2; exit 1; }
    diag_mat "$INSCALE" "${WORKDIR}/d_in.mat"
    INVREF=$(awk -v s="$REFSCALE" 'BEGIN{ printf "%.10g", 1.0/s }')
    diag_mat "$INVREF" "${WORKDIR}/d_invref.mat"
    # step1 = M_scaled . D(inscale) ;  M_orig = D(1/refscale) . step1
    ${FSLDIR}/bin/convert_xfm -omat "${WORKDIR}/step1.mat" -concat "${WORKDIR}/out.mat" "${WORKDIR}/d_in.mat"
    ${FSLDIR}/bin/convert_xfm -omat "$OMAT"                -concat "${WORKDIR}/d_invref.mat" "${WORKDIR}/step1.mat"
fi

# -----------------------------------------------------------------------------
# Output image back to the original geometry: copy the -ref geometry when on the
# reference grid, else divide the header by the reference scale (-applyisoxfm, -noresample)
# -----------------------------------------------------------------------------
if [[ -n "$OUT" ]]; then
    ${FSLDIR}/bin/imtest "${WORKDIR}/out_warped" | grep -q 1 \
        || { echo "ERROR: FLIRT failed - out not produced" >&2; exit 1; }
    ${FSLDIR}/bin/imcp "${WORKDIR}/out_warped" "$OUT"
    if [ "$(ne1 "$REFSCALE")" = 1 ]; then
        same_grid=1
        for d in 1 2 3; do
            [ "$(${FSLDIR}/bin/fslval "$OUT" "dim${d}")" \
              = "$(${FSLDIR}/bin/fslval "$REF" "dim${d}")" ] || same_grid=0
        done
        if [ "$same_grid" = 1 ]; then
            ${FSLDIR}/bin/fslcpgeom "$REF" "$OUT"
        else
            echo "  Output is not on the reference grid; dividing its header by ${REFSCALE}..." >&2
            INVREFS=$(awk -v s="$REFSCALE" 'BEGIN{ printf "%.10g", 1.0/s }')
            scale_volume "$OUT" "$INVREFS" "${WORKDIR}/out_fixed"
            ${FSLDIR}/bin/imcp "${WORKDIR}/out_fixed" "$OUT"
        fi
    fi
fi

echo "  Done$([ -n "$OMAT" ] && echo ": $OMAT")" >&2
