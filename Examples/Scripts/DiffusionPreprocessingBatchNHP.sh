#!/bin/bash

Usage () {
    echo "$(basename $0) --StudyFolder=<path> --Subject=<id> --Species=<species> [options]"
    echo ""
    echo "Options:"
    echo "  --StudyFolder: Path to the study folder containing subject data"
    echo "  --Subject: Subject identifier (multiple subjects can be separated by space or @)"
    echo "  --Species: Species type (Human, Chimp, MacaqueMac30BS, MacaqueCyno, MacaqueRhesus, MacaqueSnow, NightMonkey, Marmoset)"
    echo "             (--species is also accepted)"
    echo "  --StrucRes: Structural resolution in mm (--StructRes is also accepted; only used to set up species variables)"
    echo "  --RunMode: Default (or 0): PreEddy, Eddy and PostEddy; Eddy (or 1): from eddy; PostEddy (or 2): PostEddy only"
    echo "  --json: BIDS json of the DWI with SliceTiming, for eddy slice-to-volume motion correction"
    echo "          (default: <first positive DWI>.json if it exists; NONE to disable)"
    echo "  --lsr: least-squares resampling of the Pos/Neg pairs in eddy (--resamp=lsr)"
    echo "  --EnvironmentScript: pipeline environment script (default: see user-editable section)"
    echo "  --dry-run: print the pipeline commands without running them"
    echo "  --runlocal: run on this machine with the output captured to files"
    echo "  --inline: run on this machine with the output to stdout/stderr (e.g. inside a job submitted by a wrapper)"
    echo ""
    echo "Scan settings are read per subject from <StudyFolder>/<Subject>/RawData/hcppipe_conf.txt:"
    echo "  DmrilistPositive, DmrilistNegative  DWI files under RawData (space or @ separated, EMPTY for a missing pair)"
    echo "  EchoSpacing                         effective echo spacing in msec"
    echo "  PEdir                               1 for LR/RL, 2 for AP/PA"
    echo "  Gradient or GradientDistortionCoeffs gradient coefficient name (\${GradientDistortionCoeffsDIR}/coeff_<name>.grad) or file"
    echo "  DmriTruePatientPosition, DmriScannerPatientPosition (default HFS)"
    echo "(DiffPosData, DiffNegData, DiffEchoSpacingSec, DiffPEdir, DiffTruePatientPosition, DiffScannerPatientPosition,"
    echo " DiffTopupConfig, DiffResamp, UseDWIPhaseZero and ExtraEddyArgs are also accepted)"
    echo ""
    exit 1
}

# ==== User-editable section ====
StudyFolder="${HOME}/projects/Pipelines_ExampleData"
Subjlist="nhp_session1 nhp_session2"
SPECIES="MacaqueRhesus" # "Human", "Chimp", "MacaqueMac30BS", "MacaqueCyno", "MacaqueRhesus", "MacaqueSnow", "Marmoset" or "NightMonkey"
EnvironmentScript="${HOME}/projects/HCPpipelines/Examples/Scripts/SetUpHCPPipeline.sh" #Pipeline environment script
StructRes="0.5"
RunMode="Default"
JSON=""
Resamp=""
DryRun="FALSE"
RunLocal="FALSE"
RunInline="FALSE"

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
            --Species=*|--species=*)
                SPECIES=${argument#*=}
                ;;
            --StrucRes=*|--StructRes=*)
                StructRes=${argument#*=}
                ;;
            --RunMode=*|--runmode=*)
                RunMode=${argument#*=}
                ;;
            --json=*)
                JSON=${argument#*=}
                ;;
            --lsr)
                Resamp="lsr"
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

# Check required parameters
if [ -z "$StudyFolder" ] || [ -z "$Subjlist" ] || [ -z "$SPECIES" ]; then
    echo "ERROR: Missing required parameters"
    Usage
fi

echo "$(basename $0) $@"
echo "host: $(hostname)"

