#!/bin/bash

Usage () {
    echo "$(basename $0) --StudyFolder=<path> --Subject=<id> --Species=<species> --StrucRes=<res> [options]"
    echo ""
    echo "Options:"
    echo "  --StudyFolder: Path to the study folder containing subject data"
    echo "  --Subject: Subject identifier (multiple subjects can be separated by space or @)"
    echo "  --Species: Species type (Human, Chimp, MacaqueMac30BS, MacaqueCyno, MacaqueRhesus, MacaqueSnow, NightMonkey, Marmoset)"
    echo "  --StrucRes: Structural resolution in mm (must match PreFreeSurfer setting; --StructRes is also accepted)"
    echo "  --RegName: surface registration, MSMSulc (default) or FS"
    echo "  --ThicknessRegression: curvature-thickness regression, OLD, NEW or BOTH (default: BOTH)"
    echo "  --EnvironmentScript: pipeline environment script (default: see user-editable section)"
    echo "  --runlocal: run on this machine, one subject at a time, with the output captured to files"
    echo "  --inline: run on this machine with the output to stdout/stderr (e.g. inside a job submitted by a wrapper)"
    echo ""
    exit 1
}

# ==== User-editable section ====
StudyFolder="${HOME}/projects/HCPPipelines_ExampleData" #Location of Session folders (named by subjectID)
Subjlist="Macaque1 Macaque2" #Space delimited list of subject IDs
EnvironmentScript="${HOME}/projects/HCPPipelines/Examples/Scripts/SetUpHCPPipeline.sh" #Pipeline environment script
Species="MacaqueRhesus"
#StructRes is mandatory
StructRes="0.5"
RegName="MSMSulc" #MSMSulc is recommended, if binary is not available use FS (FreeSurfer)
ThicknessReg="BOTH"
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
                index=$(( index + 1 ))
                ;;
            --Subject=*)
                Subjlist=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --Species=*)
                Species=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --StrucRes=*|--StructRes=*) #Structural resolution in mm
                StructRes=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --RegName=*)
                RegName=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --ThicknessRegression=*)
                ThicknessReg=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --EnvironmentScript=*)
                EnvironmentScript=${argument#*=}
                index=$(( index + 1 ))
                ;;
            --runlocal)
                RunLocal="TRUE"
                index=$(( index + 1 ))
                ;;
            --inline)
                RunInline="TRUE"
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

get_batch_options "$@"

#Set up pipeline environment variables and software
source "$EnvironmentScript"

source "$HCPPIPEDIR"/Examples/Scripts/SetUpSPECIES.sh --species="$Species" --structres="$StructRes"

#The following values are set in SetUpSPECIES.sh:
# Example for MacaqueRhesus:
# MyelinMappingFWHM="3"
# SurfaceSmoothingFWHM="2"
# CorrectionSigma=5
# SurfaceAtlasDIR="${HCPPIPEDIR_Templates}/NHP_NNP/Mac25Rhesus/standard_mesh_atlases"
# GrayordinatesSpaceDIR="${HCPPIPEDIR_Templates}/NHP_NNP/Mac25Rhesus/standard_mesh_atlases"
# ReferenceMyelinMaps="${HCPPIPEDIR_Templates}/NHP_NNP/Mac25Rhesus/standard_mesh_atlases/Mac25Rhesus_v5.Partial.MyelinMap_GroupCorr.164k_fs_LR.dscalar.nii"
# LowResMeshes="32@10"
# FinalfMRIResolution="1.2" #Needs to match what is in fMRIVolume
# SmoothingFWHM="1.2" #Recommended to be roughly the voxel size
# GrayordinatesResolution="1.2"
# InflateScale="1"
# MSMSulcConf=MSMSulcStrainFinalconfNHP
# FlatMapRootName=Mac25Rhesus


# Requirements for this script
#  installed versions of: FSL, Connectome Workbench (wb_command)
#  environment: HCPPIPEDIR, FSLDIR, CARET7DIR

# Log the originating call
echo "$(basename $0) $@"

#NOTE: syntax for QUEUE has changed compared to earlier pipeline releases,
#DO NOT include "-q " at the beginning
#default to no queue, implying run local
QUEUE=""
#QUEUE="hcp_priority.q"

########################################## INPUTS ##########################################

#Scripts called by this script do assume they run on the outputs of the FreeSurfer Pipeline

######################################### DO WORK ##########################################


for Subject in $(echo $Subjlist | sed -e 's/@/ /g') ; do
    echo $Subject

    #Input Variables
    HighResMesh="164" #Usually 164k vertices

    SubcorticalGrayLabels="${HCPPIPEDIR_Config}/FreeSurferSubcorticalLabelTableLut.txt"
    FreeSurferLabels="${HCPPIPEDIR_Config}/FreeSurferAllLut.txt"
    UseIndMean="YES"
    if [[ "${RunInline}" == "TRUE" ]] ; then
        echo "About to run ${HCPPIPEDIR}/PostFreeSurfer/PostFreeSurferPipeline.sh in the foreground"
        queuing_command=()
    elif [[ "${RunLocal}" == "TRUE" || "$QUEUE" == "" ]] ; then
        echo "About to locally run ${HCPPIPEDIR}/PostFreeSurfer/PostFreeSurferPipeline.sh"
        queuing_command=("$HCPPIPEDIR"/global/scripts/captureoutput.sh)
    else
        echo "About to use fsl_sub to queue ${HCPPIPEDIR}/PostFreeSurfer/PostFreeSurferPipeline.sh"
        queuing_command=("$FSLDIR/bin/fsl_sub" -q "$QUEUE")
    fi
    args=(
        --study-folder="$StudyFolder"
        --session="$Subject"
        --surfatlasdir="$SurfaceAtlasDIR"
        --grayordinatesdir="$GrayordinatesSpaceDIR"
        --grayordinatesres="$GrayordinatesResolution"
        --hiresmesh="$HighResMesh"
        --lowresmesh="$LowResMeshes"
        --subcortgraylabels="$SubcorticalGrayLabels"
        --freesurferlabels="$FreeSurferLabels"
        --refmyelinmaps="$ReferenceMyelinMaps"
        --regname="$RegName"
        --use-ind-mean="$UseIndMean"
        --species="$Species"
        --thickness-regression="$ThicknessReg"
        --mcsigma="$CorrectionSigma"
        --inflatescale="${InflateScale:-1}"
        --myelin-volume-fwhm="$MyelinMappingFWHM"
        --myelin-surface-fwhm="$SurfaceSmoothingFWHM"
        --msmsulc-conf="${MSMSulcConf:-MSMSulcStrainFinalconf}"
        --flatmap-root-name="$FlatMapRootName"
        )

    "${queuing_command[@]}" "$HCPPIPEDIR"/PostFreeSurfer/PostFreeSurferPipeline.sh "${args[@]}" || exit $?

    # The following lines are used for interactive debugging to set the positional parameters: $1 $2 $3 ...
    echo "set -- ${args[*]}"

    echo ". ${EnvironmentScript}"
done
