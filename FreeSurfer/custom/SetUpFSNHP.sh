#! /bin/bash

# Species specific config file for recon-all.v6.hiresNHP

# Takuya Hayashi, RIKEN Japan
# Akiko Uematsu, RIKEN Japan
# Chad Donahue, Washington University St. Louis, USA
# Matthew F Glasser, Washington University St. Louis, USA
# Copyright (c) 2018-2024
# All rights reserved.

SkullStripMethod=PreFS                                             # PreFS or FS. PreFS method is recommended for NHP - TH Feb 2024

SPECIES="$1"
isFLAIR="$2"    #NOTE: must be "0" or "1"
isT1wDivFLAIR="$3" #NOTE: must be "0" or "1"


if [[ "$SPECIES" == *Human* ]] ; then

  IntensityCor="FAST"
  TemplateWMSkeleton="NONE"
  mri_segment_args=""
  mri_fill_args="-C 0 0 27"
  T2normSigma=""
  VariableSigma=""
  PialSigma=""
  SmoothNiter=""
  NSigmaAbove=""
  NSigmaBelow=""
  WMProjAbs="2"
  VariableSigmaFS5="8"                                        # FS5.3.0 HighResPial
  MaxThickness="6"                                            # FS5.3.0 HighResPial
  GreySigma="5"                                               # FS5.3.0 HighResPial
  BiasFieldFastSmoothingSigma=""  # = 20*$ScaleFactor
  GCAdir="${FREESURFER_HOME}/average"
  GCA="RB_all_2016-05-10.vc700.gca"
  AvgCurvTif="average.curvature.filled.buckner40.tif"

elif [[ "$SPECIES" == *Chimp* ]] ; then

  IntensityCor="FAST"
  TemplateWMSkeleton="NONE"
  BiasFieldFastSmoothingSigma="25"                            # = 20*ScaleFactor
  StrongBias="FALSE"                                           # strong bias in T1w (off, as in dev.fs6 production)
  mri_normalize_args="-sigma 10 -gentle"                      # = 8*ScaleFactor.
  mri_segment_args=""
  initcc="128 110 125"                                        # FS5.3.0 voxel coordinate in orig.mgz and wm.mgz
  mri_fill_args="-C 0 -8 21"                                  # mm coordinate in orig.mgz and wm.mgz
  mris_inflate1_args="-n 250"                                  # set higher # of iterations (default=10) to avoid "white surface short cut"
  T1normSigma=""
  T2normSigma="20"
  VariableSigma="3"
  PialSigma="2"
  SmoothNiter="1"
  if ((isFLAIR)) ; then                                       # control with FLAIR for pial tuning
      NSigmaAbove="3"                                         # 3: FS6 default
      NSigmaBelow="3"                                         # 3: FS6 default
  else                                                        # control with T2w
    NSigmaAbove="2"                                           # 2: FS6 default (as in dev.fs6); conf2hires/FS6 only
    NSigmaBelow="3"                                           # 3: FS6 default
  fi
  WMProjAbs="1"
  MaxThickness="8"                                            # FS6 conf2hires
  CopyBiasFromConf="TRUE"                                     # FS6 conf2hires

  VariableSigmaFS5="8"                                        # FS5.3.0 HighResPial
  MaxThicknessFS5="5"                                         # FS5.3.0 HighResPial
  GreySigmaFS5="5"                                            # FS5.3.0 HighResPial
  BrainTemplate="ChimpYerkes29"
  GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"   # was .../ChimpYerkes29 (no fsaverage) -> GCA/tif not found
  GCA="RB_ChimpYerkes29_2026-07-22.gca"                                 # chimp-retrained GCA (2026-07-22), as in dev.fs6
  AvgCurvTif="average.curvature.filled.buckner40.tif"
  # high-myelin white-surface correction: species ?h.high-myelin.label on fsaverage ico7 frame
  # (built from ChimpYerkes29 group SmoothedMyelinMap_BC, manually refined). Consumed by
  # recon-all.v7.hiresNHP -high-myelin via -high-myelin-label-dir; mapped to subject native
  # through ?h.sphere.reg. Kept in the repo's global/templates tree (HCPPIPEDIR-relative).
  HighMyelinLabelDir="${HCPPIPEDIR}/global/templates/NHP_NNP/ChimpYerkes29/fsaverage"

