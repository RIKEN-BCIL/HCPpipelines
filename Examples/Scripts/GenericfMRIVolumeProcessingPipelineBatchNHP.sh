#!/bin/bash

Usage () {
    echo "$(basename $0) --StudyFolder=<path> --Subject=<id> --Species=<species> [options]"
    echo ""
    echo "Options:"
    echo "  --StudyFolder: Path to the study folder containing subject data"
    echo "  --Subject: Subject identifier (multiple subjects can be separated by space or @)"
    echo "  --Species: Species type (Human, Chimp, MacaqueMac30BS, MacaqueCyno, MacaqueRhesus, MacaqueSnow, NightMonkey, Marmoset)"
    echo "  --StrucRes: Structural resolution in mm (--StructRes is also accepted; only used to set up species variables)"
    echo "  --Session: session number(s) in hcppipe_conf.txt, comma or space separated (default: all)"
    echo "  --fMRIName: process only this fMRI run (name without extension)"
    echo "  --BBR: BBR contrast for the EPI to T1w registration: T2w (default), T1w (e.g. MION fMRI) or NONE (also 2, 1, 0)"
    echo "  --BiasCorrection: NONE (default), LEGACY (T1w-based) or SEBASED (SE-EPI-based) (also 0, 1, 2)"
    echo "  --MCType: motion correction type, MCFLIRT (default) or FLIRT"
    echo "  --RunMode: Default (or 1): all stages"
    echo "             DistortionCorrection (or 2): from the distortion correction and EPI to T1w registration"
    echo "             OneStepResampling (or 3): from the one-step resampling and intensity normalization"
    echo "  --UseJacobian: TRUE or FALSE (default: TRUE for TOPUP, FALSE for FIELDMAP)"
    echo "  --UseT2wAsPhaseZero: TRUE (default) or FALSE; use FALSE when fMRI was scanned in a different session from T2w"
    echo "  --EnvironmentScript: pipeline environment script (default: see user-editable section)"
    echo "  --dry-run: print the pipeline commands without running them"
    echo "  --runlocal: run on this machine, one run at a time, with the output captured to files"
    echo "  --inline: run on this machine with the output to stdout/stderr (e.g. inside a job submitted by a wrapper)"
    echo ""
    echo "Scan settings are read per subject from <StudyFolder>/<Subject>/RawData/hcppipe_conf.txt"
    echo "(Tasklist, Taskreflist, TopupPositive, TopupNegative, PhaseEncodinglist, DwellTime, and optionally"
    echo "TopupPositive2, TopupNegative2, InitWorldMat, TruePatientPosition [HFS, HFSx, FFSx], ScannerPatientPosition"
    echo "[HFS, HFP, FFS, FFP], MagnitudeInputName/PhaseInputName, Gradient or GradientDistortionCoeffs;"
    echo "sessions separated by @)."
    echo ""
    exit 1
}

########################################## EDIT BELOW ##########################################

# Location of Subject folders (named by subjectID)
StudyFolder="${HOME}/projects/NHP_Data"

# Space delimited list of subject IDs
Subjlist="SubjectA"

# Pipeline environment script
EnvironmentScript="${HOME}/projects/Pipelines/Examples/Scripts/SetUpHCPPipeline.sh"

# Species label (MacaqueCyno, MacaqueRhesus, MacaqueSnow, Marmoset, NightMonkey, Chimp, Human)
SPECIES="MacaqueRhesus"

# BBR contrast for EPI to T1w registration (NONE, T1w, or T2w)
#   NONE: no boundary-based registration
#   T1w:  T1w-based BBR (e.g. for MION fMRI)
#   T2w:  T2w-based BBR (default)
BBRContrast="T2w"

# Receive coil bias field correction method (NONE, LEGACY, or SEBASED)
#   SEBASED calculates bias field from spin echo images (requires TOPUP)
#   LEGACY uses the T1w bias field
BiasCorrection="NONE"

# Motion correction type (MCFLIRT or FLIRT)
MCType="MCFLIRT"

# RunMode: which stage to resume processing from
#   Default: run all stages (default)
#   DistortionCorrection: skip GDC and MotionCorrection
#   OneStepResampling: skip GDC, MotionCorrection, and DistortionCorrection
RunMode="Default"

# Jacobian correction (TRUE or FALSE)
# Defaults to TRUE for TOPUP, FALSE for FIELDMAP if not set
UseJacobian=""

