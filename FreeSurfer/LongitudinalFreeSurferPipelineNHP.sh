#!/bin/bash

#~ND~FORMAT~MARKDOWN~
#~ND~START~
#
# # LongitudinalFreeSurferPipelineNHP.sh
#
# Longitudinal FreeSurfer (FS6 and FS7+) for NHP: within-subject template (base) and longitudinal timepoints (long)
# from timepoints processed cross-sectionally by FreeSurferPipelineNHP.sh with the same FreeSurfer major version.
# The FS6/FS7 split is the same as in FreeSurferPipelineNHP.sh: FS6 runs the legacy stream (recon-all.v6.hiresNHP,
# a single -white by mris_make_surfaces, -conf2hires on the timepoints), FS7+ the -hires one (recon-all.v7.NHP,
# mris_autodet_gwstats/-autodetgwstats, -white-preaparc, mris_place_surface, optional -high-myelin). Like
# FreeSurferPipelineNHP.sh, all
# FreeSurfer processing is done in the scaled space (<Session>/T1w/<Session>_scaled): the NHP replacements of the
# recon-all steps (IntensityCorNHP, PreFS-mask skull strip, FNIRT-based GCA registration, SubcortSegmentNHP, species
# avgcurv, gray/white statistics settings, -hires surfaces, optional high-myelin) are applied to the base and to
# the timepoints; the remaining steps are recon-all -base/-long of the version's NHP recon-all.
#
# Folders follow the HCP longitudinal convention (LongitudinalFreeSurferPipeline.sh):
#   base:      <StudyFolder>/<Subject>.long.<Template>/T1w/<Template>
#   timepoint: <StudyFolder>/<Session>.long.<Template>/T1w/<Session>.long.<Template>
# The outputs of this script are in the scaled space; the rescale to native space and the FSFinish steps are a
# separate stage (to do).
#
# ## Author(s)
#
# * Takuya Hayashi, RIKEN Center for Biosystems Dynamics Research (2026)
#
# ## License
#
# See the [LICENSE](https://github.com/Washington-University/Pipelines/blob/master/LICENSE.md) file
#
#~ND~END~

set -eu

pipedirguessed=0
if [[ "${HCPPIPEDIR:-}" == "" ]]
then
    pipedirguessed=1
    export HCPPIPEDIR="$(dirname -- "$0")/.."
fi

source "${HCPPIPEDIR}/global/scripts/debug.shlib" "$@"         # Debugging functions; also sources log.shlib
source "$HCPPIPEDIR/global/scripts/newopts.shlib" "$@"
source "${HCPPIPEDIR}/global/scripts/fs_version.shlib"      # Provides validate_freesurfer_version

opts_SetScriptDescription "Longitudinal FreeSurfer (FS6/FS7+) for NHP: base and timepoints in the scaled space"

opts_AddMandatory '--path' 'StudyFolder' 'path' "study folder containing the cross-sectional sessions"
opts_AddMandatory '--subject' 'SubjectID' 'subject' "subject ID (the base folder is <path>/<subject>.long.<template>)"
opts_AddMandatory '--sessions' 'Sessions' 'sessions' "@ separated list of the cross-sectional session (timepoint) IDs"
opts_AddMandatory '--longitudinal-template' 'TemplateID' 'template-id' "longitudinal template (base) ID"
opts_AddMandatory '--species' 'Species' 'species' "species (as in SetUpSPECIES.sh / SetUpFSNHP.sh)"
opts_AddMandatory '--scale-factor' 'ScaleFactor' 'number' "brain scale factor (BrainScaleFactor in SetUpSPECIES.sh), as used for the sessions"
opts_AddOptional '--high-myelin' 'HighMyelin' 'factor' "high-myelin white-surface correction (FS7+ only, ignored under FS6): NONE (default), AUTO (recommended species factor HighMyelinFactor of SetUpFSNHP.sh) or a factor" "NONE"
opts_AddOptional '--use-T2w' 'UseT2wString' 'boolean' "use the T2w for the pial refinement (default TRUE)" "TRUE"
opts_AddOptional '--long-gwstats' 'LongGWStats' 'CROSS|BASE|LONG' "FS7+ only (ignored under FS6, whose mris_make_surfaces writes no autodet.gw.stats). Gray/white statistics (surf/autodet.gw.stats.?h.dat) for the white/pial of the timepoints: CROSS (default) the timepoint's cross-sectional ones (each scan's contrast; for protocol/scanner changes and harmonized studies), BASE the template's (same thresholds for all timepoints; same protocol), LONG FreeSurfer's (re-estimated around ?h.orig = the template white, which overestimates gray_mean and thins the cortex)" "CROSS"
opts_AddOptional '--start-stage' 'StartStage' 'stage' "TEMPLATE (default), TEMPLATEPIAL (resume the template at its pial), TIMEPOINTS or NATIVE" "TEMPLATE"
opts_AddOptional '--end-stage' 'EndStage' 'stage' "TEMPLATE, TIMEPOINTS or NATIVE (default)" "NATIVE"