elif [[ "$SPECIES" == *Macaque* ]] ; then                            # tuned by TH and AU

  # IntensityCor
  IntensityCor="FAST"
  BiasFieldFastSmoothingSigma="40"                            # = 20*ScaleFactor
  StrongBias="TRUE"                                            # strong bias in T1w

  # recon-all.v6.hiresNHP
  mri_normalize_args="-sigma 16 -gentle"                      # = 8*ScaleFactor. FS6 default sigma=8

  mris_make_surfaces_args=""
  initcc="128 98 124"                                         # FS5.3.0 voxel coordinate in orig.mgz and wm.mgz
  mri_fill_args="-C 0 -3 8 -fillven 1 -topofix norm.mgz"      # mm coordinate in orig.mgz and wm.mgz
  mris_inflate1_args="-n 250"                                 # set higher # of iterations (default=10) to avoid "white surface short cut"
  mris_sphere_args=" -RADIUS 55 -remove_negative 1"

  if [[ "$SPECIES" == *30BS* ]] ; then                          # Rhesus and Cyno hybrid template

    BrainTemplate="Mac30BS"
    GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage" #Template Dir with FreeSurfer NHP GCA and TIF files
    GCA="RB_all_2016-05-10.vc700.gca"                           # was unset after the per-subspecies split; macaque-common value in dev.fs6
    GCASkull="RB_all_withskull_2016-05-10.vc700.gca"
    TemplateWMSkeleton="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/MNINonLinear/${BrainTemplate}_wmskeleton.nii.gz"

  elif [[ "$SPECIES" == *Cyno* ]] ; then                        # Cynomolgus (Macaca fascicularis)

    #WMSeg_wlo="95"                                      # suppress white matter surface invasion to cortical ribbon  e.g. M174
    #mri_segment_args="-wlo $WMSeg_wlo"
    BrainTemplate="Mac25Cyno"
    GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
    GCA="SpecMac25cyno_2024-02-23.gca"
    GCASkull="SpecMac25cyno_withskull_2024-02-23.gca"
    TemplateWMSkeleton="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/MNINonLinear/${BrainTemplate}_wmskeleton_0.5mm.nii.gz"

  elif [[ "$SPECIES" == *Rhesus* ]] ; then                      # Rhesus (Macaca mulatta)

    BrainTemplate="Mac25Rhesus"
    GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
    GCA="SpecMac25Rhesus_2024-01-23.gca"
    GCASkull="SpecMac25Rhesus_withskull_2024-01-23.gca"
    TemplateWMSkeleton="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/MNINonLinear/${BrainTemplate}_wmskeleton_0.5mm.nii.gz"

  elif [[ "$SPECIES" == *Snow* ]] ; then                        # Japanese snow monkey (Macaca fuscata)

    BrainTemplate="Mac6Snow"
    GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
    GCA="RB_all_2016-05-10.vc700.gca"
    GCASkull="RB_all_withskull_2016-05-10.vc700.gca"
    TemplateWMSkeleton="NONE"                                 # wmskeleton is not effective for snow monkey

  else
    echo "No Macaque subspecies matched the provided species name: $SPECIES" 1>&2
    exit 1
  fi

  if [[ "$SPECIES" == *30BS* ]] ; then
    AvgCurvTif="average.curvature.2017-12-09.tif"              # Mac30BS has no 2023-06-06 tif; its own 2017-12-09 one
  else
    AvgCurvTif="average.curvature.2023-06-06.tif"
  fi

  # conf2hires () {
  T1normSigma=""
  T2normSigma="50"                                            # FS6 default=8, NHP has bias with larger sigma
  #T2normSigma="20"                                            # FS6 default=8, NHP has bias with larger sigma

  VariableSigma="6"                                           # FS6 default=3, larger value needed for smaller brain, in-vivo: 5, ex-vivo:6
  PialSigma="2"                                               # control pial w/o T2 (woT2pial). FS6 default=2,
  WhiteSigma="2"
  SmoothNiter="1"                                             # default: 2, 1 for hires
  SmoothNiterPial=""                                          # for woT2pial & pial

  if ((isFLAIR)) ; then                                       # control with FLAIR for pial tuning
    NSigmaAbove="3"                                           # T2w/FLAIR version, default=3
    NSigmaBelow="3"                                           # T2w/FLAIR version, default=3
  elif ((isT1wDivFLAIR)) ; then                               # control with T1w/FLAIR
    NSigmaAbove="3"                                           # 3: highres FLAIR (Autio et al.)
    NSigmaBelow="4"                                           # 4: highres FLAIR (Autio et al.)
  else                                                        # control with T2w
    NSigmaAbove="0"                                           # 2: FS6 default
    NSigmaBelow="3"                                           # 3: FS6 default
  fi
  WMProjAbs="0.7"                                             # effective for bbregister
  MaxThickness="8"                                            # FS6 conf2hires
  CopyBiasFromConf="TRUE"                                     # FS6 conf2hires
  #} #conf2hires

  VariableSigmaFS5="8"                                        # FS5.3.0 HighResPial
  MaxThicknessFS5="4"                                         # FS5.3.0 HighResPial
  GreySigmaFS5="5"                                            # FS5.3.0 HighResPial

