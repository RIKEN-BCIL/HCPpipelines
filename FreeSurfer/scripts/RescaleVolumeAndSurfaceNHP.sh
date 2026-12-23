#! /bin/bash
# RescaleVolumeAndSurfaceNHP.sh

#set -eu

Usage_exit (){
echo "RescaleVolumeAndSurfaceNHP.sh <SubjectDIR> <SubjectID> <ScaleVolumeMatrix (world.mat)> <T1wImage> <T2wImage> <FLAIR|T2|NONE> [ScaleSuffix]"
echo
echo "Undo the NHP scaling of volumes for FreeSurfer, and also fix the scaling of surfaces, sulc, and thickness to real space"
exit 0;
}
[ "$6" = "" ] && Usage_exit

# ------------------------------------------------------------------------------
#  Check that HCPPIPEDIR is defined and Load Function Libraries
# ------------------------------------------------------------------------------

if [ -z "${HCPPIPEDIR}" ]; then
  echo "${script_name}: ABORTING: HCPPIPEDIR environment variable must be set"
  exit 1
fi

source "${HCPPIPEDIR}/global/scripts/debug.shlib" "$@"         # Debugging functions; also sources log.shlib
source "${HCPPIPEDIR}/global/scripts/fs_version.shlib"   # Provides validate_freesurfer_version


# ------------------------------------------------------------------------------
#  Verify required environment variables are set and log value
# ------------------------------------------------------------------------------
validate_freesurfer_version

if [[ $(( ${freesurfer_primary_version} )) -lt 5 ]] ; then
	# e.g. 4.y.z, 5.y.z
	log_Err_Abort "FreeSurfer version 5.3.0 or greater is required."
fi

log_Check_Env_Var HCPPIPEDIR
log_Check_Env_Var FSLDIR

SubjectDIR="$1" 
SubjectID="$2"
ScaleVolumeTransform="$3"
T1wImage=$(remove_ext "$4")
T2wImage=$(remove_ext "$5")
t2_or_flair="$6"
ScaleSuffix="${7:-_scaled}"

log_Msg "START: RescaleVolumeAndSurface"
log_Msg "Moving $SubjectID to ${SubjectID}${ScaleSuffix}"
mv "$SubjectDIR"/"$SubjectID" "$SubjectDIR"/"$SubjectID""$ScaleSuffix"

mridir=$SubjectDIR/$SubjectID/mri
surfdir=$SubjectDIR/$SubjectID/surf
labeldir=$SubjectDIR/$SubjectID/label
scaledmridir="$SubjectDIR"/"$SubjectID""$ScaleSuffix"/mri
scaledsurfdir="$SubjectDIR"/"$SubjectID""$ScaleSuffix"/surf
scaledlabeldir="$SubjectDIR"/"$SubjectID""$ScaleSuffix"/label

mkdir -p ${mridir}/transforms
mkdir -p ${mridir}/orig
mkdir -p ${surfdir}
mkdir -p ${labeldir}
# keep the recon-all scripts dir (build-stamp.txt is read by PostFreeSurfer to tell the FreeSurfer version)
cp -rp "$SubjectDIR"/"$SubjectID""$ScaleSuffix"/scripts "$SubjectDIR"/"$SubjectID"/
cp $ScaleVolumeTransform ${mridir}/transforms/real2fs.world.mat 
ScaleVolumeTransformRoot=${mridir}/transforms/real2fs
ScaleFactor=$(cat ${ScaleVolumeTransformRoot}.world.mat | awk 'NR==1 {print $1}')
RescaleFactor=$(cat ${ScaleVolumeTransformRoot}.world.mat | awk 'NR==1 {print 1/$1}')
RescaleVolumeTransform=${mridir}/transforms/fs2real

# ----------------------------------------------------------------------
log_Msg "Checking PreFS inputs" 
# ----------------------------------------------------------------------
# copying current PreFreesurfer outputs (T1w_acpc_dc_restore & T2w_acpc_dc_restore)
mri_convert "$T1wImage".nii.gz ${mridir}/rawavg.mgz
if [ "$T2wImage" != NONE ] ; then 
	mri_convert "$T2wImage".nii.gz ${mridir}/orig/${t2_or_flair}raw.mgz