opts_ParseArguments "$@"

if ((pipedirguessed)); then
    log_Err_Abort "HCPPIPEDIR is not set, you must first source your edited copy of Examples/Scripts/SetUpHCPPipeline.sh"
fi
opts_ShowValues
UseT2w=$(opts_StringToBool "$UseT2wString")

validate_freesurfer_version
if [[ ${freesurfer_primary_version} -lt 6 ]]; then
    log_Err_Abort "LongitudinalFreeSurferPipelineNHP.sh needs FreeSurfer 6 or later (found ${freesurfer_version})"
fi
# Same version split as FreeSurferPipelineNHP.sh. FS6 has neither mris_autodet_gwstats nor mris_place_surface,
# so the gray/white statistics and the T2 pial refinement go through mris_make_surfaces (-white, -T2pial) and
# conf2hiresNHP instead. - TH 2026
use_fs6=0
RECONALL_NHP=recon-all.v7.NHP
if [[ ${freesurfer_primary_version} -eq 6 ]]; then
    use_fs6=1
    RECONALL_NHP=recon-all.v6.hiresNHP
    # longmc is not in the FS6 distribution at all; recon-all.v6.hiresNHP and conf2hiresNHP are ours
    if [[ -z "$(which $RECONALL_NHP || true)" || -z "$(which conf2hiresNHP || true)" || -z "$(which longmc || true)" ]]; then
        export PATH="${HCPPIPEDIR}/FreeSurfer/custom:${PATH}"
        log_Warn "recon-all.v6.hiresNHP, conf2hiresNHP or longmc not on the PATH;"
        log_Warn "added ${HCPPIPEDIR}/FreeSurfer/custom to the beginning of the PATH."
    fi
fi
log_Msg "NHP recon-all: ${RECONALL_NHP} (FreeSurfer ${freesurfer_version})"
export FS_V8_XOPTS=0
PipelineScripts=${HCPPIPEDIR_FS}
ScaleSuffixLong=_scaled   # suffix RescaleVolumeAndSurfaceNHP.sh leaves the scaled subject under

set +u   # SetUpFSNHP.sh is not written for set -u
source "$HCPPIPEDIR"/FreeSurfer/custom/SetUpFSNHP.sh "$Species" 0 0 "$ScaleFactor" > /dev/null
set -u

if [[ "$HighMyelin" == "AUTO" ]]; then HighMyelin="${HighMyelinFactor:-NONE}"; fi
if ((use_fs6)) && [[ -n "$HighMyelin" && "$HighMyelin" != "NONE" ]]; then
    log_Warn "--high-myelin is FS7 only (FS6 conf2hiresNHP has no high-myelin support); ignoring"
    HighMyelin=NONE
fi
high_myelin_args=()
if [[ -n "$HighMyelin" && "$HighMyelin" != "NONE" ]]; then
    high_myelin_args=(-high-myelin "$HighMyelin")
    [[ -n "${HighMyelinLabelDir:-}" ]] && high_myelin_args+=(-high-myelin-label-dir "$HighMyelinLabelDir")
fi
log_Msg "high-myelin: ${HighMyelin}"

Sessions=(${Sessions//@/ })
if (( ${#Sessions[@]} < 2 )); then log_Err_Abort "need two or more sessions (--sessions=a@b...)"; fi
LongDIR="$StudyFolder/$SubjectID.long.$TemplateID/T1w"     # SUBJECTS_DIR of the base and of the timepoints
BaseDIR="$LongDIR/$TemplateID"
mkdir -p "$LongDIR"
LF="$LongDIR/LongitudinalFreeSurferPipelineNHP.log"

base_from_pial=0
case "$LongGWStats" in CROSS|BASE|LONG) ;; *) log_Err_Abort "unknown --long-gwstats $LongGWStats" ;; esac
# FS6 places the white surface with mris_make_surfaces, which has no surf/autodet.gw.stats.?h.dat to choose
if ((use_fs6)) && [[ "$LongGWStats" != CROSS ]]; then
    log_Warn "--long-gwstats=$LongGWStats is FS7 only (FS6 mris_make_surfaces writes no autodet.gw.stats); ignoring"
fi
case "$StartStage" in TEMPLATE) start_stage=0 ;; TEMPLATEPIAL) start_stage=0; base_from_pial=1 ;; TIMEPOINTS) start_stage=1 ;; NATIVE) start_stage=2 ;; *) log_Err_Abort "unknown --start-stage $StartStage" ;; esac
case "$EndStage" in TEMPLATE) end_stage=0 ;; TIMEPOINTS) end_stage=1 ;; NATIVE) end_stage=2 ;; *) log_Err_Abort "unknown --end-stage $EndStage" ;; esac