elif [[ "$SPECIES" = Marmoset ]] ; then                            # tuned by AU and TH

  IntensityCor="FAST"
  BiasFieldFastSmoothingSigma="100"                           # = 20*ScaleFactor
  mri_normalize_args="-sigma 50 -gentle"                      #
  #WMSeg_wlo="70"                                             # set smaller value to suppress "pial-inflation failure" e.g. 70
  #WMSeg_ghi="95"                                             #
  #mri_segment_args="-wlo $WMSeg_wlo -ghi $WMSeg_ghi"

  initcc="128 106 122"                                        # FS5.3.0 voxel coordinate in orig.mgz and wm.mgz
  mri_fill_args="-C 0 -3 3 -fillven 1 -topofix norm.mgz"
  mris_inflate1_args="-n 250"                                 # set higher # of iterations (default=10) to suppress "white surface short cut"
  mris_sphere_args=" -RADIUS 15 -remove_negative 1"

  mris_make_surfaces_args=""                                  # recon-all, init white (e.g. white.preaparc)
  # conf2hires () {
  T1normSigma=""                                              # sigma used in conf2hires
  T2normSigma="50"                                            # sigma used in conf2hires, FS6 default=8, NHP has bias with larger sigma

  #MIN_GRAY_AT_WHITE_BORDER="24"                               # min_gray_at_white_border = gray_mean-gray_std ;
  #MAX_GRAY_AT_CSF_BORDER="24"                                 # max_gray_at_csf_border = gray_mean-0.5*gray_std ;# A180309 gray_mean=48, gray_std=6
  #MIN_GRAY_AT_CSF_BORDER="8"                                  # min_gray_at_csf_border = gray_mean - variablesigma*gray_std ;
  #MAX_GRAY="80"                                               # max_gray = white_mean-white_std  # A18030902 white_mean=95, white_std=15
  #MAX_CSF="$MIN_GRAY_AT_CSF_BORDER"                           # max_csf = gray_mean - variablesigma*gray_std

  VariableSigma="9"                                           # set larger value to suppress "pial-inflation failure" in small brain
  PialSigma="4"                                               # set larger value to suppress "pial-inflation failure" in small brain
  WhiteSigma="2"
  SmoothNiter="2"                                             # for white in conf2hires
  SmoothNiterPial="2"                                         # for woT2pial & pial in conf2hires
  if ((isFLAIR)) ; then                                       # control T2 pial
    NSigmaAbove="3"                                           # T2w/FLAIR version, default=3
    NSigmaBelow="3"                                           # T2w/FLAIR version, default=3
  elif ((isT1wDivFLAIR)) ; then                               # control with T1w/FLAIR
    NSigmaAbove="3"                                           # 3: highres FLAIR (Autio et al.)
    NSigmaBelow="4"                                           # 4: highres FLAIR (Autio et al.)
  else                                                        # control T2-FLAIR pial
    NSigmaAbove="1"
    NSigmaBelow="1"
  fi
  WMProjAbs="0.2"
  MaxThickness="20"                                           # FS6 conf2hires
  CopyBiasFromConf="TRUE"                                     # FS6 conf2hires
  #} # conf2hires

  VariableSigmaFS5="12"                                       # FS5.3.0 HighResPial
  MaxThicknessFS5="3"                                         # FS5.3.0 HighResPial
  GreySigmaFS5="5"                                            # FS5.3.0 HighResPial
  mris_register_args="-dist 20 -max_degrees 30"               # to suppress surface registration failure in lissencephalic brain
  BrainTemplate="MarmosetRIKEN25"
  TemplateWMSkeleton="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/MNINonLinear/${BrainTemplate}_wmskeleton_0.2mm.nii.gz"
  GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
  GCA="MarmosetRIKEN25_2025-08-23.gca"
  GCASkull="MarmosetRIKEN25_2025-08-23.gca"
  #AvgCurvTif="average.curvature.filled.buckner40.tif"
  AvgCurvTif="MarmosetRIKEN25_2025-08-26.tif"
  GCSdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
  GCS="MarmosetRIKEN25_2025-08-26.gcs"