# GPU assignment on the BCIL SGE cluster: the cuda.q prolog writes the assigned GPU to an environment file.
# This must be checked before QUEUE is reset below ($QUEUE is set by SGE inside a job).
if [[ "${QUEUE%@*}" == "cuda.q" ]]; then
    ENV_FILE="/tmp/sge_gpu_env_$(hostname)_${JOB_ID}"
    if [[ -f "$ENV_FILE" ]]; then
        source "$ENV_FILE"
        if [[ -z "${CUDA_VISIBLE_DEVICES:-}" ]]; then
            echo "FATAL: $ENV_FILE loaded but CUDA_VISIBLE_DEVICES is empty. Aborting."
            exit 101
        fi
        echo "Running on cuda.q | Assigned GPU: ${CUDA_VISIBLE_DEVICES}"
    else
        echo "FATAL: cuda.q job started without GPU assignment ($ENV_FILE not found). Check the SGE prolog of this queue."
        exit 100
    fi
fi

# Requirements for this script
#  installed versions of: FSL, FreeSurfer, Connectome Workbench (wb_command), gradunwarp (HCP version)
#  environment: HCPPIPEDIR, FSLDIR, FREESURFER_HOME, CARET7DIR, PATH for gradient_unwarp.py

#Set up pipeline environment variables and software
source "$EnvironmentScript"

# Set up species-specific environment variables (DiffWMProjAbs, FSBBRDIFF, etc.)
source "$HCPPIPEDIR"/Examples/Scripts/SetUpSPECIES.sh --species="$SPECIES" --structres="$StructRes"
#HACK: work around the log tool name hack in SetUpSPECIES.sh
log_SetToolName "$(basename -- "$0")"

# Assume that submission nodes have OPENMP enabled (needed for eddy - at least 8 cores suggested for HCP data)
# NOTE: syntax for QUEUE has changed compared to earlier pipeline releases,
# DO NOT include "-q " at the beginning
# default to no queue, implying run local
QUEUE=""
#QUEUE="hcp_priority.q"

# specify PRINTCOM="echo" to echo commands the pipeline would run, instead of running them
PRINTCOM=""
#PRINTCOM="echo"

if [[ "${RunInline}" == "TRUE" ]]; then
    queuing_command=()
elif [[ "${RunLocal}" == "TRUE" || "${QUEUE}" == "" ]]; then
    echo "About to locally run ${HCPPIPEDIR}/DiffusionPreprocessing/DiffPreprocPipeline.sh"
    queuing_command=("$HCPPIPEDIR"/global/scripts/captureoutput.sh)
else
    echo "About to use fsl_sub to queue ${HCPPIPEDIR}/DiffusionPreprocessing/DiffPreprocPipeline.sh"
    queuing_command=("${FSLDIR}/bin/fsl_sub" -q "$QUEUE")
fi
if [ "$DryRun" = "TRUE" ]; then
    queuing_command=(echo)
fi

########################################## INPUTS ##########################################

# Scripts called by this script do assume they run on the outputs of the PreFreeSurfer Pipeline,
# which is a prerequisite for this pipeline.

######################################### DO WORK ##########################################