fi
# ----------------------------------------------------------------------
log_Msg "Checking FS inputs"
# ----------------------------------------------------------------------
# copying current FS input and rescale
mri_convert ${scaledmridir}/orig/001.mgz ${scaledmridir}/orig/001.nii.gz
${HCPPIPEDIR}/global/scripts/ScaleVolumeNHP.sh ${scaledmridir}/orig/001.nii.gz $RescaleFactor ${mridir}/orig/RescaledT1w.nii.gz ${RescaleVolumeTransform}.world.mat

# test difference between current PreFS and FS volumes
mri_convert ${mridir}/rawavg.mgz ${mridir}/orig/rawavg.nii.gz
# QC only: the FS input can have another grid than the current T1w (e.g. an older FS6 subject), then skip - TH 2026
if [ "$(fslinfo ${mridir}/orig/RescaledT1w.nii.gz | awk '/^dim[123]/{printf $2" "}')" = "$(fslinfo ${mridir}/orig/rawavg.nii.gz | awk '/^dim[123]/{printf $2" "}')" ] ; then
	fslmaths ${mridir}/orig/RescaledT1w.nii.gz -sub ${mridir}/orig/rawavg.nii.gz -abs ${mridir}/orig/absdiff_RescaledT1w-rawavg.nii.gz
	absdiff=$(fslstats ${mridir}/orig/absdiff_RescaledT1w-rawavg.nii.gz -m -p 50)
	echo $absdiff >  ${mridir}/orig/absdiff_RescaledT1w-rawavg.txt
	imrm ${mridir}/orig/absdiff_RescaledT1w-rawavg.nii.gz
	log_Msg "absolute diff btw rescaled T1w (RescaledT1w) and native T1w (rawavg): $absdiff (mean and median)"
	log_Msg "If the absdiff is too large, something is wrong and you need to correct it"
else
	log_Warn "the FS input (orig/001.mgz) and the current T1w have different grids; skipping the absdiff QC"
fi


# ----------------------------------------------------------------------
log_Msg "Creating conform space"
# ----------------------------------------------------------------------
mri_convert ${scaledmridir}/orig.mgz ${scaledmridir}/orig.nii.gz
${HCPPIPEDIR}/global/scripts/ScaleVolumeNHP.sh ${scaledmridir}/orig.nii.gz $RescaleFactor ${mridir}/orig.nii.gz 
mri_convert ${mridir}/orig.nii.gz ${mridir}/orig.mgz

# ----------------------------------------------------------------------
log_Msg "Calculating transformation matrices"
# ----------------------------------------------------------------------
$CARET7DIR/wb_command -convert-affine -from-world ${RescaleVolumeTransform}.world.mat -to-flirt ${RescaleVolumeTransform}.mat ${scaledmridir}/orig.nii.gz $mridir/orig.nii.gz
lta_convert --infsl ${RescaleVolumeTransform}.mat --outmni ${RescaleVolumeTransform}.xfm --src ${scaledmridir}/orig.mgz --trg ${mridir}/orig.mgz
lta_convert --infsl ${RescaleVolumeTransform}.mat --outreg ${RescaleVolumeTransform}.dat --src ${scaledmridir}/orig.mgz --trg ${mridir}/orig.mgz
lta_convert --infsl ${RescaleVolumeTransform}.mat --outlta ${RescaleVolumeTransform}.lta --src ${scaledmridir}/orig.mgz --trg ${mridir}/orig.mgz
cp ${RescaleVolumeTransform}.mat  ${scaledmridir}/transforms/

