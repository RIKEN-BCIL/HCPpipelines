#!/bin/bash


Usage () {
    echo "$(basename $0) --StudyFolder=<path> --Subject=<id> --Species=<species> --RunMode=<mode> --StrucRes=<resolution> [--BrainExtract=<method>] "
    echo ""
    echo "Required Options:"
    echo "  --StudyFolder: Path to the study folder containing subject data"
    echo "  --Subject: Subject identifier (multiple subjects can be separated by space or @)"
    echo "  --Species: Species type (Human, Chimp, MacaqueMac30BS, MacaqueCyno, MacaqueRhesus, MacaqueSnow, Marmoset, NightMonkey)"
    echo "  --RunMode: Pipeline run mode (Default, ACPCAlignment, BrainExtraction, T2wToT1wRegAndBiasCorrection, AtlasRegistration)"
    echo "  --StrucRes: Structural resolution in mm (species-specific default will be used if not specified)"
    echo ""
    echo "Optional Options:"
    echo "  --BrainExtract: INVIVO (default) or EXVIVO"
    echo "  --StrucUnwarpDir: Unwarp direction (default: z for Human, z- for NHP; overrides hcppipe_conf.txt)"
    echo "  --EnvironmentScript: pipeline environment script (default: see user-editable section)"
    echo "  --runlocal: run on this machine, one subject at a time, with the output captured to files"
    echo "  --inline: run on this machine with the output to stdout/stderr (e.g. inside a job submitted by a wrapper)"
    echo ""
    echo "Scan settings are read per subject from <StudyFolder>/<Subject>/RawData/hcppipe_conf.txt"
    echo "(gradient coefficients as GradientDistortionCoeffs=<file>, or Gradient=<name> for"
    echo "\${GradientDistortionCoeffsDIR}/coeff_<name>.grad)."
    echo ""
    exit 1;
}

# ==== User-editable section ====
# Edit these variables before running
EnvironmentScript="${HOME}/projects/HCPpipelines/Examples/Scripts/SetUpHCPPipeline.sh" # Pipeline environment script
StudyFolder="${HOME}/projects/Pipelines_ExampleData"
Subjlist="nhp_session1 nhp_session2"
SPECIES="MacaqueRhesus" # "Chimp", "MacaqueMac30BS", "MacaqueCyno", "MacaqueRhesus" ,"MacaqueSnow", "Marmoset" or "NightMonkey"
RunMode="Default"
BrainExtract="INVIVO"
StrucRes="0.8" # species specific config. 0.8 or 0.7 for Human, 0.5 or 0.3 for Macaque, 0.2 for Marmoset.
StrucUnwarpDir=""

#just the queue name
QUEUE=""
#QUEUE="hcp_priority.q"
#set to 1 to run on the same machine as the batch, one at a time, instead of queuing
RunLocal=0
#set to 1 to run in the foreground without capturing the output (e.g. when this batch is itself a queued job)
RunInline=0

# Parse command line arguments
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
                index=$(( index + 1 ))
                ;;
            --Subject=*)
                Subjlist=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --Species=*)
                SPECIES=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --RunMode=*)
                RunMode=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --StrucRes=*)
                StrucRes=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --BrainExtract=*)
                BrainExtract=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --StrucUnwarpDir=*)
                StrucUnwarpDir=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --EnvironmentScript=*)
                EnvironmentScript=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --runlocal)
                RunLocal=1
                index=$(( index + 1 ))
                ;;
            --inline)
                RunInline=1
                index=$(( index + 1 ))
                ;;
            *)
                echo ""
                echo "ERROR: Unrecognized Option: ${argument}"
                echo ""
                Usage
                ;;
        esac
    done
}

# Parse arguments
get_batch_options "$@"

# Check required parameters
if [ -z "$StudyFolder" ] || [ -z "$Subjlist" ] || [ -z "$SPECIES" ] || [ -z "$RunMode" ] || [ -z "$StrucRes" ]; then
    echo "ERROR: Missing required parameters"
    Usage