run() {
    echo -e "$(date)\n#===============================\n$*\n" |& tee -a "$LF"
    "$@" |& tee -a "$LF"
    local rc=${PIPESTATUS[0]}
    [ $rc = 0 ] || log_Err_Abort "failed (rc=$rc): $*"
}

# expert options for recon-all (same species settings as FreeSurferPipelineNHP.sh)
XOPTS="$LongDIR/$TemplateID.expert.opts"
rm -f "$XOPTS"
# FS6 places the surfaces with mris_make_surfaces, FS7 with mris_place_surface (no expert entry of its own)
xcmds=(mri_normalize mri_segment mri_fill mris_inflate1 mris_inflate2 mris_smooth mris_register)
((use_fs6)) && xcmds+=(mris_make_surfaces bbregister)
for cmd in "${xcmds[@]}"; do
    cmd_args=${cmd}_args
    if [[ -n "${!cmd_args:-}" ]]; then echo "$cmd ${!cmd_args}" >> "$XOPTS"; fi
done
if ((use_fs6)); then
    # conf2hiresNHP settings of SetUpFSNHP.sh, exactly as FreeSurferPipelineNHP.sh assembles them
    c2hxopts=""
    [[ -n "${T1normSigma:-}" ]]               && c2hxopts+=" --t1norm-sigma ${T1normSigma}"
    [[ -n "${T2normSigma:-}" ]]               && c2hxopts+=" --t2norm-sigma ${T2normSigma}"
    [[ -n "${VariableSigma:-}" ]]             && c2hxopts+=" --variablesigma ${VariableSigma}"
    [[ -n "${PialSigma:-}" ]]                 && c2hxopts+=" --psigma ${PialSigma}"
    [[ -n "${WhiteSigma:-}" ]]                && c2hxopts+=" --wsigma ${WhiteSigma}"
    [[ -n "${SmoothNiter:-}" ]]               && c2hxopts+=" --smooth ${SmoothNiter}"
    [[ -n "${NSigmaAbove:-}" ]]               && c2hxopts+=" --nsigma_above ${NSigmaAbove}"
    [[ -n "${NSigmaBelow:-}" ]]               && c2hxopts+=" --nsigma_below ${NSigmaBelow}"
    [[ -n "${WMProjAbs:-}" ]]                 && c2hxopts+=" --wm-proj-abs ${WMProjAbs}"
    [[ -n "${WMSeg_wlo:-}" ]]                 && c2hxopts+=" --wlo ${WMSeg_wlo}"
    [[ -n "${WMSeg_ghi:-}" ]]                 && c2hxopts+=" --ghi ${WMSeg_ghi}"
    [[ -n "${MIN_GRAY_AT_WHITE_BORDER:-}" ]]  && c2hxopts+=" --min_gray_at_white_border ${MIN_GRAY_AT_WHITE_BORDER}"
    [[ -n "${MAX_GRAY_AT_CSF_BORDER:-}" ]]    && c2hxopts+=" --max_gray_at_csf_border ${MAX_GRAY_AT_CSF_BORDER}"
    [[ -n "${MIN_GRAY_AT_CSF_BORDER:-}" ]]    && c2hxopts+=" --min_gray_at_csf_border ${MIN_GRAY_AT_CSF_BORDER}"
    [[ -n "${MAX_GRAY:-}" ]]                  && c2hxopts+=" --max_gray ${MAX_GRAY}"
    [[ -n "${MAX_CSF:-}" ]]                   && c2hxopts+=" --max_csf ${MAX_CSF}"
    [[ -n "${SmoothNiterPial:-}" ]]           && c2hxopts+=" --smoothpial ${SmoothNiterPial}"
    [[ -n "${MaxThickness:-}" ]]              && c2hxopts+=" --max ${MaxThickness}"
    [[ "${CopyBiasFromConf:-}" == "TRUE" ]]   && c2hxopts+=" --copy-bias-from-conf"
    if [[ -n "$c2hxopts" ]]; then
        log_Msg "conf2hiresNHP expert opts:$c2hxopts"
        echo "conf2hiresNHP $c2hxopts" >> "$XOPTS"
    fi