if [ "$T2wImage" != NONE ] ; then
	$CARET7DIR/wb_command -convert-affine -from-world ${ScaleVolumeTransformRoot}.world.mat -to-flirt ${ScaleVolumeTransformRoot}.mat ${mridir}/orig/rawavg.nii.gz ${scaledmridir}/orig/001.nii.gz
	lta_convert --infsl ${ScaleVolumeTransformRoot}.mat --outlta ${ScaleVolumeTransformRoot}.lta --src ${mridir}/orig/${t2_or_flair}raw.mgz --trg ${scaledmridir}/orig/${t2_or_flair}raw.mgz

	# The hires T2/FLAIR intensity volumes produced in the scaled FS subject have different
	# names/spaces between FS6 and FS7:
	#   FS6 (-conf2hires): rawavg.${T2}.prenorm.mgz / rawavg.${T2}.norm.mgz   (rawavg space)
	#   FS7 (-hires native): ${T2}.prenorm.mgz / ${T2}.norm.mgz               (orig space)
	# Detect whichever exists; both get rescaled to native as rawavg.${T2}.*.mgz below. - TH
	if [ -e ${scaledmridir}/rawavg.${t2_or_flair}.prenorm.mgz ] ; then
		t2prenorm_src=rawavg.${t2_or_flair}.prenorm.mgz
		t2norm_src=rawavg.${t2_or_flair}.norm.mgz
	else
		t2prenorm_src=${t2_or_flair}.prenorm.mgz
		t2norm_src=${t2_or_flair}.norm.mgz
	fi
fi

# ----------------------------------------------------------------------
log_Msg "Rescaling volumes"
# ----------------------------------------------------------------------
# Rescaling voxel size (note that data is not virtually resampled). Thus resampling type (e.g. trilinear vs nearest) is irrelevant.
# NOTE: the T2/FLAIR prenorm/norm volumes are rescaled explicitly below (their source name
# differs from the rawavg.* destination under FS7), so they are NOT listed in volsf here. - TH
if ((freesurfer_primary_version >= 6)) && [[ $(echo "$ScaleFactor < 6" | bc) == 1 ]] ; then  # brain is larger than the rat
	volsf="brain.finalsurfs.mgz "
	# norm.mgz is not used by the cross-sectional PostFreeSurfer, but the longitudinal
	# PostFreeSurferPipelineLongPrep.sh reads the timepoint's native norm.mgz to build the
	# cross->norm resample transform, so it has to exist in the native subject too. On human
	# data the FreeSurfer and native spaces coincide and it is simply there; for NHP, where
	# FreeSurfer runs in the scaled space, it would otherwise be missing. UCHAR, like the rest
	# of this list. - TH 2026
	volsu="norm.mgz aseg.presurf.mgz aseg.auto.mgz filled.mgz wm.mgz aparc+aseg.mgz aparc.a2009s+aseg.mgz ribbon.edit.mgz"
	if [ "$T2wImage" != NONE ] ; then
		# Build the native-space ${T2}raw.lta (recorded transform; not used downstream for QC).
		# FS6 provided ${T2}raw.rawavg.lta; FS7 provides ${T2}raw.lta (T2raw->scaled orig).
		# Guard existence so a missing file never segfaults mri_concatenate_lta and blocks rescale.
		if [ -e ${scaledmridir}/transforms/${t2_or_flair}raw.rawavg.lta ] ; then
			mri_concatenate_lta ${ScaleVolumeTransformRoot}.lta ${scaledmridir}/transforms/${t2_or_flair}raw.rawavg.lta ${scaledmridir}/transforms/real2fs2${t2_or_flair}raw.lta
			mri_concatenate_lta ${scaledmridir}/transforms/real2fs2${t2_or_flair}raw.lta ${RescaleVolumeTransform}.lta ${mridir}/transforms/${t2_or_flair}raw.lta
		elif [ -e ${scaledmridir}/transforms/${t2_or_flair}raw.lta ] ; then
			# FS7: prepend ScaleVolumeTransformRoot.lta (native T2raw->scaled T2raw) like the FS6
			# branch above, otherwise a residual 1/ScaleFactor (e.g. 0.5) scale leaks into
			# T2wtoT1w.mat and shrinks T2w_restore. - TH
			mri_concatenate_lta ${ScaleVolumeTransformRoot}.lta ${scaledmridir}/transforms/${t2_or_flair}raw.lta ${scaledmridir}/transforms/real2fs2${t2_or_flair}raw.lta
			mri_concatenate_lta ${scaledmridir}/transforms/real2fs2${t2_or_flair}raw.lta ${RescaleVolumeTransform}.lta ${mridir}/transforms/${t2_or_flair}raw.lta
		else
			log_Msg "NOTE: no ${t2_or_flair}raw(.rawavg).lta in scaled dir; skipping native ${t2_or_flair}raw.lta"
		fi
	fi