elif [[ "$SPECIES" = NightMonkey ]] ; then                         # tuned by TH, TI in Aug 2020

  IntensityCor="FAST"
  BiasFieldFastSmoothingSigma="80"                            # = 20*ScaleFactor
  mri_normalize_args="-sigma 32 -gentle"                      # = 8*ScaleFactor
  #WMSeg_wlo="95"
  #WMSeg_ghi="100"
  #mri_segment_args="-wlo $WMSeg_wlo -ghi $WMSeg_ghi"
  initcc="128 100 124"                                        # FS5.3.0 voxel coordinate in orig.mgz and wm.mgz
  mri_fill_args="-C 0 -15 21 -fillven 1 -topofix norm.mgz"
  mris_inflate1_args="-n 250"                                 # set higher # of iterations (default=10) to avoid "white surface short cut"
  mris_sphere_args=" -RADIUS 35 -remove_negative 1"
  T1normSigma=""
  T2normSigma="50"                                            # FS6 default=8, NHP has bias with larger sigma
  VariableSigma="9"                                           # larger value needed for smaller brain
  PialSigma="4"                                               # larger value needed for smaller brain
  SmoothNiter="2"
  SmoothNiterPial="2"                                         # for woT2pial & pial
  if ((isFLAIR)) ; then                        				  # control T2 pial
    NSigmaAbove="1"                                           # 2: FS6 default
    NSigmaBelow="3"                                           # 2: FS6 default
  else                                                        # control T2-FLAIR pial
    NSigmaAbove="3"
    NSigmaBelow="2"
  fi
  WMProjAbs="0.3"
  MaxThickness="10"                                           # FS6 conf2hires
  CopyBiasFromConf="TRUE"                                     # FS6 conf2hires

  VariableSigmaFS5="10"                                       # FS5.3.0 HighResPial
  MaxThicknessFS5="4"                                         # FS5.3.0 HighResPial
  GreySigmaFS5="5"                                            # FS5.3.0 HighResPial
  BrainTemplate="NightMonkey9"                                # was NightMonkeyRIKEN9, which exists in no template tree
  TemplateWMSkeleton="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/MNINonLinear/${BrainTemplate}_wmskeleton.nii.gz"
  GCAdir="${HCPPIPEDIR_Templates}/NHP_NNP/${BrainTemplate}/fsaverage"
  GCA="RB_all_2016-05-10.vc700.gca"
  GCASkull="RB_all_withskull_2016-05-10.vc700.gca"            # was RB_all_withskull_2016-05-10.gca (does not exist); same set as GCA
  AvgCurvTif="average.curvature.filled.buckner40.tif"