# Use T2w image as phase-zero reference (TRUE or FALSE)
# Set to FALSE when fMRI was scanned in a different session from T2w
UseT2wAsPhaseZero="TRUE"

# Dry run mode (TRUE or FALSE)
# When TRUE, prints pipeline commands without executing them
DryRun="FALSE"

# Session filter: leave empty to process all sessions
# Set to specific session number(s), e.g., "1" or "1 3"
SpecSessionlist=""

# fMRI name filter: leave empty to process all fMRI runs in each session
# Set to a specific fMRI name (without extension) to process only that run
fmriname=""

#structural image resolution
StructRes=0.5

RunLocal="FALSE"
RunInline="FALSE"

########################################## END EDIT ##########################################

get_batch_options() {
    local arguments=("$@")

    local index=0
    local numArgs=${#arguments[@]}
    local argument

    while [ ${index} -lt ${numArgs} ]; do
        argument=${arguments[index]}

        case ${argument} in
            --StudyFolder=*)
                StudyFolder=${argument#*=}
                ;;
            --Subject=*)
                Subjlist=${argument#*=}
                ;;
            --Species=*)
                SPECIES=${argument#*=}
                ;;
            --StrucRes=*|--StructRes=*)
                StructRes=${argument#*=}
                ;;
            --Session=*)
                SpecSessionlist=${argument#*=}
                ;;
            --fMRIName=*)
                fmriname=${argument#*=}
                ;;
            --BBR=*)
                BBRContrast=${argument#*=}
                ;;
            --BiasCorrection=*)
                BiasCorrection=${argument#*=}
                ;;
            --MCType=*)
                MCType=${argument#*=}
                ;;
            --RunMode=*)
                RunMode=${argument#*=}
                ;;
            --UseJacobian=*)
                UseJacobian=${argument#*=}
                ;;
            --UseT2wAsPhaseZero=*)
                UseT2wAsPhaseZero=${argument#*=}
                ;;
            --EnvironmentScript=*)
                EnvironmentScript=${argument#*=}
                ;;
            --dry-run)
                DryRun="TRUE"
                ;;
            --runlocal)
                RunLocal="TRUE"
                ;;
            --inline)
                RunInline="TRUE"
                ;;
            *)
                echo ""
                echo "ERROR: Unrecognized Option: ${argument}"
                echo ""
                Usage
                ;;
        esac
        index=$(( index + 1 ))
    done
}

get_batch_options "$@"

# numeric aliases (as in the BCIL hcppipe)
case "$BBRContrast" in 0) BBRContrast=NONE ;; 1) BBRContrast=T1w ;; 2) BBRContrast=T2w ;; esac
case "$BiasCorrection" in 0) BiasCorrection=NONE ;; 1) BiasCorrection=LEGACY ;; 2) BiasCorrection=SEBASED ;; esac
case "$RunMode" in 1) RunMode=Default ;; 2) RunMode=DistortionCorrection ;; 3) RunMode=OneStepResampling ;; esac
case "$RunMode" in
    Default|DistortionCorrection|OneStepResampling) ;;
    *) echo "ERROR: unknown --RunMode=$RunMode"; exit 1 ;;