else
    [[ -n "${FS7_BBRArgs:-}" && -z "${bbregister_args:-}" ]] && echo "bbregister ${FS7_BBRArgs}" >> "$XOPTS"
fi
touch "$XOPTS"
RA=("$RECONALL_NHP" -sd "$LongDIR" -expert "$XOPTS" -xopts-overwrite)
if ((! use_fs6)); then
    RA+=(-hires)                                              # FS6 reaches the hires input through -conf2hires
    [[ -n "${FS7_MaxThickness:-}" ]] && RA+=(-max-thickness "$FS7_MaxThickness")
fi
if [[ -n "${GCSdir:-}" && -n "${GCS:-}" ]]; then RA_GCS=(-gcs-dir "$GCSdir" -gcs "$GCS"); else RA_GCS=(); fi

# ---- timepoints: the scaled cross-sectional FS7 subjects ----------------------------------------------------------
TPargs=()
for s in "${Sessions[@]}"; do
    cross="$StudyFolder/$s/T1w/${s}_scaled"
    [ -d "$cross" ] || log_Err_Abort "$cross not found (run FreeSurferPipelineNHP.sh for $s first, with the same FreeSurfer major version)"
    for f in mri/norm.mgz mri/orig.mgz mri/brainmask.mgz mri/wm.mgz surf/lh.white surf/rh.white; do
        [ -e "$cross/$f" ] || log_Err_Abort "missing $cross/$f"
    done
    stamp=$(cat "$cross"/scripts/build-stamp.txt 2>/dev/null || true)
    if ((use_fs6)); then
        [[ "$stamp" =~ -6\.[0-9]+\.[0-9]+ ]] || log_Err_Abort "$s was not processed with FreeSurfer 6 ($stamp); the longitudinal run must use the same major version as the cross-sectional one"
    else
        [[ "$stamp" =~ -[7-9]\.[0-9]+\.[0-9]+ ]] || log_Err_Abort "$s was not processed with FreeSurfer 7+ ($stamp); re-run it cross-sectionally with FS7"
    fi
    ln -sfn "$cross" "$LongDIR/$s"
    TPargs+=(-tp "$s")
done

# ---- helpers ------------------------------------------------------------------------------------------------------
# NHP replacement of -nuintensitycor (IntensityCorNHP.sh) with a given brain mask
nhp_nu() {   # <subjdir> <mask.mgz>
    local d=$1 mask=$2
    run mri_binarize --i "$mask" --min 1 --o "$d"/mri/brainmask.conf.mgz
    run "$PipelineScripts"/IntensityCorNHP.sh --input "$d"/mri/orig.mgz --brainmask "$d"/mri/brainmask.conf.mgz --output "$d"/mri/nu.mgz \
        --type T1 --method "${IntensityCor:-FAST}" --smoothing "${BiasFieldFastSmoothingSigma:-20}" --strongbias "${StrongBias:-FALSE}"
}
# transfer the voxels set to 255 (WM skeleton, manual fills) of another wm.mgz, mapped with an LTA
transfer_wm255() {   # <subjdir> <src wm.mgz> <lta src->subj>
    local d=$1 src=$2 lta=$3
    run mri_vol2vol --mov "$src" --targ "$d"/mri/wm.mgz --lta "$lta" --nearest --o "$d"/mri/wm.transfer.mgz
    run mri_mask -transfer 255 "$d"/mri/wm.mgz "$d"/mri/wm.transfer.mgz "$d"/mri/wm.mgz
    rm -f "$d"/mri/wm.transfer.mgz
}
species_gwstats() {   # <subjid>
    run "$PipelineScripts"/AutoDetGWStatsNHP.sh "$LongDIR" "$1" "${FS7_AutoDetVariableSigma:-NONE}" ${FS7_AutoDetArgs:-}
}
t1w_any="$StudyFolder/${Sessions[0]}/T1w/T1w_acpc_dc_restore.nii.gz"   # only for the SubcortSegmentNHP interface
real2fs="$StudyFolder/${Sessions[0]}/T1w/xfms/real2fs.world.mat"