fi

echo "$(basename $0) $@"

source "$EnvironmentScript"

source "$HCPPIPEDIR"/Examples/Scripts/SetUpSPECIES.sh --species="$SPECIES" --structres="$StrucRes"

# The script ${HCPPIPEDIR}/Examples/Scripts/SetUpSPECIES.sh defines:

#BrainScaleFactor="1"
#CorticalScaleFactor="1"

#### PreFreeSurferPipeLineBatch.sh
#BrainSize="150"              #BrainSize in mm, distance bewteen top of FOV and bottom of brain
#betcenter="45,55,39"         # comma separated voxel coordinates in T1wTemplate2mm
#betradius="75"               # brain radius for bet
#betbiasfieldcor="FALSE"      # indicates whether to correct bias field for BET (TRUE or FALSE)
#betfraction="0.3"            # fractional intensity threshold for bet
#bettop2center="86"           # Distance between top of FOV and center of brain

#FNIRTConfig="${HCPPIPEDIR_Config}/T1_2_NHP_NNP_Human_2mm.cnf" #FNIRT 2mm T1w Config
#TopupConfig="${HCPPIPEDIR_Config}/b02b0.cnf" #Config for topup or "NONE" if not used
#BiasFieldSmoothingSigma="5.0"
#T1wTemplate="${HCPPIPEDIR_Templates}/MNI152_T1_${StrucRes}mm.nii.gz"
#T1wTemplateBrain="${HCPPIPEDIR_Templates}/MNI152_T1_${StrucRes}mm_brain.nii.gz"
#T1wTemplate2mm="${HCPPIPEDIR_Templates}/MNI152_T1_2mm"
#T1wTemplate2mmBrain="${HCPPIPEDIR_Templates}/MNI152_T1_2mm_brain.nii.gz"
#T2wTemplate="${HCPPIPEDIR_Templates}/MNI152_T2_${StrucRes}mm.nii.gz"
#T2wTemplate2mmBrain="${HCPPIPEDIR_Templates}/MNI152_T2_2mm_brain.nii.gz"
#T2wTemplateBrain="${HCPPIPEDIR_Templates}/MNI152_T2_${StrucRes}mm_brain"
#T2wTemplate2mm="${HCPPIPEDIR_Templates}/MNI152_T2_2mm"
#TemplateMask="${HCPPIPEDIR_Templates}/MNI152_T1_${StrucRes}mm_brain_mask.nii.gz"
#Template2mmMask="${HCPPIPEDIR_Templates}/MNI152_T1_2mm_brain_mask_dil.nii.gz"


# If you want to set parameters manually,
# please remove above comments and set appropriate values
# (Default values are for Human).
# ------------------------------------------------------------------------------

SpeciesTopupConfig="$TopupConfig"
StrucUnwarpDirOption="$StrucUnwarpDir"