else
	volsf="brain.finalsurfs.mgz "
	volsu="norm.mgz wm.asegedit.mgz filled.mgz wm.mgz aseg.presurf.mgz aseg.auto.mgz aparc+aseg.mgz aparc.a2009s+aseg.mgz ribbon.edit.mgz"
fi

for vol in $volsf ; do
	if [ -e ${scaledmridir}/${vol} ] ; then
		log_Msg " $vol"
		mri_convert -at "${RescaleVolumeTransform}.xfm" -rl ${mridir}/orig.mgz ${scaledmridir}/${vol} ${mridir}/${vol}
	fi	
done

for vol in $volsu ; do
	if [ -e ${scaledmridir}/${vol} ] ; then
		log_Msg " $vol"
		mri_convert -odt uchar -at "${RescaleVolumeTransform}.xfm" -rl ${mridir}/orig.mgz ${scaledmridir}/${vol} ${mridir}/${vol}
	fi
done

# Rescale the hires T2/FLAIR intensity volumes to native space. The source name (detected
# above) may differ from the rawavg.* destination name that downstream QC expects under FS7.
if [ "$T2wImage" != NONE ] ; then
	for pair in "${t2prenorm_src}:rawavg.${t2_or_flair}.prenorm.mgz" "${t2norm_src}:rawavg.${t2_or_flair}.norm.mgz" ; do
		src="${pair%%:*}" ; dst="${pair##*:}"
		if [ -e ${scaledmridir}/${src} ] ; then
			log_Msg " ${src} -> ${dst}"
			mri_convert -at "${RescaleVolumeTransform}.xfm" -rl ${mridir}/orig.mgz ${scaledmridir}/${src} ${mridir}/${dst}
		fi
	done
fi

cp ${mridir}/aseg.auto.mgz ${mridir}/aseg.mgz
cp ${mridir}/aseg.auto.mgz ${mridir}/wmparc.mgz

# ----------------------------------------------------------------------
log_Msg "Rescaling or copying surface data"
# ----------------------------------------------------------------------
if ((freesurfer_primary_version >= 6)) && [[ $(echo "$ScaleFactor < 6" | bc) == 1 ]] ; then
	surfs="white pial orig"
else
	surfs="white.preaparc orig"
fi

export SUBJECTS_DIR="$SubjectDIR"
for hemi in lh rh ; do
	for surf in $surfs; do
	log_Msg " ${hemi}.${surf}"
		mri_surf2surf --s "$SubjectID"${ScaleSuffix} --sval-xyz $surf --reg-inv "${RescaleVolumeTransform}.dat" ${mridir}/orig.mgz --tval-xyz ${scaledmridir}/orig.mgz --tval ${scaledsurfdir}/${hemi}.${surf}_temp --hemi $hemi
		mv ${scaledsurfdir}/${hemi}.${surf}_temp ${surfdir}/${hemi}.${surf}
	done
done

for hemi in lh rh ; do
	for surf in sphere sphere.reg curv sulc; do
		cp ${scaledsurfdir}/${hemi}.${surf} ${surfdir}/${hemi}.${surf} 
	done
	if [ $(echo "$ScaleFactor == 1" | bc) != 1 ] ; then
		mris_calc -o ${surfdir}/${hemi}.thickness ${scaledsurfdir}/${hemi}.thickness div $ScaleFactor
		mris_calc -o ${surfdir}/${hemi}.sulc ${scaledsurfdir}/${hemi}.sulc div $ScaleFactor
	else 
		cp ${scaledsurfdir}/${hemi}.thickness ${surfdir}/${hemi}.thickness
		cp ${scaledsurfdir}/${hemi}.sulc ${surfdir}/${hemi}.sulc
	fi
	for label in cortex.label aparc.annot; do
		cp ${scaledlabeldir}/${hemi}.${label} ${labeldir}/${hemi}.${label}
	done
	for annot in aparc.a2009s.annot ; do
		if [ -e ${scaledlabeldir}/${hemi}.${annot} ] ; then
			cp ${scaledlabeldir}/${hemi}.${annot} ${labeldir}/${hemi}.${annot}
		fi
	done
done

# ----------------------------------------------------------------------
log_Msg "End: RescaleVolumeAndSurfaceNHP.sh"
# ----------------------------------------------------------------------


