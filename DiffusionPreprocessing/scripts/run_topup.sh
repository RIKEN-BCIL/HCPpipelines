#!/bin/bash

source "${HCPPIPEDIR}/global/scripts/debug.shlib" "$@" # Debugging functions; also sources log.shlib
echo -e "\n START: run_topup"

workingdir=$1
topup_config_file=$2     # 'rule' (or empty): derived from the acquisition by topup_scale.sh; else a config file
# topup through topup_scale.sh: 'rule' derives the configuration from acqparams.txt (readout time)
# and the image header (voxel size), finest lambda = 5.710e-5*t_RO^2*s_PE^4 (Hayashi et al.);
# a config file is passed to topup unchanged. Either way the run is logged and checked for folding.
if [[ "$topup_config_file" == "" || "${topup_config_file,,}" == rule ]] ; then
	TopupScaleConfig=()
else
	TopupScaleConfig=(--config="$topup_config_file")
fi
# Optional 3rd arg: SPECIES (defaults to Human; matches PreFreeSurfer/FreeSurfer convention)
SPECIES=${3:-Human}

# Derive SpeciesLabel from SPECIES (same mapping as PreFreeSurfer/ACPCAlignment.sh)
case $SPECIES in
  *Human*)
    SpeciesLabel="0"
    ;;
  *Chimp*)
    SpeciesLabel="1"
    ;;
  *Macaque*)
    SpeciesLabel="2"
    ;;
  Marmoset)
    SpeciesLabel="3"
    ;;
  NightMonkey)
    SpeciesLabel="4"
    ;;
  *)
    SpeciesLabel=""
    log_Err_Abort "Invalid species: '$SPECIES'. Must be one of: Human, Macaque, Rhesus, Chimp, NightMonkey, Marmoset."
    ;;
esac

if [ "${SpeciesLabel}" = "0" ]; then
	# Human pathway
	"${HCPPIPEDIR}"/global/scripts/topup_scale.sh "${TopupScaleConfig[@]}" --imain=${workingdir}/Pos_Neg_b0 --datain=${workingdir}/acqparams.txt --out=${workingdir}/topup_Pos_Neg_b0 -v --fout=${workingdir}/topup_Pos_Neg_b0_field.nii.gz

	dimt=$(${FSLDIR}/bin/fslval ${workingdir}/Pos_b0 dim4)
	dimt=$((${dimt} + 1))

	echo "Applying topup to get a hifi b0"
	${FSLDIR}/bin/fslroi ${workingdir}/Pos_b0 ${workingdir}/Pos_b01 0 1
	${FSLDIR}/bin/fslroi ${workingdir}/Neg_b0 ${workingdir}/Neg_b01 0 1
	${FSLDIR}/bin/applytopup --imain=${workingdir}/Pos_b01,${workingdir}/Neg_b01 --topup=${workingdir}/topup_Pos_Neg_b0 --datain=${workingdir}/acqparams.txt --inindex=1,${dimt} --out=${workingdir}/hifib0

	if [ ! -f ${workingdir}/hifib0.nii.gz ]; then
		echo "run_topup.sh -- ERROR -- ${FSLDIR}/bin/applytopup failed to generate ${workingdir}/hifib0.nii.gz"
		# Need to add mechanism whereby scripts that invoke this script (run_topup.sh)
		# check for a return code to determine success or failure
	fi

	${FSLDIR}/bin/imrm ${workingdir}/Pos_b0*
	${FSLDIR}/bin/imrm ${workingdir}/Neg_b0*

	echo "Running BET on the hifi b0"
	${FSLDIR}/bin/bet ${workingdir}/hifib0 ${workingdir}/nodif_brain -m -f 0.2

	if [ ! -f ${workingdir}/nodif_brain.nii.gz ]; then
		echo "run_topup.sh -- ERROR -- ${FSLDIR}/bin/bet failed to generate ${workingdir}/nodif_brain.nii.gz"
		# Need to add mechanism whereby scripts that invoke this script (run_topup.sh)
		# check for a return code to determine success or failure
	fi