# @-separated list of RawData files from a space or @ separated list, in the given order; EMPTY is kept
raw_list () {
    local out="" i
    for i in ${1//@/ } ; do
        if [[ "$i" == EMPTY ]]; then out+="@EMPTY"; else out+="@${RawDataDir}/${i}"; fi
    done
    echo "${out#@}"
}

for Subject in ${Subjlist//@/ } ; do
    echo "$Subject"

    RawDataDir="$StudyFolder/$Subject/RawData"

    # settings of the previous subject must not leak into this one
    unset DmrilistPositive DmrilistNegative EchoSpacing PEdir DmriTruePatientPosition DmriScannerPatientPosition \
          DiffPosData DiffNegData DiffEchoSpacingSec DiffPEdir DiffTruePatientPosition DiffScannerPatientPosition \
          DiffTopupConfig DiffResamp UseDWIPhaseZero ExtraEddyArgs Gradient GradientDistortionCoeffs
    if [ -f "${RawDataDir}/hcppipe_conf.txt" ]; then
        source "${RawDataDir}/hcppipe_conf.txt"
    else
        echo "ERROR: ${RawDataDir}/hcppipe_conf.txt not found"
        exit 1
    fi

    PosData=$(raw_list "${DmrilistPositive:-${DiffPosData:-}}")
    NegData=$(raw_list "${DmrilistNegative:-${DiffNegData:-}}")
    PEdir="${PEdir:-${DiffPEdir:-}}"
    TruePatientPosition="${DmriTruePatientPosition:-${DiffTruePatientPosition:-HFS}}"
    ScannerPatientPosition="${DmriScannerPatientPosition:-${DiffScannerPatientPosition:-HFS}}"
    if [ -n "${EchoSpacing:-}" ]; then
        EchoSpacingArg="--echospacing=${EchoSpacing}"                  # msec
    else
        EchoSpacingArg="--echospacing-seconds=${DiffEchoSpacingSec:-}"
    fi
    if [ -z "$PosData" ] || [ -z "$NegData" ] || [ -z "$PEdir" ] || [[ "$EchoSpacingArg" == *= ]]; then
        echo "ERROR: DmrilistPositive, DmrilistNegative, PEdir and EchoSpacing must be set in ${RawDataDir}/hcppipe_conf.txt"
        exit 1
    fi

    Gdcoeffs="${GradientDistortionCoeffs:-NONE}"
    if [[ "$Gdcoeffs" == NONE && -n "${Gradient:-}" && "${Gradient}" != NONE ]]; then
        Gdcoeffs="${GradientDistortionCoeffsDIR}/coeff_${Gradient}.grad"
    fi

    # eddy options; slice-to-volume motion correction when the json with SliceTiming is available
    eddy_tokens=(--very_verbose ${ExtraEddyArgs:-})
    json="$JSON"
    if [ -z "$json" ]; then
        first=$(echo "${PosData//@/ }" | tr ' ' '\n' | grep -v '^EMPTY$' | head -1)
        json="$(remove_ext "$first").json"
        [ -e "$json" ] || json=NONE
    fi
    if [ "$json" != NONE ]; then
        echo "json: $json"
        eddy_tokens+=(--niter=8 --fwhm=10,8,6,4,2,0,0,0 --nvoxhp=2000 --repol --ol_type=both --ol_nstd=5 --with_outliers
                      --mporder=16 --s2v_niter=8 --estimate_move_by_susceptibility --mbs_niter=20 --residuals --initrand
                      --json="$json")
        # slice timing refers to all slices: do not drop a slice of odd-slice data
        EnsureEvenSlices=FALSE
    else
        EnsureEvenSlices=TRUE
    fi
    extra_args=()
    for token in "${eddy_tokens[@]}"; do
        extra_args+=("--extra-eddy-arg=${token}")
    done

    nhp_opts=(
        "--species=${SPECIES}"
        "--wmprojabs=${DiffWMProjAbs:-2}"
        "--fsbbrdiff=${FSBBRDIFF:-TRUE}"
        "--brainscalefactor=${BrainScaleFactor:-1}"
        "--truepatientposition=${TruePatientPosition}"
        "--scannerpatientposition=${ScannerPatientPosition}"
        "--usephasezero=${UseDWIPhaseZero:-TRUE}"
    )
    Resamp="${Resamp:-${DiffResamp:-}}"
    if [ -n "${Resamp}" ]; then
        nhp_opts+=("--resamp=${Resamp}")
    fi
    if [ -n "${DiffTopupConfig:-}" ]; then
        nhp_opts+=("--topup-config-file=${DiffTopupConfig}")
    fi

    args=(
        --path="${StudyFolder}"
        --session="${Subject}"
        --posData="${PosData}"
        --negData="${NegData}"
        "${EchoSpacingArg}"
        --PEdir="${PEdir}"
        --gdcoeffs="${Gdcoeffs}"
        --combine-data-flag=2
        --ensure-even-slices="${EnsureEvenSlices}"
        --runmode="${RunMode}"
        --printcom="${PRINTCOM}"
        "${nhp_opts[@]}"
        "${extra_args[@]}"
        )

    "${queuing_command[@]}" "${HCPPIPEDIR}"/DiffusionPreprocessing/DiffPreprocPipeline.sh "${args[@]}" || exit $?

    # The following lines are used for interactive debugging to set the positional parameters: $1 $2 $3 ...
    echo "set -- ${args[*]}"
    echo ". ${EnvironmentScript}"
done
