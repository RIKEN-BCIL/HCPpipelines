#!/bin/bash
# Re-run only the thickness part of PostFreeSurfer for a session whose ?h.thickness was recomputed
# (FreeSurfer/scripts/RecomputeThicknessNHP.sh): native thickness GIFTI, 164k and low-res meshes, CIFTI.
# Same commands as FreeSurfer2CaretConvertAndRegisterNonlinear.sh; surfaces, registration and the medial-wall ROI
# (roi.native) are not changed. Then run CreateMyelinMaps.sh with the arguments PostFreeSurfer used (corrThickness,
# MyelinMap, SmoothedMyelinMap and the _BC maps depend on the thickness). - TH 2026
#
# Usage: PostFreeSurferThicknessMyelinNHP.sh <StudyFolder> <Session> <RegName (MSMSulc|FS)> <HighResMesh> <LowResMeshes (32@20)>
set -e
StudyFolder=$1; Session=$2; RegName=$3; HighResMesh=$4; LowResMeshes=$5
[ -n "$LowResMeshes" ] || { echo "Usage: $(basename $0) <StudyFolder> <Session> <RegName> <HighResMesh> <LowResMeshes>"; exit 1; }
WB=${CARET7DIR}/wb_command
A="$StudyFolder/$Session/MNINonLinear"; NF=Native; T1wFolder="$StudyFolder/$Session/T1w"; FS="$T1wFolder/$Session"
for Hemisphere in L R; do
    if [ $Hemisphere = L ]; then hemisphere=l; Structure=CORTEX_LEFT; else hemisphere=r; Structure=CORTEX_RIGHT; fi
    if [ "$RegName" = MSMSulc ]; then RegSphere="$A/$NF/$Session.$Hemisphere.sphere.MSMSulc.native.surf.gii"
    else RegSphere="$A/$NF/$Session.$Hemisphere.sphere.reg.reg_LR.native.surf.gii"; fi
    out="$A/$NF/$Session.$Hemisphere.thickness.native.shape.gii"
    mris_convert -c "$FS/surf/${hemisphere}h.thickness" "$FS/surf/${hemisphere}h.white" "$out"
    # FS7+ mris_convert adds an 'lh.'/'rh.' prefix to the output name
    [ -e "$A/$NF/${hemisphere}h.$Session.$Hemisphere.thickness.native.shape.gii" ] && mv -f "$A/$NF/${hemisphere}h.$Session.$Hemisphere.thickness.native.shape.gii" "$out"
    $WB -set-structure "$out" $Structure
    $WB -metric-math "var * -1" "$out" -var var "$out"
    $WB -set-map-names "$out" -map 1 "${Session}_${Hemisphere}_Thickness"
    $WB -metric-math "abs(thickness)" "$out" -var thickness "$out"
    $WB -metric-palette "$out" MODE_AUTO_SCALE_PERCENTAGE -pos-percent 4 96 -interpolate true -palette-name videen_style -disp-pos true -disp-neg false -disp-zero false
    $WB -metric-dilate "$out" "$A/$NF/$Session.$Hemisphere.midthickness.native.surf.gii" 10 "$out" -nearest
    $WB -metric-mask "$out" "$A/$NF/$Session.$Hemisphere.roi.native.shape.gii" "$out"
    $WB -metric-resample "$out" "$RegSphere" "$A/$Session.$Hemisphere.sphere.${HighResMesh}k_fs_LR.surf.gii" ADAP_BARY_AREA "$A/$Session.$Hemisphere.thickness.${HighResMesh}k_fs_LR.shape.gii" \
        -area-surfs "$T1wFolder/$NF/$Session.$Hemisphere.midthickness.native.surf.gii" "$A/$Session.$Hemisphere.midthickness.${HighResMesh}k_fs_LR.surf.gii" -current-roi "$A/$NF/$Session.$Hemisphere.roi.native.shape.gii"
    $WB -metric-mask "$A/$Session.$Hemisphere.thickness.${HighResMesh}k_fs_LR.shape.gii" "$A/$Session.$Hemisphere.atlasroi.${HighResMesh}k_fs_LR.shape.gii" "$A/$Session.$Hemisphere.thickness.${HighResMesh}k_fs_LR.shape.gii"
    for LowResMesh in ${LowResMeshes//@/ }; do
        F="$A/fsaverage_LR${LowResMesh}k"
        $WB -metric-resample "$out" "$RegSphere" "$F/$Session.$Hemisphere.sphere.${LowResMesh}k_fs_LR.surf.gii" ADAP_BARY_AREA "$F/$Session.$Hemisphere.thickness.${LowResMesh}k_fs_LR.shape.gii" \
            -area-surfs "$T1wFolder/$NF/$Session.$Hemisphere.midthickness.native.surf.gii" "$F/$Session.$Hemisphere.midthickness.${LowResMesh}k_fs_LR.surf.gii" -current-roi "$A/$NF/$Session.$Hemisphere.roi.native.shape.gii"
        $WB -metric-mask "$F/$Session.$Hemisphere.thickness.${LowResMesh}k_fs_LR.shape.gii" "$F/$Session.$Hemisphere.atlasroi.${LowResMesh}k_fs_LR.shape.gii" "$F/$Session.$Hemisphere.thickness.${LowResMesh}k_fs_LR.shape.gii"
    done
done
STRINGS="$A/$NF@native@roi $A@${HighResMesh}k_fs_LR@atlasroi"
for LowResMesh in ${LowResMeshes//@/ }; do STRINGS+=" $A/fsaverage_LR${LowResMesh}k@${LowResMesh}k_fs_LR@atlasroi"; done
for STRING in $STRINGS; do
    Folder=${STRING%%@*}; rest=${STRING#*@}; Mesh=${rest%%@*}; ROI=${rest#*@}
    d="$Folder/$Session.thickness.$Mesh.dscalar.nii"
    $WB -cifti-create-dense-scalar "$d" -left-metric "$Folder/$Session.L.thickness.$Mesh.shape.gii" -roi-left "$Folder/$Session.L.$ROI.$Mesh.shape.gii" \
        -right-metric "$Folder/$Session.R.thickness.$Mesh.shape.gii" -roi-right "$Folder/$Session.R.$ROI.$Mesh.shape.gii"
    $WB -set-map-names "$d" -map 1 "${Session}_Thickness"
    $WB -cifti-palette "$d" MODE_AUTO_SCALE_PERCENTAGE "$d" -pos-percent 4 96 -interpolate true -palette-name videen_style -disp-pos true -disp-neg false -disp-zero false
done
echo "thickness GIFTI/CIFTI updated: $StudyFolder/$Session"
