#!/bin/bash

Usage () {
    echo "$(basename $0) --StudyFolder=<path> --Subject=<id> --Species=<species> [options]"
    echo ""
    echo "Options:"
    echo "  --StudyFolder: Path to the study folder containing subject data"
    echo "  --Subject: Subject identifier (multiple subjects can be separated by space or @)"
    echo "  --Species: Species type (Human, Chimp, MacaqueMac30BS, MacaqueCyno, MacaqueRhesus, MacaqueSnow, NightMonkey, Marmoset)"
    echo "  --StrucRes: Structural resolution in mm (--StructRes is also accepted; only used to set up species variables)"
    echo "  --Session: session number(s) in hcppipe_conf.txt, comma or space separated (default: all; --SpecSessionlist is also accepted)"
    echo "  --fMRIName: fMRI run name(s) to process, comma or space separated (default: all runs of the sessions; --Tasklist is also accepted)"
    echo "  --RegName: surface registration, MSMSulc (default) or FS"
    echo "  --fMRIQC: YES, NO or ONLY: QC scene and snapshots (default: YES for Human, NO for NHP since the scene is for human)"
    echo "  --EnvironmentScript: pipeline environment script (default: see user-editable section)"
    echo "  --dry-run: print the pipeline commands without running them"
    echo "  --runlocal: run on this machine, one run at a time, with the output captured to files"
    echo "  --inline: run on this machine with the output to stdout/stderr (e.g. inside a job submitted by a wrapper)"
    echo ""
    echo "fMRI runs are read per subject from Tasklist in <StudyFolder>/<Subject>/RawData/hcppipe_conf.txt (sessions separated by @)"
    echo ""
    exit 1
}

# ==== User-editable section ====
StudyFolder="${HOME}/projects/NHP_Data"

# Space delimited list of subject IDs
Subjlist="SubjectA"

# Pipeline environment script
EnvironmentScript="${HOME}/projects/Pipelines/Examples/Scripts/SetUpHCPPipeline.sh"

# Species label (MacaqueCyno, MacaqueRhesus, MacaqueSnow, Marmoset, NightMonkey, Chimp, Human)
Species="MacaqueRhesus"

#Structural resolution, a mandatory option for SetUpSPECIES.sh
StructRes=0.5

RegName="MSMSulc"
QCMode=""
SpecSessionlist=""
SpecTasklist=""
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
            --Species=*)
                Species=${argument#*=}
                ;;
            --StrucRes=*|--StructRes=*)
                StructRes=${argument#*=}
                ;;
            --Session=*|--SpecSessionlist=*)
                SpecSessionlist=${argument#*=}
                ;;
            --fMRIName=*|--Tasklist=*)
                SpecTasklist=${argument#*=}
                ;;
            --RegName=*)
                RegName=${argument#*=}
                ;;
            --fMRIQC=*)
                QCMode=${argument#*=}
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

SpecSessionlist=${SpecSessionlist//,/ }
SpecTasklist=${SpecTasklist//,/ }
if [ -z "$QCMode" ] ; then
    if [ "$Species" = Human ] ; then QCMode=YES ; else QCMode=NO ; fi
fi

# Requirements for this script
#  installed versions of: FSL, Connectome Workbench (wb_command)
#  environment: HCPPIPEDIR, FSLDIR, CARET7DIR

#Set up pipeline environment variables and software
source "$EnvironmentScript"

source "$HCPPIPEDIR"/Examples/Scripts/SetUpSPECIES.sh --species="$Species" --structres="$StructRes"

# The following variables from the SetUpSpecies.sh are used:
# LowResMeshes
# finalfMRIResolution
# SmoothingFWHM
# GrayordinatesResolution

if [[ $LowResMeshes != "" ]] ; then
  LowResMesh=$(echo $LowResMeshes | sed -e 's/@/ /g' | awk '{print $NF}')
else
  echo "ERROR: cannot find LowResMeshes"
  exit 1;
fi

# Log the originating call
echo "$(basename $0) $@"

#NOTE: syntax for QUEUE has changed compared to earlier pipeline releases,
#DO NOT include "-q " at the beginning
#default to no queue, implying run local
QUEUE=""
#QUEUE="long.q"

if [[ "${RunInline}" == "TRUE" ]] ; then
    queuing_command=()
elif [[ "${RunLocal}" == "TRUE" || "$QUEUE" == "" ]] ; then
    echo "About to locally run ${HCPPIPEDIR}/fMRISurface/GenericfMRISurfaceProcessingPipeline.sh"
    queuing_command=("$HCPPIPEDIR"/global/scripts/captureoutput.sh)
else
    echo "About to use fsl_sub to queue ${HCPPIPEDIR}/fMRISurface/GenericfMRISurfaceProcessingPipeline.sh"
    queuing_command=("$FSLDIR/bin/fsl_sub" -q "$QUEUE")
fi
if [ "$DryRun" = "TRUE" ] ; then
    queuing_command=(echo)
fi

########################################## INPUTS ##########################################

# Scripts called by this script do assume they run on the outputs of the
# GenericfMRIVolumeProcessingPipeline

######################################### DO WORK ##########################################

for Subject in ${Subjlist//@/ } ; do
    echo $Subject

    unset Tasklist
    if [ -e ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt ] ; then
        source ${StudyFolder}/${Subject}/RawData/hcppipe_conf.txt
    else
        echo "Cannot find hcppipe_conf.txt in ${Subject}/RawData";
        echo "Exiting without processing.";
        exit 1;
    fi

    OrigTasklist=$(echo $Tasklist | sed -e 's/^@//g' | sed -e 's/@$//g')
    if [ -n "$SpecSessionlist" ] ; then
        Sessionlist="$SpecSessionlist"
    else
        nsession=$(echo $OrigTasklist | awk -F"@" '{print NF}')
        Sessionlist=$(seq 1 $nsession)
    fi

    RunTasklist=""
    for session in $Sessionlist ; do
        for fMRIName in $(echo $OrigTasklist | cut -d '@' -f $session) ; do
            fMRIName=$(basename $(remove_ext $fMRIName))
            if [ -n "$SpecTasklist" ] && ! [[ " $SpecTasklist " == *" $fMRIName "* ]] ; then
                continue
            fi
            RunTasklist+="$fMRIName "
        done
    done
    echo "RunTasklist: $RunTasklist"

    for fMRIName in $RunTasklist ; do
        args=(
            --path="$StudyFolder"
            --subject="$Subject"
            --fmriname="$fMRIName"
            --lowresmesh="$LowResMesh"
            --fmrires="$FinalfMRIResolution"
            --smoothingFWHM="$SmoothingFWHM"
            --grayordinatesres="$GrayordinatesResolution"
            --regname="$RegName"
            --fmri-qc="$QCMode"
            --species="$Species"
            )
        "${queuing_command[@]}" "$HCPPIPEDIR"/fMRISurface/GenericfMRISurfaceProcessingPipeline.sh "${args[@]}" || exit $?

        # The following lines are used for interactive debugging to set the positional parameters: $1 $2 $3 ...
        echo "set -- ${args[*]}"
        echo ". ${EnvironmentScript}"
    done #for fMRIName
done #for Subject