for Subject in $(echo $Subjlist | sed -e 's/@/ /g') ; do
    echo $Subject

    # reset the per-subject settings, so that values from the previous subject's hcppipe_conf.txt do not leak
    unset T1wInputImages T2wInputImages T1wlist T2wlist T1wSampleSpacing T2wSampleSpacing \
          StrucTopupNegative StrucTopupPositive StrucTopupNegative2 StrucTopupPositive2 StrucSEDwellTime StrucSEUnwarpDir \
          StrucMagnitudeInputName StrucPhaseInputName StrucDwelltime DiffTE \
          GradientDistortionCoeffs Gradient StrucUnwarpDir UsePhaseZero StrucTruePatientPosition StrucScannerPatientPosition

    if [ -f "${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt" ]; then
        source "${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt"
        # ------------------------------------------------------------------------------
        # Load scan-specific configuration parameters
        # The file ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt defines:
        #   ## Structural MRI
        #   - T1wInputImages, T2wInputImages
        #
        #   ## Readout Distortion Correction
        #   - T1wSampleSpacing, T2wSampleSpacing
        #
        #   ## Gradient Nonlinearity Correction
        #   - GradientDistortionCoeffs (or Gradient), StrucUnwarpDir
        #
        #   ## TopUp (Distortion correction for sMRI/fMRI)
        #   - StrucTopupNegative, StrucTopupPositive, StrucTopupNegative2, StrucTopupPositive2, StrucSEDwellTime, StrucSEUnwarpDir
        #
        #
        # If the config file is not found, please set values manually.
        # ------------------------------------------------------------------------------

    else
        echo "  NOTE: ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt not found.
        Please prepare hcppipe_conf.txt, or uncomment the lines in the Batch file and set appropriate values."
    fi
    ## Structural MRI (sMRI) - multiple scans can be separated by a space (" ")
    #T1wInputImages="t1_1 t1_2"                                            # input T1w
    #T2wInputImages="t2_1 t2_2"                                            # input T2w
    # optional variables of sMRI
    #StrucTruePatientPosition=HFS                                          # HFS: head-first-supine (default) or HFSx: head-first sphinx or FFSx: foot-first sphinx
    #StrucScannerPatientPosition=HFS                                       # scanner's patient position in the DICOM, HFS (default) or HFP or FFS or FFP
    #T1wSampleSpacing=".00000710000000000000"                              # readout time in [sec] (optional for B0 distortion correction)
    #T2wSampleSpacing=".00000210000000000000"                              # readout time in [sec] (optional for B0 distortion correction)
    #StrucTopupNegative="SEField_1_AP"                                     # negative phase encoding directions (LR or AP) (optional for B0 distortion correction)
    #StrucTopupPositive="SEField_1_PA"                                     # positive phase encoding directions (RL or PA) (optional for B0 distortion correction)
    #StrucSEDwellTime=".00062999983620004258"                              # dwell time in [sec] for fMRI (optional for B0 distortion correction)
    #StrucSEUnwarpDir="y"                                                  # phase encoding direction for topup SEField data (optional for B0 distortion correction)
    #GradientDistortionCoeffs="<path/to/gradient_coefficient.grad>"        # path to gradient coefficient. names (scanner): SC72C_Skyra (Connectom). AS82_Prisma (Prisma),  GC99_Skyra (Skyra)
    #Gradient="AS82"                                                       # alternatively, the name of ${GradientDistortionCoeffsDIR}/coeff_<name>.grad
    #StrucUnwarpDir=z                                                      # B0 unwarp direction, z (FH) for sagittal scan typical for human, z- (HF) for coronal scans typical for NHP
    #UsePhaseZero="FALSE"                                                  # Indicates whether to add T2-weighted image as a phase zero volume (If it is TRUE, set SpinEchoPhaseEncodeZero to ${T2wFolder}/T2w), for dark-CSF T2w contrast acquisition types (e.g., FLAIR)

    if [ -n "$StrucUnwarpDirOption" ]; then
        StrucUnwarpDir="$StrucUnwarpDirOption"
    elif [ -z "$StrucUnwarpDir" ]; then
        if [ "$SPECIES" != "Human" ]; then
            StrucUnwarpDir="z-"
        else
            StrucUnwarpDir="z"
        fi
    fi

    MagnitudeInputName="NONE"
    PhaseInputName="NONE"
    DiffTE="${DiffTE:-NONE}"
    SpinEchoPhaseEncodeNegative="NONE"
    SpinEchoPhaseEncodePositive="NONE"
    SpinEchoPhaseEncodeNegative2="NONE"
    SpinEchoPhaseEncodePositive2="NONE"
    SEEchoSpacing="NONE"
    SEUnwarpDir="NONE"
    AvgrdcSTRING="NONE" #Averaging and readout distortion correction methods: "NONE" = average any repeats with no readout correction "FIELDMAP" = average any repeats and use field map for readout correction "TOPUP" = Use Spin Echo FieldMap
    TopupConfig="NONE"
    if [[ $T1wSampleSpacing != "" && $T1wSampleSpacing != "NONE" && $T1wSampleSpacing != "None" && $T2wSampleSpacing != "" && $T2wSampleSpacing != "NONE" && $T2wSampleSpacing != "None" && $StrucSEUnwarpDir != "None" && $StrucSEUnwarpDir != "" ]] ; then
        if [[ -n $StrucTopupPositive && -n $StrucTopupNegative && -n $StrucSEDwellTime && "$StrucTopupPositive" != NONE ]] ; then
            # the first SEField is used if several are listed
            SpinEchoPhaseEncodeNegative=${StudyFolder}/${Subject}/RawData/$(echo $StrucTopupNegative | awk '{print $1}')
            SpinEchoPhaseEncodePositive=${StudyFolder}/${Subject}/RawData/$(echo $StrucTopupPositive | awk '{print $1}')
            if [[ -n $StrucTopupPositive2  && -n $StrucTopupNegative2 && "$StrucTopupPositive2" != NONE ]] ; then
                SpinEchoPhaseEncodeNegative2=${StudyFolder}/${Subject}/RawData/$(echo $StrucTopupNegative2 | awk '{print $1}')
                SpinEchoPhaseEncodePositive2=${StudyFolder}/${Subject}/RawData/$(echo $StrucTopupPositive2 | awk '{print $1}')
            fi
            SEEchoSpacing=$(echo $StrucSEDwellTime | awk '{print $1}') # dwell time for SE field, read from SEEchoSpacing in Seriesinfo.txt
            SEUnwarpDir=$(echo $StrucSEUnwarpDir | awk '{print $1}') # read from PhaseEncodinglist in Seriesinfo.txt. x or y (minus or not does not matter)
            TopupConfig="$SpeciesTopupConfig"
            AvgrdcSTRING="TOPUP"
        elif [[ -n $StrucMagnitudeInputName && -n $StrucPhaseInputName && -n $StrucDwelltime \
                && $(imtest ${StudyFolder}/${Subject}/RawData/${StrucMagnitudeInputName}) = 1 && $(imtest ${StudyFolder}/${Subject}/RawData/${StrucPhaseInputName}) = 1 ]] ; then
            MagnitudeInputName="${StudyFolder}/${Subject}/RawData/${StrucMagnitudeInputName}" #Expects 4D magitude volume with two 3D timepoints or "NONE" if not used
            PhaseInputName="${StudyFolder}/${Subject}/RawData/${StrucPhaseInputName}" #Expects 3D phase difference volume or "NONE" if not used
            if [[ "$DiffTE" == NONE ]] ; then DiffTE="2.46" ; fi  # default for 3T
            AvgrdcSTRING="FIELDMAP"
        fi
    else
        StrucUnwarpDir="NONE"
        T1wSampleSpacing="NONE" #"0.0000150" DICOM field (0019,1018) in s or "NONE" if not used
        T2wSampleSpacing="NONE" #"0.0000036" DICOM field (0019,1018) in s or "NONE" if not used
    fi

    if [[ -z "$GradientDistortionCoeffs" && -n "$Gradient" && "$Gradient" != NONE && "$Gradient" != None ]] ; then
        GradientDistortionCoeffs="${GradientDistortionCoeffsDIR}/coeff_${Gradient}.grad"
    fi
    if [ -z "$GradientDistortionCoeffs" ] ; then
        GradientDistortionCoeffs="NONE"               #Location of Coeffs file or "NONE" to skip
    elif [[ "$GradientDistortionCoeffs" != NONE && ! -e "$GradientDistortionCoeffs" ]] ; then
        echo "ERROR: gradient coefficient file not found: $GradientDistortionCoeffs"
        exit 1
    fi

    BiasFieldSmoothingSigma="${BiasFieldSmoothingSigma:-5}"  # Useally set to 5. "NONE" if not used

    # adapt human convention
    if [ "$T1wInputImages" = "" ] && [ "$T1wlist" != "" ] ; then T1wInputImages="$T1wlist";fi
    if [ "$T2wInputImages" = "" ] && [ "$T2wlist" != "" ] ; then T2wInputImages="$T2wlist";fi

    # set input paths
    IMGS=""; for i in $T1wInputImages ; do  IMGS="${IMGS}@${StudyFolder}/${Subject}/RawData/$i"; done
    T1wInputImages="$IMGS"

    if [[ "${T2wInputImages:-NONE}" != NONE ]] ; then
        IMGS=""; for i in $T2wInputImages ; do IMGS="${IMGS}@${StudyFolder}/${Subject}/RawData/$i"; done
        T2wInputImages="$IMGS"
    else
        T2wInputImages="NONE"
    fi

    TruePatientPosition=${StrucTruePatientPosition:-HFS}
    ScannerPatientPosition=${StrucScannerPatientPosition:-HFS}

    if ((RunInline)) ; then
        echo "About to run ${HCPPIPEDIR}/PreFreeSurfer/PreFreeSurferPipeline.sh in the foreground"
        queuing_command=()
    elif ((RunLocal)) || [[ "$QUEUE" == "" ]] ; then
        echo "About to locally run ${HCPPIPEDIR}/PreFreeSurfer/PreFreeSurferPipeline.sh"
        queuing_command=("$HCPPIPEDIR"/global/scripts/captureoutput.sh)
    else
        echo "About to use fsl_sub to queue ${HCPPIPEDIR}/PreFreeSurfer/PreFreeSurferPipeline.sh"
        queuing_command=("$FSLDIR/bin/fsl_sub" -q "$QUEUE")
    fi

    args=(
        --path="$StudyFolder"
        --subject="$Subject"
        --t1="$T1wInputImages"
        --t2="$T2wInputImages"
        --t1template="$T1wTemplate"
        --t1templatebrain="$T1wTemplateBrain"
        --t1template2mm="$T1wTemplate2mm"
        --t2template="$T2wTemplate"
        --t2templatebrain="$T2wTemplateBrain"
        --t2template2mm="$T2wTemplate2mm"
        --templatemask="$TemplateMask"
        --template2mmmask="$Template2mmMask"
        --brainsize="$BrainSize"
        --fnirtconfig="$FNIRTConfig"
        --fmapmag="$MagnitudeInputName"
        --fmapphase="$PhaseInputName"
        --echodiff="$DiffTE"
        --SEPhaseNeg="$SpinEchoPhaseEncodeNegative"
        --SEPhasePos="$SpinEchoPhaseEncodePositive"
        --SEPhaseNeg2="$SpinEchoPhaseEncodeNegative2"
        --SEPhasePos2="$SpinEchoPhaseEncodePositive2"
        --seechospacing="$SEEchoSpacing"
        --seunwarpdir="$SEUnwarpDir"
        --t1samplespacing="$T1wSampleSpacing"
        --t2samplespacing="$T2wSampleSpacing"
        --unwarpdir="$StrucUnwarpDir"
        --gdcoeffs="$GradientDistortionCoeffs"
        --avgrdcmethod="$AvgrdcSTRING"
        --topupconfig="$TopupConfig"
        --bfsigma="$BiasFieldSmoothingSigma"
        --brainextract="$BrainExtract"
        --use-t2w-phase-zero="${UsePhaseZero:-FALSE}"
        --runmode="$RunMode"
        --species="$SPECIES"
        --brainscalefactor="${BrainScaleFactor:-1}"
        --truepatientposition="$TruePatientPosition"
        --scannerpatientposition="$ScannerPatientPosition"
        --betcenter="$betcenter"
        --betradius="$betradius"
        --betfraction="$betfraction"
        --bettop2center="$bettop2center"
        --betbiasfieldcor="$betbiasfieldcor"
    )

    "${queuing_command[@]}" "$HCPPIPEDIR"/PreFreeSurfer/PreFreeSurferPipeline.sh "${args[@]}" || exit $?

    # The following lines are used for interactive debugging to set the positional parameters: $1 $2 $3 ...

    echo "set -- ${args[*]}"

    echo ". ${EnvironmentScript}"

done