# ---- TEMPLATE (base) ----------------------------------------------------------------------------------------------
if (( start_stage <= 0 && end_stage >= 0 )); then
    log_Msg "Template $TemplateID from ${Sessions[*]}"
    RB=("${RA[@]}" -base "$TemplateID" "${TPargs[@]}")
  if ((! base_from_pial)); then
    rm -rf "$BaseDIR"
    run "${RB[@]}" -base-init -motioncor                         # rca-base-init: orig, norm_template, brainmask_template, LTAs

    nhp_nu "$BaseDIR" "$BaseDIR"/mri/brainmask_template.mgz
    run "${RB[@]}" -normalization
    run mri_mask "$BaseDIR"/mri/T1.mgz "$BaseDIR"/mri/brainmask_template.mgz "$BaseDIR"/mri/brainmask.mgz   # union of the timepoint masks
    run "$PipelineScripts"/Conf2GCAReg_FNIRTbasedNHP.sh "$LongDIR" "$TemplateID" "$GCAdir/$GCA"
    run "${RB[@]}" -calabel -gca-dir "$GCAdir" -gca "$GCA" -normalization2 -maskbfs

    # wm: NHP segmentation, plus the 255 voxels (WM skeleton, edits) of every timepoint
    run "$PipelineScripts"/SubcortSegmentNHP.sh "$LongDIR" "$TemplateID" "$t1w_any" NONE "$real2fs" ${mri_segment_args:-}
    for s in "${Sessions[@]}"; do
        transfer_wm255 "$BaseDIR" "$LongDIR/$s/mri/wm.mgz" "$BaseDIR/mri/transforms/${s}_to_${TemplateID}.lta"
    done

    if ((use_fs6)); then
        # FS6 mris_make_surfaces does white in the single -white step and writes no autodet.gw.stats
        run "${RB[@]}" -fill -tessellate -smooth1 -inflate1 -qsphere -fix
        run "${RB[@]}" -white -smooth2 -inflate2 -curvHK -sphere -surfreg \
            -avgcurvtifpath "$GCAdir" -avgcurvtif "$AvgCurvTif" -jacobian_white -cortparc "${RA_GCS[@]}"
    else
        run "${RB[@]}" -fill -tessellate -smooth1 -inflate1 -qsphere -fix -autodetgwstats
        species_gwstats "$TemplateID"
        run "${RB[@]}" "${high_myelin_args[@]}" -white-preaparc -cortex-label -white -smooth2 -inflate2 -curvHK -sphere -surfreg \
            -avgcurvtifpath "$GCAdir" -avgcurvtif "$AvgCurvTif" -jacobian_white -cortparc "${RA_GCS[@]}"
    fi

  fi   # ! base_from_pial
    # T2 for the pial refinement: mean of the timepoint T2 (normalized, masked) in the template space.
    # recon-all refuses T2/FLAIR with -base, so the T1 pial is made by recon-all and the T2 refinement is the
    # FS7 recon-all T2pial placement run directly (mris_place_surface --mmvol)
    base_t2=0
    if ((UseT2w)); then
        t2list=()
        for s in "${Sessions[@]}"; do
            if [ -e "$LongDIR/$s/mri/T2.mgz" ]; then
                run mri_vol2vol --mov "$LongDIR/$s/mri/T2.mgz" --targ "$BaseDIR"/mri/orig.mgz \
                    --lta "$BaseDIR/mri/transforms/${s}_to_${TemplateID}.lta" --cubic --o "$BaseDIR/mri/T2.$s.mgz"
                t2list+=("$BaseDIR/mri/T2.$s.mgz")
            fi
        done
        if (( ${#t2list[@]} > 0 )); then
            run mri_concat "${t2list[@]}" --mean --o "$BaseDIR"/mri/T2.mgz
            rm -f "${t2list[@]}"
            base_t2=1
        fi
    fi
    if ((use_fs6)); then
        # recon-all.v6.hiresNHP has no "do not use T2 or FLAIR when creating the longitudinal base image"
        # guard (recon-all.v7.NHP does), and its -T2pial block skips its own registration/normalization
        # when mri/T2.mgz already exists - which is exactly the mean T2 we just put in the template space.
        # -conf2hires is not supported for the base in FS6, as in LongitudinalFreeSurferPipeline.sh. - TH 2026
        base_pial=(-pial)
        ((base_t2)) && base_pial+=(-T2pial)
        run "${RB[@]}" "${base_pial[@]}"
    else
    run "${RB[@]}" -pial
    if ((base_t2)); then
        pushd "$BaseDIR"/mri > /dev/null
        for hemi in lh rh; do
            run mris_place_surface --adgws-in ../surf/autodet.gw.stats.$hemi.dat --seg aseg.presurf.mgz --wm wm.mgz --threads 1 \
                --invol brain.finalsurfs.mgz --$hemi --i ../surf/$hemi.pial.T1 --o ../surf/$hemi.pial.T2 --pial --nsmooth 0 \
                --rip-label ../label/$hemi.cortex+hipamyg.label --pin-medial-wall ../label/$hemi.cortex.label \
                --white-surf ../surf/$hemi.white --aparc ../label/$hemi.aparc.annot --repulse-surf ../surf/$hemi.white --mmvol T2.mgz T2
            ln -sf $hemi.pial.T2 ../surf/$hemi.pial
            run mris_place_surface --curv-map ../surf/$hemi.pial 2 10 ../surf/$hemi.curv.pial
            run mris_place_surface --area-map ../surf/$hemi.pial ../surf/$hemi.area.pial
            run mris_place_surface --thickness ../surf/$hemi.white ../surf/$hemi.pial 20 5 ../surf/$hemi.thickness
            (cd ../surf && run mris_calc -o $hemi.area.mid $hemi.area add $hemi.area.pial && run mris_calc -o $hemi.area.mid $hemi.area.mid div 2)
        done
        popd > /dev/null
    fi
    fi   # use_fs6
    run "${RB[@]}" -cortribbon
    # the timepoints (rca-long-tp-init) start from the base aseg.mgz, which the NHP stream does not make;
    # use aseg.auto.mgz as RescaleVolumeAndSurfaceNHP.sh does for cross-sectional subjects
    [ -e "$BaseDIR"/mri/aseg.mgz ] || cp "$BaseDIR"/mri/aseg.auto.mgz "$BaseDIR"/mri/aseg.mgz
    log_Msg "Template $TemplateID done"
fi

# a native stage already ran: the scaled template is <Template>_scaled; the timepoints need it as <Template>
if (( start_stage <= 1 && end_stage >= 1 )) && [ -d "$LongDIR/${TemplateID}_scaled" ]; then
    log_Msg "restoring the scaled template from ${TemplateID}_scaled"
    rm -rf "$BaseDIR"; mv "$LongDIR/${TemplateID}_scaled" "$BaseDIR"
fi

# ---- TIMEPOINTS (long) --------------------------------------------------------------------------------------------
if (( start_stage <= 1 && end_stage >= 1 )); then
    for s in "${Sessions[@]}"; do
        L="$s.long.$TemplateID"
        LD="$LongDIR/$L"
        log_Msg "Timepoint $L"
        RL=("${RA[@]}" -long "$s" "$TemplateID")
        rm -rf "$LD"
        run "${RL[@]}" -motioncor                                  # rca-long-tp-init + longmc: cross orig in the template space

        nhp_nu "$LD" "$BaseDIR"/mri/brainmask.mgz
        run "${RL[@]}" -normalization -skullstrip                   # brainmask from the base
        run "$PipelineScripts"/Conf2GCAReg_FNIRTbasedNHP.sh "$LongDIR" "$L" "$GCAdir/$GCA"
        run "${RL[@]}" -calabel -gca-dir "$GCAdir" -gca "$GCA" -normalization2 -maskbfs

        run "$PipelineScripts"/SubcortSegmentNHP.sh "$LongDIR" "$L" "$t1w_any" NONE "$real2fs" ${mri_segment_args:-}
        transfer_wm255 "$LD" "$LongDIR/$s/mri/wm.mgz" "$BaseDIR/mri/transforms/${s}_to_${TemplateID}.lta"

        if ((use_fs6)); then
            run "${RL[@]}" -fill
            run "${RL[@]}" -white -smooth2 -inflate2 -curvHK -sphere -surfreg -jacobian_white -cortparc "${RA_GCS[@]}"
        else
        run "${RL[@]}" -fill -autodetgwstats
        case "$LongGWStats" in
            LONG)  species_gwstats "$L" ;;
            CROSS) for hemi in lh rh; do cp "$LongDIR/$s/surf/autodet.gw.stats.$hemi.dat" "$LD/surf/autodet.gw.stats.$hemi.dat"; done ;;
            BASE)  for hemi in lh rh; do cp "$BaseDIR/surf/autodet.gw.stats.$hemi.dat" "$LD/surf/autodet.gw.stats.$hemi.dat"; done ;;
        esac
        log_Msg "gray/white statistics of $L: $LongGWStats"
        run "${RL[@]}" "${high_myelin_args[@]}" -white-preaparc -cortex-label -white -smooth2 -inflate2 -curvHK -sphere -surfreg \
            -jacobian_white -cortparc "${RA_GCS[@]}"
        fi

        pialflags=(-cortribbon -pial)
        if ((UseT2w)) && [[ -e "$LongDIR/$s/mri/orig/T2raw.mgz" && -e "$LongDIR/$s/mri/transforms/T2raw.lta" ]]; then
            # T2: cross registration (T2raw -> cross orig) then cross -> template; normalized with the new white
            run mri_concatenate_lta "$LongDIR/$s/mri/transforms/T2raw.lta" "$BaseDIR/mri/transforms/${s}_to_${TemplateID}.lta" "$LD"/mri/transforms/T2raw_to_long.lta
            pushd "$LD"/mri > /dev/null
            run mri_convert -odt float -at transforms/T2raw_to_long.lta -rt cubic -ns 1 -rl orig.mgz "$LongDIR/$s/mri/orig/T2raw.mgz" T2.prenorm.mgz
            mri_normalize -sigma 0.5 -nonmax_suppress 0 -min_dist 1 -aseg aseg.presurf.mgz \
                -surface ../surf/lh.white identity.nofile -surface ../surf/rh.white identity.nofile T2.prenorm.mgz T2.norm.mgz |& tee -a "$LF" || true
            [ -e T2.norm.mgz ] || log_Err_Abort "$LD/mri/T2.norm.mgz not created"
            run mri_mask -T 1 T2.norm.mgz brain.finalsurfs.mgz T2.mgz
            popd > /dev/null
            pialflags+=(-T2pial)
        fi
        # FS6 places the hires white/pial with conf2hiresNHP (-conf2hires), which also takes over the
        # T2 refinement from recon-all's own -T2pial block; this is the cross-sectional FS6 route and the
        # one LongitudinalFreeSurferPipeline.sh uses for the timepoints.
        ((use_fs6)) && pialflags+=(-conf2hires)
        run "${RL[@]}" "${pialflags[@]}"
        log_Msg "Timepoint $L done"
    done