esac
fmriname=$(basename "${fmriname%.nii.gz}"); fmriname=${fmriname%.nii}
SpecSessionlist=${SpecSessionlist//,/ }

# Report major script control variables
echo "StudyFolder: ${StudyFolder}"
echo "Subjlist: ${Subjlist}"
echo "EnvironmentScript: ${EnvironmentScript}"
echo "SPECIES: ${SPECIES}"
echo "RunMode: ${RunMode}"
echo "Run locally: ${RunLocal}"

# Set up pipeline environment variables and software
source "$EnvironmentScript"

# Set up species-specific environment variables
source "$HCPPIPEDIR"/Examples/Scripts/SetUpSPECIES.sh --species="$SPECIES" --structres="$StructRes"

# The script ${HCPPIPEDIR}/Examples/Scripts/SetUpSPECIES.sh defines per-species
# values. The example values below correspond to Rhesus Macaque (matching the default
# SPECIES="MacaqueRhesus" above). Uncomment and edit any line to override the
# SetUpSPECIES.sh default for your dataset.
#
#BrainScaleFactor="2"          # Brain scale factor relative to human
#CorticalScaleFactor="3"       # Cortical scale factor
#
#### fMRIVolume-relevant variables
#FinalfMRIResolution="1.2"     # Target final resolution of fMRI data in mm
#TopupConfig="${HCPPIPEDIR_Config}/b02b0_macaque_fMRI.cnf"  # Config for topup or "NONE" if not used
#FuncWMProjAbs="0.7"           # fMRI wm-proj-abs for FreeSurferBBR
#betfraction="0.2"             # Fractional intensity threshold for bet
#
#### PreFreeSurfer-relevant variables (not used in fMRIVolume)
#BrainSize="60"                # BrainSize in mm, distance between top of FOV and bottom of brain
#betcenter="48,56,51"          # Comma separated voxel coordinates in T1wTemplate2mm
#betradius="40"                # Brain radius for bet
#betbiasfieldcor="TRUE"        # Whether to correct bias field for BET
#bettop2center="30"            # Distance between top of FOV and center of brain
#BiasFieldSmoothingSigma="3.5"
#FNIRTConfig="${HCPPIPEDIR_Config}/T1_2_NHP_NNP_Macaque_1mm.cnf"
#T1wTemplate, T1wTemplateBrain, T1wTemplate2mm, T2wTemplate, etc.

# Log the originating call
echo "$(basename $0) $@"

#NOTE: syntax for QUEUE has changed compared to earlier pipeline releases,
#DO NOT include "-q " at the beginning
#default to no queue, implying run local
QUEUE=""
#QUEUE="hcp_priority.q"

if [[ -n $HCPPIPEDEBUG ]]
then
    set -x
fi

SCRIPT_NAME=$(basename "$0")

########################################## INPUTS ##########################################

# NHP data layout:
#
#   ${StudyFolder}/${Subject}/RawData/<fMRIName>.nii.gz
#   ${StudyFolder}/${Subject}/RawData/<SBRefName>.nii.gz
#   ${StudyFolder}/${Subject}/RawData/<TopupPositive>.nii.gz
#   ${StudyFolder}/${Subject}/RawData/<TopupNegative>.nii.gz
#   ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt
#
# The hcppipe_conf.txt file defines per-session task lists, fieldmap files,
# encoding directions, dwell times, patient positions, etc.
# Sessions are separated by @ delimiters within each variable.

######################################### DO WORK ##########################################

if [[ "${RunInline}" == "TRUE" ]] ; then
    queuing_command=()
elif [[ "${RunLocal}" == "TRUE" || "$QUEUE" == "" ]] ; then
    queuing_command=("$HCPPIPEDIR"/global/scripts/captureoutput.sh)
else
    queuing_command=("$FSLDIR/bin/fsl_sub" -q "$QUEUE")
fi
if [ "$DryRun" = "TRUE" ] ; then
    queuing_command=(echo)
fi

# strip leading/trailing @
trim_at () { local s="$1"; s=${s#@}; echo "${s%@}"; }

# SE image for the n-th run of a session: the n-th of the list, or the first if the list is shorter
se_image () {
    local f
    f=$(echo $1 | cut -d " " -f $fmrinum)
    [ -n "$f" ] || f=$(echo $1 | cut -d " " -f 1)
    imglob -extension "${StudyFolder}/${Subject}/RawData/$f"
}

for Subject in ${Subjlist//@/ } ; do
    echo "${SCRIPT_NAME}: Processing Subject: ${Subject}"

    # settings of the previous subject must not leak into this one
    unset Tasklist Taskreflist TopupPositive TopupNegative TopupPositive2 TopupNegative2 PhaseEncodinglist \
          DwellTime InitWorldMat ScannerPatientPosition TruePatientPosition \
          MagnitudeInputName PhaseInputName Gradient GradientDistortionCoeffs
    if [ -e "${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt" ] ; then
        source "${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt"
    else
        echo "ERROR: ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt not found"
        exit 1
    fi

    OrigTasklist=$(trim_at "$Tasklist")
    OrigTaskreflist=$(trim_at "$Taskreflist")
    OrigTopupPositive=$(trim_at "$TopupPositive")
    OrigTopupNegative=$(trim_at "$TopupNegative")
    OrigPhaseEncodinglist=$(trim_at "$PhaseEncodinglist")
    OrigDwellTime=$(trim_at "$DwellTime")
    OrigInitWorldMat=$(trim_at "$InitWorldMat")
    OrigScannerPatientPosition=$(trim_at "$ScannerPatientPosition")
    OrigTruePatientPosition=$(trim_at "$TruePatientPosition")
    OrigTopupPositive2=$(trim_at "$TopupPositive2")
    OrigTopupNegative2=$(trim_at "$TopupNegative2")
    OrigMagnitudeInputName=$(trim_at "$MagnitudeInputName")
    OrigPhaseInputName=$(trim_at "$PhaseInputName")

    if [ -z "$GradientDistortionCoeffs" ] ; then
        if [ -n "$Gradient" ] ; then
            GradientDistortionCoeffs="${GradientDistortionCoeffsDIR}/coeff_${Gradient}.grad"
        else
            GradientDistortionCoeffs="NONE"
        fi
    fi

    if [ -n "$SpecSessionlist" ] ; then
        Sessionlist="$SpecSessionlist"
    else
        nsession=$(echo $OrigTasklist | awk -F"@" '{print NF}')
        Sessionlist=$(seq 1 $nsession)
    fi

    for session in $Sessionlist ; do
        echo "  ${SCRIPT_NAME}: Processing Session: ${session}"

        SessionTasklist=$(echo $OrigTasklist | cut -d '@' -f ${session})
        SessionTaskreflist=$(echo $OrigTaskreflist | cut -d '@' -f ${session})
        SessionTopupPositive=$(echo $OrigTopupPositive | cut -d '@' -f ${session})
        SessionTopupNegative=$(echo $OrigTopupNegative | cut -d '@' -f ${session})
        SessionPhaseEncodinglist=$(echo $OrigPhaseEncodinglist | cut -d '@' -f ${session})
        SessionDwellTime=$(echo $OrigDwellTime | cut -d '@' -f ${session} | sed -e 's/ //g')
        SessionScannerPatientPosition=$(echo $OrigScannerPatientPosition | cut -d '@' -f ${session} | sed -e 's/ //g')
        SessionTruePatientPosition=$(echo $OrigTruePatientPosition | cut -d '@' -f ${session} | sed -e 's/ //g')
        SessionTopupPositive2=$(echo $OrigTopupPositive2 | cut -d '@' -f ${session})
        SessionTopupNegative2=$(echo $OrigTopupNegative2 | cut -d '@' -f ${session})

        FieldMapMagnitude=$(echo $OrigMagnitudeInputName | cut -d '@' -f ${session} | sed -e 's/ //g')
        FieldMapPhase=$(echo $OrigPhaseInputName | cut -d '@' -f ${session} | sed -e 's/ //g')
        [ "$FieldMapMagnitude" != NONE ] || FieldMapMagnitude=""
        [ "$FieldMapPhase" != NONE ] || FieldMapPhase=""

        SessionInitWorldMat=""
        if [ -n "$OrigInitWorldMat" ] ; then
            SessionInitWorldMat="${StudyFolder}/${Subject}/RawData/$(echo $OrigInitWorldMat | cut -d '@' -f ${session} | sed -e 's/ //g')"
            if [ ! -e "$SessionInitWorldMat" ] ; then
                echo "ERROR: cannot find $SessionInitWorldMat"
                exit 1
            fi
        fi

        SessionTruePatientPosition=${SessionTruePatientPosition:-HFS}
        SessionScannerPatientPosition=${SessionScannerPatientPosition:-HFS}

        nSessionTasklist=$(echo $SessionTasklist | wc -w)
        fmrinumlist=""
        if [ -n "$fmriname" ] ; then
            j=1
            for i in $SessionTasklist; do
                if [[ "$(remove_ext $(basename $i))" = "$fmriname" ]] ; then
                    fmrinumlist="$j"
                fi
                j=$((j + 1))
            done
        else
            fmrinumlist=$(seq 1 $nSessionTasklist)
        fi

        for fmrinum in $fmrinumlist ; do
            fMRINameOrig=$(echo $SessionTasklist | cut -d " " -f $fmrinum)
            UnwarpDir=$(echo $SessionPhaseEncodinglist | cut -d " " -f $fmrinum)
            fMRIName=$(basename $(remove_ext $fMRINameOrig))
            echo "    ${SCRIPT_NAME}: Processing fMRI: ${fMRIName}"

            fMRITimeSeries=$(imglob -extension "${StudyFolder}/${Subject}/RawData/${fMRIName}")
            fMRISBRef=$(imglob -extension "${StudyFolder}/${Subject}/RawData/$(echo $SessionTaskreflist | cut -d " " -f $fmrinum)")
            if [[ "$fMRITimeSeries" = "" || "$fMRISBRef" = "" ]] ; then
                echo "ERROR: cannot find fMRI runs for ${fMRIName}"
                exit 1
            fi

            if [[ -n $SessionTopupPositive && -n $SessionTopupNegative ]] ; then
                DistortionCorrection="TOPUP"
                SpinEchoPhaseEncodeNegative=$(se_image "$SessionTopupNegative")
                SpinEchoPhaseEncodePositive=$(se_image "$SessionTopupPositive")
                MagnitudeInputFile="NONE"
                PhaseInputFile="NONE"
                DeltaTE="NONE"
                RunUseJacobian="${UseJacobian:-TRUE}"
                if [[ -n $SessionTopupPositive2 && -n $SessionTopupNegative2 ]] ; then
                    SpinEchoPhaseEncodeNegative2=$(se_image "$SessionTopupNegative2")
                    SpinEchoPhaseEncodePositive2=$(se_image "$SessionTopupPositive2")
                else
                    SpinEchoPhaseEncodeNegative2=NONE
                    SpinEchoPhaseEncodePositive2=NONE
                fi
                if [[ $(imtest "${StudyFolder}/${Subject}/T2w/T2w") = 1 && "$UseT2wAsPhaseZero" = "TRUE" ]] ; then
                    SpinEchoPhaseEncodeZero="${StudyFolder}/${Subject}/T2w/T2w"
                    SpinEchoPhaseEncodeZeroFSBrainmask="${StudyFolder}/${Subject}/T2w/T2w_brainmask_fs"
                else
                    SpinEchoPhaseEncodeZero=NONE
                    SpinEchoPhaseEncodeZeroFSBrainmask=NONE
                fi
            elif [[ -n "$FieldMapMagnitude" && -n "$FieldMapPhase" ]] ; then
                DistortionCorrection="FIELDMAP"
                MagnitudeInputFile="$(imglob -extension "${StudyFolder}/${Subject}/RawData/${FieldMapMagnitude}")"
                PhaseInputFile="$(imglob -extension "${StudyFolder}/${Subject}/RawData/${FieldMapPhase}")"
                DeltaTE="2.46" # 2.46ms for 3T, 1.02ms for 7T
                RunUseJacobian="${UseJacobian:-FALSE}"
                SpinEchoPhaseEncodeNegative="NONE"
                SpinEchoPhaseEncodePositive="NONE"
                SpinEchoPhaseEncodeNegative2="NONE"
                SpinEchoPhaseEncodePositive2="NONE"
                SpinEchoPhaseEncodeZero="NONE"
                SpinEchoPhaseEncodeZeroFSBrainmask="NONE"
            else
                echo "ERROR: no fieldmap data supplied"
                exit 1
            fi

            args=(
                --path="$StudyFolder"
                --subject="$Subject"
                --fmriname="$fMRIName"
                --fmritcs="$fMRITimeSeries"
                --fmriscout="$fMRISBRef"
                --SEPhaseNeg="$SpinEchoPhaseEncodeNegative"
                --SEPhasePos="$SpinEchoPhaseEncodePositive"
                --SEPhaseNeg2="$SpinEchoPhaseEncodeNegative2"
                --SEPhasePos2="$SpinEchoPhaseEncodePositive2"
                --SEPhaseZero="$SpinEchoPhaseEncodeZero"
                --SEPhaseZeroFSBrainmask="$SpinEchoPhaseEncodeZeroFSBrainmask"
                --fmapmag="$MagnitudeInputFile"
                --fmapphase="$PhaseInputFile"
                --echospacing="$SessionDwellTime"
                --echodiff="$DeltaTE"
                --unwarpdir="$UnwarpDir"
                --fmrires="$FinalfMRIResolution"
                --dcmethod="$DistortionCorrection"
                --gdcoeffs="$GradientDistortionCoeffs"
                --topupconfig="$TopupConfig"
                --biascorrection="$BiasCorrection"
                --usejacobian="$RunUseJacobian"
                --mctype="$MCType"
                --bbr-contrast="$BBRContrast"
                --wmprojabs="$FuncWMProjAbs"
                --initworldmat="$SessionInitWorldMat"
                --scannerpatientposition="$SessionScannerPatientPosition"
                --truepatientposition="$SessionTruePatientPosition"
                --species="$SPECIES"
                --brainscalefactor="$BrainScaleFactor"
                --runmode="$RunMode"
                )

            "${queuing_command[@]}" "$HCPPIPEDIR"/fMRIVolume/GenericfMRIVolumeProcessingPipeline.sh "${args[@]}" || exit $?

            # The following lines are used for interactive debugging to set the positional parameters: $1 $2 $3 ...
            echo "set -- ${args[*]}"
            echo ". ${EnvironmentScript}"
        done
    done
done