else
	# NHP pathway: parallel topup + optional T2w-phase-zero variant + per-species BET fraction - TH Jan 2023
	echo -e "\n About to run topup"

	# set up libraries
	export LD_LIBRARY_PATH=/usr/lib64/openmpi/lib/openmpi:$LD_LIBRARY_PATH
	echo "LD_LIBRARY_PATH: $LD_LIBRARY_PATH"

	echo "topup config: ${topup_config_file}"
	echo "SpeciesLabel: ${SpeciesLabel}"

	echo " Running topup"
	"${HCPPIPEDIR}"/global/scripts/topup_scale.sh "${TopupScaleConfig[@]}" --nthr=6 --imain=${workingdir}/Pos_Neg_b0 --datain=${workingdir}/acqparams.txt --out=${workingdir}/topup_Pos_Neg_b0 -v --fout=${workingdir}/topup_Pos_Neg_b0_field.nii.gz --iout=${workingdir}/topup_Pos_Neg_b0
	${FSLDIR}/bin/fslmaths ${workingdir}/topup_Pos_Neg_b0_field.nii.gz -mul 6.283 ${workingdir}/TopupField
	$CARET7DIR/wb_command -volume-gradient ${workingdir}/TopupField.nii.gz ${workingdir}/TopupField_grad.nii.gz -vectors ${workingdir}/TopupField_gradvectors.nii.gz

	if [ $($FSLDIR/bin/imtest ${workingdir}/Pos_Neg_NoZero_b0.nii.gz) = 1 ] ; then # No T2w registration
		echo " Running topup with no phase zero"
		"${HCPPIPEDIR}"/global/scripts/topup_scale.sh "${TopupScaleConfig[@]}" --nthr=6 --imain=${workingdir}/Pos_Neg_NoZero_b0 --datain=${workingdir}/acqparams_NoZero.txt --out=${workingdir}/topup_Pos_Neg_NoZero_b0 -v --fout=${workingdir}/topup_Pos_Neg_NoZero_b0_field.nii.gz --iout=${workingdir}/topup_Pos_Neg_NoZero_b0
		${FSLDIR}/bin/fslmaths ${workingdir}/topup_Pos_Neg_NoZero_b0_field.nii.gz -mul 6.283 ${workingdir}/TopupField_NoZero
		$CARET7DIR/wb_command -volume-gradient ${workingdir}/TopupField_NoZero.nii.gz ${workingdir}/TopupField_NoZero_grad.nii.gz -vectors ${workingdir}/TopupField_NoZero_gradvectors.nii.gz
	fi

	dimt=$(${FSLDIR}/bin/fslval ${workingdir}/Pos_b0 dim4)
	dimt=$((${dimt} + 1))

	echo " Applying topup to get a hifi b0"
	${FSLDIR}/bin/fslroi ${workingdir}/Pos_b0 ${workingdir}/Pos_b01 0 1
	${FSLDIR}/bin/fslroi ${workingdir}/Neg_b0 ${workingdir}/Neg_b01 0 1
	${FSLDIR}/bin/applytopup --imain=${workingdir}/Pos_b01,${workingdir}/Neg_b01 --topup=${workingdir}/topup_Pos_Neg_b0 --datain=${workingdir}/acqparams.txt --inindex=1,${dimt} --out=${workingdir}/hifib0
	if [ $($FSLDIR/bin/imtest ${workingdir}/Pos_Neg_NoZero_b0.nii.gz) = 1 ] ; then # No T2w registration
		${FSLDIR}/bin/applytopup --imain=${workingdir}/Pos_b01,${workingdir}/Neg_b01 --topup=${workingdir}/topup_Pos_Neg_NoZero_b0 --datain=${workingdir}/acqparams_NoZero.txt --inindex=1,${dimt} --out=${workingdir}/hifib0_NoZero
	fi

	if [ ! -f ${workingdir}/hifib0.nii.gz ]; then
		echo "run_topup.sh -- ERROR -- ${FSLDIR}/bin/applytopup failed to generate ${workingdir}/hifib0.nii.gz"
		# Need to add mechanism whereby scripts that invoke this script (run_topup.sh)
		# check for a return code to determine success or failure
	fi

	${FSLDIR}/bin/imrm ${workingdir}/Pos_b0*
	${FSLDIR}/bin/imrm ${workingdir}/Neg_b0*

	echo " Running BET on the hifi b0"
	if   [ $SpeciesLabel = 1 ] ; then
		betfraction=0.3
	elif [ $SpeciesLabel = 2 ] ; then
		betfraction=0.4
	elif [ $SpeciesLabel = 3 ] ; then
		betfraction=0.5
	elif [ $SpeciesLabel -gt 3 ] ; then
		betfraction=0.6
	fi

	${FSLDIR}/bin/bet4animal ${workingdir}/hifib0 ${workingdir}/nodif_brain -m -f ${betfraction} -z ${SpeciesLabel}

	if [ ! -f ${workingdir}/nodif_brain.nii.gz ]; then
		echo "run_topup.sh -- ERROR -- ${FSLDIR}/bin/bet failed to generate ${workingdir}/nodif_brain.nii.gz"
		# Need to add mechanism whereby scripts that invoke this script (run_topup.sh)
		# check for a return code to determine success or failure
	fi
fi

# Quality control of the correction (topup_qc.sh): stretch K, minimum Jacobian (folding), field spread,
# fine-scale roughness, <g^2>/ssd_0 and the safe-K verdict, written to topup_Pos_Neg_b0.topup_stretch_log
# with an HTML report (topup_Pos_Neg_b0.topup_scale.html). A failure here does not affect the correction.
if [ -f ${workingdir}/nodif_brain_mask.nii.gz ] ; then
	case $SpeciesLabel in
		0) qcspecies=human ;;
		2) qcspecies=macaque ;;
		*) qcspecies=$(echo "$SPECIES" | tr '[:upper:]' '[:lower:]') ;;
	esac
	echo " Running topup_qc"
	"${HCPPIPEDIR}"/global/scripts/topup_qc.sh --in=${workingdir}/topup_Pos_Neg_b0 --mask=${workingdir}/nodif_brain_mask \
		--species=${qcspecies} --imain=${workingdir}/Pos_Neg_b0 \
		|| echo "run_topup.sh -- WARNING -- topup_qc.sh failed; the correction itself is unaffected"
fi

echo -e "\n END: run_topup"