fi

# ---- NATIVE: rescale the base and the timepoints to the native space, FSFinish steps --------------------------------
# The NHP scaling is a pure scale S about the world origin (xfms/real2fs.world.mat, the same for all sessions), so the
# native template-space images are the FS ones with the sform divided by S (no resampling): rawavg (the PreFS
# bias-corrected T1w mapped to the template by longmc / rca-base-init) and the T2 (timepoint: T2raw mapped with the
# cross registration; base: mean of the timepoint T2). RescaleVolumeAndSurfaceNHP.sh then makes the native FS
# subject as for a cross-sectional run, keeping the scaled one as <id>_scaled.
unscale() {   # <in.mgz> <out.nii.gz>
    local tmp="${2%.nii.gz}"_scaledtmp.nii.gz
    run mri_convert "$1" "$tmp"
    run "$HCPPIPEDIR"/global/scripts/ScaleVolumeNHP.sh "$tmp" "$(echo "1 / $ScaleFactor" | bc -l)" "$2"
    rm -f "$tmp"
}
native_one() {   # <FS subject id in LongDIR> <native T1w folder> <T2 in the scaled subject, relative path>
    local id=$1 T1wDir=$2 t2rel=$3 d="$LongDIR/$1" t2src=NONE
    # a previous (interrupted) rescale left the scaled subject as <id>_scaled: it is the source, restore it
    if [ -d "$LongDIR/${id}_scaled" ] ; then
        rm -rf "$d"
        mv "$LongDIR/${id}_scaled" "$d"
    fi
    if ((UseT2w)) && [ -e "$d/$t2rel" ]; then t2src="$d/$t2rel"; fi
    mkdir -p "$T1wDir"/xfms
    cp -p "$real2fs" "$T1wDir"/xfms/real2fs.world.mat
    local t1src="$d"/mri/rawavg.mgz
    [ -e "$t1src" ] || t1src="$d"/mri/orig.mgz
    unscale "$t1src" "$T1wDir"/T1w_acpc_dc_restore.nii.gz
    unscale "$d"/mri/brainmask.mgz "$T1wDir"/brainmask_fs_unscaled.nii.gz
    run fslmaths "$T1wDir"/brainmask_fs_unscaled.nii.gz -bin "$T1wDir"/brainmask_fs.nii.gz
    run applywarp --interp=nn -i "$T1wDir"/brainmask_fs.nii.gz -r "$T1wDir"/T1w_acpc_dc_restore.nii.gz --premat="$FSLDIR"/etc/flirtsch/ident.mat -o "$T1wDir"/brainmask_fs.nii.gz
    run fslmaths "$T1wDir"/T1w_acpc_dc_restore.nii.gz -mas "$T1wDir"/brainmask_fs.nii.gz "$T1wDir"/T1w_acpc_dc_restore_brain.nii.gz
    rm -f "$T1wDir"/brainmask_fs_unscaled.nii.gz
    local t2native=NONE t2type=NONE
    if [[ "$t2src" != NONE && -e "$t2src" ]]; then
        unscale "$t2src" "$T1wDir"/T2w_acpc_dc_restore.nii.gz
        t2native="$T1wDir"/T2w_acpc_dc_restore.nii.gz; t2type=T2
    fi
    # inputs RescaleVolumeAndSurfaceNHP.sh expects in the scaled subject: orig/001.mgz (QC, the cross-sectional FS
    # input) and orig/<T2>raw.mgz (geometry of the T2 transform)
    [ -e "$d"/mri/orig/001.mgz ] || { mkdir -p "$d"/mri/orig; cp "$t1src" "$d"/mri/orig/001.mgz; }
    if [[ "$t2native" != NONE && ! -e "$d"/mri/orig/T2raw.mgz ]]; then cp "$t2src" "$d"/mri/orig/T2raw.mgz; fi
    run "$PipelineScripts"/RescaleVolumeAndSurfaceNHP.sh "$LongDIR" "$id" "$T1wDir"/xfms/real2fs.world.mat "$T1wDir"/T1w_acpc_dc_restore.nii.gz "$t2native" "$t2type" _scaled
    # FSFinish: eye.dat, T2w->T1w (the T2 is already in the template space: identity), surfaces in rawavg space
    local m="$d"/mri
    mkdir -p "$m"/transforms
    printf '%s\n1\n1\n1\n1 0 0 0\n0 1 0 0\n0 0 1 0\n0 0 0 1\nround\n' "$id" > "$m"/transforms/eye.dat
    [[ "$t2native" != NONE ]] && cp "$FSLDIR"/etc/flirtsch/ident.mat "$m"/transforms/T2wtoT1w.mat
    export SUBJECTS_DIR="$LongDIR"
    run tkregister2 --mov "$m"/rawavg.mgz --targ "$m"/orig.mgz --noedit --regheader --reg "$m"/transforms/orig2rawavg.dat
    for hemi in lh rh; do for surf in white pial; do
        run mri_surf2surf --s "$id" --sval-xyz "$surf" --reg "$m"/transforms/orig2rawavg.dat --tval-xyz "$m"/rawavg.mgz \
            --tval "$d"/surf/"$hemi"."$surf".deformed --surfreg "$surf" --hemi "$hemi"
    done; done
}
# The timepoint->template transforms that recon-all -base produced
# (<Template>/mri/transforms/<Session>_to_<Template>.lta) are in the scaled space, but
# PostFreeSurferPipelineLongPrep.sh concatenates them onto PreFreeSurfer's NATIVE acpc.mat
# and T1w_dc warp. Wrap each one in the scaling so the native subject carries a native
# transform, exactly as RescaleVolumeAndSurfaceNHP.sh does for ${T2}raw.lta:
#   native_cross --real2fs--> scaled_cross --base--> scaled_template --fs2real--> native_template
# mri_concatenate_lta A B out composes "A then B". Without this the longitudinal warp
# carries a translation error of the order of the scale factor, and nothing errors out.
# The scaled transforms are kept in <Template>_scaled for reference. - TH 2026
native_ltas() {
    local xf="$LongDIR/$TemplateID/mri/transforms"
    local sxf="$LongDIR/${TemplateID}${ScaleSuffixLong}/mri/transforms"
    if [[ ! -e "$xf/real2fs.lta" || ! -e "$xf/fs2real.lta" ]]; then
        log_Warn "no real2fs.lta/fs2real.lta in $xf; leaving the *_to_${TemplateID}.lta in the scaled space"
        return 0
    fi
    local s src tmp
    for s in "${Sessions[@]}"; do
        src="$sxf/${s}_to_${TemplateID}.lta"
        [ -e "$src" ] || { log_Warn "missing $src; skipping"; continue; }
        tmp="$xf/${s}_to_${TemplateID}.scaledchain.lta"
        run mri_concatenate_lta "$xf/real2fs.lta" "$src" "$tmp"
        run mri_concatenate_lta "$tmp" "$xf/fs2real.lta" "$xf/${s}_to_${TemplateID}.lta"
        rm -f "$tmp"
        log_Msg "native transform: $xf/${s}_to_${TemplateID}.lta"
    done
}

if (( end_stage >= 2 )); then
    log_Msg "Native space: template $TemplateID"
    native_one "$TemplateID" "$LongDIR" mri/T2.mgz
    native_ltas
    for s in "${Sessions[@]}"; do
        L="$s.long.$TemplateID"
        log_Msg "Native space: timepoint $L"
        T1wL="$StudyFolder/$L/T1w"
        native_one "$L" "$T1wL" mri/T2.prenorm.mgz
        # HCP longitudinal layout: the timepoint FS subjects go to <Session>.long.<Template>/T1w
        rm -rf "$T1wL/$L" "$T1wL/${L}_scaled"
        mv "$LongDIR/$L" "$LongDIR/${L}_scaled" "$T1wL"/
    done
fi

log_Msg "Completed"