else

  echo "Warning: Not yet supported species: $SPECIES"

fi

## high-myelin labels (?h.high-myelin.label on the fsaverage ico7 frame) for recon-all.v7.hiresNHP -high-myelin,
## built from the species group myelin maps (README in each fsaverage folder; 2026-10-11). Chimp is set above;
## Rat not yet (the rat myelin map needs refinement first)
case "${BrainTemplate:-}" in
  Mac25Rhesus|Mac25Cyno|Mac30BS|Mac6Snow|MarmosetRIKEN25|NightMonkey9)
    HighMyelinLabelDir="${HCPPIPEDIR}/global/templates/NHP_NNP/${BrainTemplate}/fsaverage" ;;
esac
## recommended high-myelin factor, used with --high-myelin=AUTO (FS7+; the default is NONE): 0.3 as for human (FS7 HCP default);
## Chimp 0.10 (the chimp cohort is old: lower GM/WM contrast); none where there is no label (Rat)
if [[ "$SPECIES" == *Chimp* ]] ; then
  HighMyelinFactor="0.10"
elif [[ "$SPECIES" == *Human* || -n "${HighMyelinLabelDir:-}" ]] ; then
  HighMyelinFactor="0.3"
else
  HighMyelinFactor=""
fi

## ---------------------------------------------------------------------------------------------------------------
## FS7/FS8 surface placement settings - TH 2026
## The FS6 surface parameters above are options of mris_make_surfaces (FS6 recon-all, conf2hiresNHP). FS7+ places
## the surfaces with mris_autodet_gwstats (gray/white intensity statistics, surf/autodet.gw.stats.?h.dat) and
## mris_place_surface, both in the -hires stream (recon-all.v7.hiresNHP) and in conf2hiresNHPfs7 (subjects made
## with FS6 -conf2hires). Only the parameters with a faithful FS7 equivalent are mapped here; FreeSurferPipelineNHP.sh
## and conf2hiresNHPfs7 read these FS7_* variables, so the species settings stay in this file.
##  - VariableSigma: FS6 min_gray_at_csf_border = gray_mean - VariableSigma*gray_std and
##      max_csf = gray_mean - (VariableSigma-1)*gray_std (pial border and outside thresholds; FS7 autodet uses 3).
##      Applied per subject from its own gray_mean/gray_std by FreeSurfer/scripts/AutoDetGWStatsNHP.sh
##  - explicit intensity thresholds -> mris_autodet_gwstats options (the FS7 white/pial border values follow)
##  - SmoothNiter, SmoothNiterPial: mris_smooth of the placed white / pial (conf2hiresNHPfs7, as conf2hiresNHP)
##  - T1normSigma, T2normSigma: mri_normalize -sigma of the hires T1 / T2 (conf2hiresNHPfs7)
##  - WMProjAbs: bbregister --wm-proj-abs for the T2/FLAIR registration (-hires and conf2hiresNHPfs7)
FS7_AutoDetVariableSigma="${VariableSigma:-}"
FS7_AutoDetArgs=""
[ -n "${WMSeg_wlo:-}" ] && FS7_AutoDetArgs+=" --min_border_white ${WMSeg_wlo}"
[ -n "${WMSeg_ghi:-}" ] && FS7_AutoDetArgs+=" --max_gray ${WMSeg_ghi}"
[ -n "${MIN_GRAY_AT_WHITE_BORDER:-}" ] && FS7_AutoDetArgs+=" --min_gray_at_white_border ${MIN_GRAY_AT_WHITE_BORDER}"
[ -n "${MAX_GRAY:-}" ] && FS7_AutoDetArgs+=" --max_gray ${MAX_GRAY}"
[ -n "${MAX_GRAY_AT_CSF_BORDER:-}" ] && FS7_AutoDetArgs+=" --max_gray_at_csf_border ${MAX_GRAY_AT_CSF_BORDER}"
[ -n "${MIN_GRAY_AT_CSF_BORDER:-}" ] && FS7_AutoDetArgs+=" --min_gray_at_csf_border ${MIN_GRAY_AT_CSF_BORDER}"
[ -n "${MAX_CSF:-}" ] && FS7_AutoDetArgs+=" --max_csf ${MAX_CSF}"
FS7_SmoothWhite="${SmoothNiter:-}"
FS7_SmoothPial="${SmoothNiterPial:-}"
FS7_T1normSigma="${T1normSigma:-}"
FS7_T2normSigma="${T2normSigma:-}"
FS7_BBRArgs="${WMProjAbs:+--wm-proj-abs ${WMProjAbs}}"
FS7_CopyBiasFromConf="${CopyBiasFromConf:-}"
##  - MaxThickness: FS6 mris_make_surfaces -max; in FS7 the max thickness of 'mris_place_surface --thickness' (recon-all
##      used a fixed 5mm in the scaled space, i.e. 5/ScaleFactor mm native, which truncated NHP thickness);
##      passed with recon-all.v7.hiresNHP -max-thickness (not for Human: HCP FS7 default 5mm)
if [[ "$SPECIES" != *Human* ]] ; then FS7_MaxThickness="${MaxThickness:-}" ; else FS7_MaxThickness="" ; fi
export FS_V8_XOPTS=0      # FS8: keep the v8 expert options (SynthStrip/SynthSeg/SynthMorph, -fix-*) off for NHP

## To be examined (no faithful FS7 equivalent yet; not applied with FS7/FS8):
##  - PialSigma, WhiteSigma (mris_make_surfaces -psigma/-wsigma): mris_place_surface has no smoothing-sigma option
##  - MaxThickness as a pial search limit (FS6 -max may also have limited it): mris_place_surface has no such option;
##      candidate --max-cbv-dist
##  - NSigmaAbove, NSigmaBelow (T2/FLAIR pial): FS7 uses absolute --mm_{min,max}_{inside,outside} intensities;
##      candidate: per-subject limits from the gray matter T2/FLAIR statistics (as FS6 did)
##  - mris_make_surfaces -erase_cerebellum (conf2hiresNHP): candidates --cover-seg, --rip-* with aseg
##  - T1wDivFLAIR in the -hires stream (recon-all.v7.hiresNHP); conf2hiresNHPfs7 supports it
##  - SmoothNiter/SmoothNiterPial in the -hires stream (--nsmooth or mris_smooth after placement)
##  - CopyBiasFromConf: behaviour of the FS7 conf2hires option vs FS6
##  - new FS7/FS8 mris_place_surface options untested for NHP: --white_border_low_factor, --first-peak-d1/-d2,
##      --n_averages, --max-cbv-dist, --rip-bg-lof (FS8)
##  - high-myelin label for Rat (after the rat myelin map is refined); --high-myelin factors per species and age
##      (defaults HighMyelinFactor: 0.3, Chimp 0.10 for an old cohort; to be checked by age)
##  - FS8 v8 expert options (FS_V8_XOPTS): off for NHP; to be decided for human
##  - VariableSigmaFS5, MaxThicknessFS5, GreySigmaFS5: FS5.3 legacy, unused
