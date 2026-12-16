#!/bin/bash
# =============================================================================
# topup_qc.sh      - quality control of a finished topup (or topup_scale.sh) run:
#                    how severely the acquisition is distorted, and one HTML report
#                    with the pictures that show it. Nothing is re-estimated.
#
#   stretch K        SD of (J - 1) inside the brain mask, J = topup's Jacobian
#   min Jacobian     over every acqp row; also one voxel inside the mask
#                    (6-neighbour erosion), which the safe limit is read on
#   field dB         1st-99th centile spread of topup's field (Hz) in the mask
#   roughness        mean |J - G(J)| in the mask, G a Gaussian of sigma 1 voxel: the
#                    one-voxel fine structure of the stretch, which over-fitting raises
#   safe K           species limit at the prescribed lambda, and the verdict
#
# Author:   Takuya Hayashi, RIKEN Brain Connectomics Imaging Laboratory, Kobe
# Citation: Hayashi et al. (in preparation). "Readout time and voxel size, not
#           brain size, determine the regularisation of EPI distortion correction"
# License:  BSD 3-Clause (also in LICENSE)
#
# Copyright (c) 2026, Takuya Hayashi, RIKEN BDR Laboratory for Brain Connectomics Imaging. All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
# * Redistributions of source code must retain the above copyright notice, this
#   list of conditions and the following disclaimer.
# * Redistributions in binary form must reproduce the above copyright notice,
#   this list of conditions and the following disclaimer in the documentation
#   and/or other materials provided with the distribution.
# * Neither the name of this project nor the names of its
#   contributors may be used to endorse or promote products derived from
#   this software without specific prior written permission.
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
# AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
# DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
# SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
# CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
# OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
# OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#
# Requires: FSL (fslstats, fslval, fslhd), python3 with numpy, nibabel, scipy
# =============================================================================
set -eu

usage() {
    cat << 'EOF'
Usage: topup_qc.sh --in=<base> --mask=<brain mask> [options]

Required:
  --in=<base>       The --out base given to topup (or topup_scale.sh)
  --mask=<img>      Brain mask on the grid of the topup outputs

Options:
  --species=<s>     human, macaque, or another species name, for the safe-K
                    verdict (human 0.19, macaque 0.25, others 0.23 as a guide)
  --acqp=<file>     Acquisition parameters. Needed for a plain topup run; a
                    topup_scale.sh run records it in <base>.topup_scale_log
  --jac=<base>      The --jacout base. Without it (and without a log naming
                    one) the Jacobian is rebuilt from <base>_fieldcoef
  --fout=<img>      Field in Hz, for dB [default: from the log, else evaluated
                    from <base>_fieldcoef]
  --log=<file>      topup's own .topup_log, to read the lambda that was used
  --imain=<img>     The 4D input given to topup, for the before/after pictures
                    and the gradient-to-residual ratio <g^2>/ssd_0
                    [default: from the topup_scale.sh log]
  --iout=<img>      topup's corrected 4D output (--iout), for the after
                    pictures and the polarity-asymmetry map [default: from the log]
  --mapout=<prefix> Also write <prefix>_roughness.nii.gz, the map of the fine-scale roughness
  --report=<file>   Write the HTML report to this path
                    [default: <base>.topup_scale.html]
  --noreport        Do not write the report
  -h, --help        This message

Writes <base>.topup_stretch_log (the numbers it prints) and, unless --noreport, one
self-contained HTML page: the numbers, the polarities before and after, the
field, the Jacobian, its fine-scale roughness, the mask, the polarity asymmetry of the
phase-encode derivative and, for a topup_scale.sh run, its configuration,
command line and convergence. Pictures need matplotlib; any that cannot be
drawn are left out and the measurement is unaffected.

Examples:
  topup_qc.sh --in=o_rule --mask=nodif_brain_mask --species=macaque
  topup_qc.sh --in=topup_Pos_Neg_b0 --mask=nodif_brain_mask \
      --acqp=acqparams.txt --jac=Jacobian --species=human
EOF
}

IN=""; MASK=""; JAC=""; ACQP=""; FOUT=""; TLOG=""; SPECIES=""; REPORT=""; NOREPORT=0; IMAIN=""; IOUT=""; MAPOUT=""
for arg in "$@"; do
    case "$arg" in
        --in=*)      IN="${arg#*=}" ;;
        --mask=*)    MASK="${arg#*=}" ;;
        --jac=*)     JAC="${arg#*=}" ;;
        --fout=*)    FOUT="${arg#*=}" ;;
        --log=*)     TLOG="${arg#*=}" ;;
        --acqp=*)    ACQP="${arg#*=}" ;;
        --species=*) SPECIES="${arg#*=}" ;;
        --imain=*)   IMAIN="${arg#*=}" ;;
        --iout=*)    IOUT="${arg#*=}" ;;
        --mapout=*)  MAPOUT="${arg#*=}" ;;
        --report=*)  REPORT="${arg#*=}" ;;
        --noreport)  NOREPORT=1 ;;
        -h|--help)   usage; exit 0 ;;
        *) echo "unknown argument: $arg" >&2; usage >&2; exit 1 ;;
    esac
done
[ -n "$IN" ] && [ -n "$MASK" ] || { usage >&2; exit 1; }

strip() { local p="$1"; p="${p%.nii.gz}"; p="${p%.nii}"; echo "$p"; }
IN=$(strip "$IN"); MASK=$(strip "$MASK")
[ -s "${MASK}.nii.gz" ] || [ -s "${MASK}.nii" ] || { echo "mask not found: $MASK" >&2; exit 1; }
DIR=$(dirname "$IN"); LOG="${IN}.topup_scale_log"
# paths in a topup_scale.sh log are relative to the directory of the output base
rel() { case "$1" in /*|"") echo "$1" ;; *) echo "$DIR/$1" ;; esac; }
logval() { sed -n "s/^ *$1 *: *\([^ ]*\).*/\1/p" "$LOG" | head -1; }
if [ -s "$LOG" ]; then
    [ -n "$ACQP" ] || ACQP=$(rel "$(logval datain)")
    [ -n "$JAC" ]  || JAC=$(strip "$(rel "$(logval jacout)")")
    [ -n "$FOUT" ] || FOUT=$(strip "$(rel "$(logval fout)")")
    [ -n "$IMAIN" ] || IMAIN=$(strip "$(rel "$(logval imain)")")
    [ -n "$IOUT" ] || IOUT=$(strip "$(rel "$(logval iout)")")
fi
[ -z "$IMAIN" ] || IMAIN=$(strip "$IMAIN")
[ -z "$IOUT" ] || IOUT=$(strip "$IOUT")
FOUT=$(strip "$FOUT")
[ -s "$ACQP" ] || { echo "no acqp file: '$ACQP' (give --acqp)" >&2; exit 1; }

# Total readout time: median of acqp column 4
TRO=$(awk 'NF>=4 && $4+0>0 {v[n++]=$4+0}
           END { if (n == 0) exit 1;
                 for (i=0;i<n;i++) for (j=i+1;j<n;j++) if (v[j]<v[i]) {t=v[i];v[i]=v[j];v[j]=t}
                 print (n%2) ? v[(n-1)/2] : (v[n/2-1]+v[n/2])/2 }' "$ACQP") || {
    echo "no readout time in column 4 of $ACQP" >&2; exit 1; }
SPREAD=$(awk -v t="$TRO" 'NF>=4 && $4+0>0 { d=($4+0)/t; if (d<1) d=1/d; if (d>m) m=d }
                          END { printf "%.2f", m+0 }' "$ACQP")
awk -v s="$SPREAD" 'BEGIN { exit (s > 1.01) ? 0 : 1 }' && \
    echo "  note: readout times in $(basename "$ACQP") span ${SPREAD}x; using the median $TRO s" >&2
# Phase-encode axis (0,1,2): the acqp column 1-3 with the largest magnitude
PE=$(awk 'NF>=4 { for (i = 1; i <= 3; i++) if (($i < 0 ? -$i : $i) > a[i]) a[i] = ($i < 0 ? -$i : $i) }
          END { k = 0; for (i = 1; i <= 3; i++) if (a[i] > a[k+1]) k = i-1; print k }' "$ACQP")
read -r PX PY PZ <<< "$(fslval "$MASK" pixdim1) $(fslval "$MASK" pixdim2) $(fslval "$MASK" pixdim3)"
case "$PE" in 0) SPE=$PX ;; 1) SPE=$PY ;; *) SPE=$PZ ;; esac

TMPJ=$(mktemp -d "${TMPDIR:-/tmp}/topup_qc.XXXXXX")
trap 'rm -rf "$TMPJ"' EXIT

# -----------------------------------------------------------------------------
# Jacobian: topup's --jacout files, or rebuilt from <in>_fieldcoef when none
# were written. J = 1 +/- d(displacement)/d(position along PE); topup lays its
# cubic B-spline coefficients on the image lattice, so the derivative is the
# quadratic B-spline of the coefficient differences shifted half a knot.
# -----------------------------------------------------------------------------
JLIST=$(ls "${JAC:-/nonexistent}"_*.nii.gz 2>/dev/null || true)
SRCNOTE=""
if [ -z "$JLIST" ]; then
    [ -s "${IN}_fieldcoef.nii.gz" ] || {
        echo "no Jacobian at ${JAC:-<none>}_*.nii.gz and no coefficients at ${IN}_fieldcoef.nii.gz" >&2
        echo "give --jac=<jacout base>, or --in=<the base topup wrote its coefficients under>" >&2
        exit 1; }
    python3 - "${IN}_fieldcoef.nii.gz" "$MASK" "$TRO" "$PE" "$TMPJ/jac" << 'PYJAC'
import sys
import numpy as np, nibabel as nib
from scipy.ndimage import map_coordinates
coef, mask, tro, pe, out = sys.argv[1:6]
tro, pe = float(tro), int(pe)
ref = nib.load(mask if mask.endswith((".nii", ".nii.gz")) else mask + ".nii.gz")
c = np.asanyarray(nib.load(coef).dataobj, dtype=np.float64)
c = c[..., 0] if c.ndim == 4 else c
if c.shape != ref.shape[:3]:
    sys.exit("fieldcoef %s is not on the grid of the mask; give --jac" % coef)
g = np.indices(c.shape).astype(float)
g[pe] += 0.5
dc = np.diff(c, axis=pe, prepend=np.take(c, [0], axis=pe))
d = map_coordinates(dc, g, order=2, prefilter=False, mode="nearest") * tro
# one Jacobian per polarity, on the mask's geometry
for k, sign in ((1, +1.0), (2, -1.0)):
    o = nib.Nifti1Image((1.0 + sign * d).astype(np.float32), ref.affine, ref.header)
    o.header.set_data_dtype(np.float32)
    nib.save(o, "%s_%02d.nii.gz" % (out, k))
PYJAC
    JLIST=$(ls "$TMPJ"/jac_*.nii.gz)
    JAC="$TMPJ/jac"
    SRCNOTE="   (from the spline coefficients)"
fi

# K from the first row (the rows differ only in sign); minimum and folded count
# over every row, since the two polarities do not fold in the same place.
FIRST=$(echo "$JLIST" | head -1)
K=$(fslstats "$FIRST" -k "$MASK" -s)
JMIN=""; NFOLD=0
for j in $JLIST; do
    r=$(fslstats "$j" -k "$MASK" -R | awk '{print $1}')
    n=$(fslstats "$j" -k "$MASK" -l -1e9 -u 1e-9 -V | awk '{print $1}')
    JMIN=$(awk -v a="$JMIN" -v b="$r" 'BEGIN{ print (a == "" || b < a) ? b : a }')
    NFOLD=$(awk -v a="$NFOLD" -v b="$n" 'BEGIN{ print a + b }')
done

# Minimum Jacobian one voxel inside the mask (6-neighbour erosion), and dB: the
# 1st-99th centile spread of the field in Hz inside the mask, from --fout or
# else the cubic B-spline of the coefficients evaluated on the image lattice.
# shellcheck disable=SC2086
read -r JMINE DB DBSRC RIP RIP99 <<< "$(python3 - "$MASK" "$FOUT" "${IN}_fieldcoef" $JLIST << 'PYE'
import sys, os
import numpy as np, nibabel as nib
from scipy.ndimage import binary_erosion, map_coordinates, gaussian_filter
def load(p):
    for q in (p, p + ".nii.gz", p + ".nii"):
        if p and os.path.isfile(q):
            a = np.asanyarray(nib.load(q).dataobj, dtype=np.float64)
            return a[..., 0] if a.ndim == 4 else a
    return None
mask, fout, coef, jacs = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
m = load(mask) > 0
e = binary_erosion(m, iterations=1)
jmine = "%.4f" % min(float(load(f)[e].min()) for f in jacs) if e.any() else "-"
# fine-scale roughness of the first acqp row's Jacobian (2026-10-06): |J - G(J)|, G a Gaussian of sigma 1 voxel
J0 = load(jacs[0]); r = np.abs(J0 - gaussian_filter(J0, 1.0))[m]
rip = "%.4f %.4f" % (r.mean(), np.percentile(r, 99))
f, src = load(fout), "fout"
if f is None or f.shape != m.shape:
    f, src = load(coef), "coef"
    if f is not None and f.shape == m.shape:
        f = map_coordinates(f, np.indices(f.shape).astype(float), order=3,
                            prefilter=False, mode="nearest")
if f is None or f.shape != m.shape:
    print(jmine, "-", "-", rip)
else:
    v = f[m]
    print(jmine, "%.4f" % (np.percentile(v, 99) - np.percentile(v, 1)), src, rip)
PYE
)"
[ "$JMINE" = "-" ] && JMINE=""
[ "$DB" = "-" ] && DB=""

read -r _ VOL <<< "$(fslstats "$MASK" -V)"
read -r _ XS _ YS _ ZS <<< "$(fslstats "$MASK" -w)"
case "$PE" in 0) EXT=$(awk -v n="$XS" -v s="$PX" 'BEGIN{print n*s}') ;;
              1) EXT=$(awk -v n="$YS" -v s="$PY" 'BEGIN{print n*s}') ;;
              *) EXT=$(awk -v n="$ZS" -v s="$PZ" 'BEGIN{print n*s}') ;; esac
PENAME=$(case "$PE" in 0) echo x ;; 1) echo y ;; *) echo z ;; esac)
PEORIENT=$(fslhd "$MASK" | sed -n "s/^sform_${PENAME}orient[[:space:]]*//p" | head -1)
[ -n "$PEORIENT" ] || PEORIENT=$(fslhd "$MASK" | sed -n "s/^qform_${PENAME}orient[[:space:]]*//p" | head -1)

# Prescribed lambda, C * t_RO^2 * s_PE^4, with C read from topup_scale.sh
SELFDIR=$(cd "$(dirname "$0")" && pwd)
LAM_C=$(sed -n 's/^LAM_C = *\([0-9.eE+-]*\).*/\1/p' "$SELFDIR/topup_scale.sh" 2>/dev/null | head -1)
LAM_C=${LAM_C:-5.710e-5}
LAMRULE=$(awk -v c="$LAM_C" -v t="$TRO" -v s="$SPE" 'BEGIN{printf "%.4g", c*t*t*s*s*s*s}')
# lambda actually used, from topup's own log (named after --imain; found by its --out line)
if [ -z "$TLOG" ]; then
    if [ -s "${IN}.topup_log" ]; then TLOG="${IN}.topup_log"
    else
        for f in "$DIR"/*.topup_log; do
            [ -s "$f" ] && grep -q -- "--out=.*$(basename "$IN")\$" "$f" && { TLOG="$f"; break; }
        done
    fi
fi
LAMUSED=""
[ -n "$TLOG" ] && LAMUSED=$(sed -n 's/^--lambda=//p' "$TLOG" | head -1 | awk -F, '{print $NF}')

OUTTXT=$(awk -v base="$IN" -v nj="$(echo "$JLIST" | wc -l)" -v jb="$(basename "$JAC")" \
    -v note="$SRCNOTE" -v db="$DB" -v dbsrc="$DBSRC" -v masknote="given: $(basename "$MASK")" \
    -v spe="$SPE" -v tro="$TRO" -v vol="$VOL" -v ext="$EXT" \
    -v k="$K" -v jmin="$JMIN" -v nf="$NFOLD" -v jmine="$JMINE" -v rip="$RIP" -v rip99="$RIP99" \
    -v pename="$PENAME" -v peorient="$PEORIENT" \
    -v lamrule="$LAMRULE" -v lamused="$LAMUSED" -v lamc="$LAM_C" \
    -v sp="$(echo "$SPECIES" | tr '[:upper:]' '[:lower:]')" 'BEGIN {
    L = vol ^ (1/3);
    printf "  %s\n", base;
    printf "    from                     %d Jacobians (%s)%s\n", nj, jb, note;
    printf "    mask                     %s\n", masknote;
    printf "    phase encode             axis %s%s   s_PE %.3f mm   t_RO %.6f s\n",
           pename, (peorient == "" ? "" : sprintf(" (%s)", peorient)), spe, tro;
    printf "    brain                    %.0f mm3   cube root %.1f mm   extent along PE %.1f mm\n", vol, L, ext;
    printf "    stretch K                %.3f\n", k;
    printf "    min Jacobian in brain    %.4f     folded voxels %d   (<= 0 is folding)\n", jmin, nf;
    if (jmine != "")
        printf "    min Jacobian, 1 vox in   %.4f     (one voxel inside the mask; the safe limit is fitted on this)\n", jmine;
    printf "    extreme stretch / sd     %.1f       [at the prescribed lambda, medians: human 5.8, macaque 4.7]\n", (1 - jmin) / k;
    printf "    roughness |J - G(J)|     %.4f     (mean in the mask; 99th centile %.3f; roughness / K %.2f)\n", rip, rip99, rip / k;
    printf "                             [at the prescribed lambda, medians: human dMRI 0.008 (HCP-YA) to 0.016 (HARP),\n";
    printf "                              macaque SE field map 0.036, marmoset dMRI 0.029. The roughness increases as\n";
    printf "                              lambda decreases and depends on the protocol; compare runs of one protocol only]\n";
    # safe K at the prescribed lambda: lower end of the 95 % CI of the K at
    # which 5 % of runs would fold (human 0.19, macaque 0.25; other species get
    # the pooled non-human-primate value 0.23 as a guide)
    if (sp == "human") { ks = 0.19; kn = "human" }
    else if (sp ~ /^(macaque|monkey)$/) { ks = 0.25; kn = "macaque" }
    else if (sp ~ /^(chimp|chimpanzee|marmoset|nightmonkey|owl)$/) { ks = 0.23; kn = "pooled over all non-human primates, because this species covers too narrow a range of K; indicative only" }
    else if (sp != "") { ks = 0.23; kn = "pooled over all non-human primates, because it was not measured in this species; indicative only" }
    else ks = "";
    if (ks != "") {
        printf "    safe K                   %.2f       (%s)\n", ks, kn;
        if (jmine != "" && jmine + 0 <= 0) v = "folding one voxel inside the mask";
        else if (nf > 0)     v = "folding only at the edge of the mask (J_min one voxel inside " jmine "); the mask should be inspected there";
        else if (k <= ks)    v = sprintf("below the safe limit (%.0f %% of it)", 100 * k / ks);
        else                 v = sprintf("above the safe limit by %.0f %%; no folding occurred, but no margin against folding remains", 100 * (k / ks - 1));
        printf "                             %s\n", v;
    } else
        printf "    safe K                   0.19 human, 0.25 macaque   (give --species for an assessment)\n";
    if (lamused != "" && lamrule != "" && (log(lamused / lamrule) / log(10) < -0.5))
        printf "                             (the limit is for the prescribed lambda; this run is below it and folds sooner)\n";
    if (db != "")
        printf "    field dB                 %.0f Hz    (1-99 centile of the %s)   [3 T: 125 Hz at t_RO 0.061 s; scales as t_RO^-0.21]\n", db, (dbsrc == "coef" ? "coefficients" : "field");
    else
        printf "    field dB                 -          (no field and no coefficients)\n";
    printf "    lambda prescribed        %s   = %s * t_RO^2 * s_PE^4\n", lamrule, lamc;
    if (lamused != "") {
        d = log(lamused / lamrule) / log(10);
        printf "    lambda actually used     %s   %+.2f decade%s\n", lamused, d,
               (d < -0.5) ? "   UNDER-REGULARISED: K and the folding below belong to the fit, not to the head" :
               ((d > 0.5) ? "   OVER-REGULARISED: the warp is smoother than prescribed" : "");
    } else
        printf "    lambda actually used     -          (no topup log found; give --log=<file>)\n";
}')
STRETCH_LOG="${IN}.topup_stretch_log"
echo "$OUTTXT" | tee "$STRETCH_LOG"

# ---- gradient-to-residual ratio <g^2>/ssd_0 (2026-10-12) ---------------------
# What lambda balances: the squared phase-encode gradient of the corrected mean
# image against ssd_0, the volume-to-volume residual left after correction, both
# relative to the mean signal in the mask. Each volume of --imain is corrected
# under its own acqp row (applytopup --method=jac), as topup does in its cost.
# With repeats inside a polarity, ssd_0 splits into sigma^2, what changes from
# one repeat to the next (second differences within a polarity, first
# differences when it has only two), and m^2 = ssd_0 - sigma^2, what no repeat
# shows: through-plane motion, dropout, the two polarities not being one object.
# Measured at this run's lambda, per voxel along the phase encode. A description
# of the data, not a verdict.
if [ -n "$IMAIN" ]; then
    python3 - "$IN" "$IMAIN" "$ACQP" "$MASK" "$PE" "${FSLDIR:-/usr/local/fsl}/bin" << 'PYG2' | tee -a "$STRETCH_LOG"
import os, shutil, subprocess, sys, tempfile
import numpy as np, nibabel as nib
base, imain, acqp, mask, pe, fsl = sys.argv[1:7]; pe = int(pe)
nii = lambda p: p if p.endswith((".nii", ".nii.gz")) else p + ".nii.gz"
L0 = "    gradient / residual      "; L1 = " " * len(L0)
def say(*s):
    print(L0 + s[0])
    for t in s[1:]:
        print(L1 + t)
rows = [l.split() for l in open(acqp) if l.strip()]
try:
    raw = np.asanyarray(nib.load(nii(imain)).dataobj, dtype=np.float64)
except Exception:
    say("not measured: cannot read %s" % imain); sys.exit(0)
n = raw.shape[3] if raw.ndim == 4 else 1
m = np.asanyarray(nib.load(nii(mask)).dataobj) > 0
if n < 2 or n != len(rows):
    say("not measured: --imain has %d volumes and the acqp file %d rows; it wants the" % (n, len(rows)),
        "file topup was given, one volume per row"); sys.exit(0)
if m.shape != raw.shape[:3]:
    say("not measured: the mask is not on the grid of --imain"); sys.exit(0)
if not os.path.exists(base + "_movpar.txt"):
    say("not measured: no %s_movpar.txt for applytopup" % base); sys.exit(0)
T = tempfile.mkdtemp(prefix="topup_g2.")
try:
    cor = []
    for t in range(n):
        subprocess.run([fsl + "/fslroi", nii(imain), T + "/v", str(t), "1"], check=True)
        r = subprocess.run([fsl + "/applytopup", "--imain=" + T + "/v", "--datain=" + acqp,
                            "--inindex=" + str(t + 1), "--topup=" + base, "--method=jac",
                            "--out=" + T + "/o"], capture_output=True)
        if r.returncode:
            say("not measured: applytopup failed on volume %d" % (t + 1)); sys.exit(0)
        cor.append(np.asanyarray(nib.load(T + "/o.nii.gz").dataobj, dtype=np.float64))
finally:
    shutil.rmtree(T, ignore_errors=True)
a = np.stack(cor, -1); a /= a.mean(3)[m].mean()
mu = a.mean(3)
ssd0 = float(((mu[..., None] - a) ** 2).sum(3)[m].mean() / (n - 1))
g2 = float((np.gradient(mu, axis=pe)[m] ** 2).mean())
# the polarities, in acqp order
sgn = [np.sign(float(r[pe])) for r in rows]
grp = [[i for i in range(n) if sgn[i] == s] for s in (sgn[0], -sgn[0])]
grp = [g for g in grp if g]
sd = []
for g in grp:
    for i in range(len(g) - 2):
        sd.append(float((raw[..., g[i]] - 2 * raw[..., g[i + 1]] + raw[..., g[i + 2]])[m].std(ddof=1) / np.sqrt(6)))
if not sd:
    for g in grp:
        for i in range(len(g) - 1):
            sd.append(float((raw[..., g[i]] - raw[..., g[i + 1]])[m].std(ddof=1) / np.sqrt(2)))
reps = " + ".join(str(len(g)) for g in grp)
if sd:
    sig2 = (np.mean(sd) / raw[..., grp[0]].mean(3)[m].mean()) ** 2
    # the repeats are compared before correction, so movement between them counts here
    # and not in ssd_0; when it outweighs the whole residual the split means nothing
    split = (", sigma^2 %.2e, m^2 %.2e" % (sig2, ssd0 - sig2) if sig2 < ssd0 else
             "; the uncorrected repeats differ by more than ssd_0 (sigma^2 %.2e, which indicates "
             "movement between them), so ssd_0 is not decomposed" % sig2)
else:
    split = "; one volume per polarity, so sigma^2 and m^2 cannot be separated"
say("<g^2>/ssd_0 %.2f   (<g^2> %.3e, ssd_0 %.3e%s)" % (g2 / ssd0, g2, ssd0, split),
    "%s volumes per polarity, at the lambda of this run. A higher value indicates more" % reps,
    "field structure relative to the residual. [3 T humans at the rule: spin-echo field",
    "maps 5.6-8.9, multiband diffusion b0 1.2-1.4.] The ratio describes the data and is",
    "not a pass/fail criterion; it is per voxel, so compare runs of one protocol only")
PYG2
else
    echo "    gradient / residual      not measured (give --imain, the 4D input topup was given)" | tee -a "$STRETCH_LOG"
fi

# ---- the map of the fine-scale roughness, on request
if [ -n "$MAPOUT" ]; then
    mkdir -p "$(dirname "$MAPOUT")"
    python3 - "$MASK" "${MAPOUT}_roughness.nii.gz" $JLIST << 'PYRIP'
import sys, numpy as np, nibabel as nib
from scipy.ndimage import gaussian_filter
m = np.asanyarray(nib.load(sys.argv[1] + (".nii.gz" if not sys.argv[1].endswith((".nii", ".gz")) else "")).dataobj) > 0
ji = nib.load(sys.argv[3]); J = np.asanyarray(ji.dataobj, dtype=np.float64)
J = J[..., 0] if J.ndim == 4 else J
R = np.abs(J - gaussian_filter(J, 1.0)); R[~m] = 0
nib.save(nib.Nifti1Image(R.astype(np.float32), ji.affine), sys.argv[2])
PYRIP
    echo "    roughness map            ${MAPOUT}_roughness.nii.gz"
fi

# -----------------------------------------------------------------------------
# HTML report: one self-contained page (every image embedded). Read from the
# topup_scale.sh log when there is one, otherwise from this run alone. A report
# is not worth a failed measurement, so any error here is reported and ignored.
# -----------------------------------------------------------------------------
if [ "$NOREPORT" -eq 0 ]; then
    [ -n "$REPORT" ] || REPORT="${IN}.topup_scale.html"
    mkdir -p "$(dirname "$REPORT")"
    RLOG="$LOG"; [ -s "$RLOG" ] || RLOG="$TLOG"
    JB=$(echo "$JLIST" | head -1); JB="${JB%.nii.gz}"
    python3 - --log="$RLOG" --out="$IN" --html="$REPORT" \
        ${IMAIN:+--imain="$IMAIN"} ${IOUT:+--iout="$IOUT"} \
        ${FOUT:+--fout="$FOUT"} ${JB:+--jacout="$JB"} \
        --mask="$MASK" --pe="$PE" --stretch="$STRETCH_LOG" << 'PYREPORT' \
        || echo "  report: could not be written (the measurement above is unaffected)" >&2
import base64, glob, html, io, os, re, socket, sys, time

USAGE = "topup_qc.sh: internal report error\n"

ARG = {}
for a in sys.argv[1:]:
    if a in ("-h", "--help", "-help"):
        sys.stdout.write(USAGE); sys.exit(0)
    if a.startswith("--") and "=" in a:
        k, v = a[2:].split("=", 1)
        ARG[k] = v
    else:
        sys.stderr.write("topup_qc.sh report: unrecognised argument %r\n\n" % a)
        sys.stderr.write(USAGE); sys.exit(2)
LOG = ARG.get("log", "")
OUT = ARG.get("out", "")
# a plain topup run has no topup_scale.sh log: the page is then built from topup_qc.sh alone
HTMLOUT = ARG.get("html") or (OUT + ".topup_scale.html")
TXT = open(LOG, errors="replace").read() if LOG and os.path.exists(LOG) else ""
WRAPPED = "=== topup_scale.sh ===" in TXT


def section(txt, start, end=None):
    """Pull a block out of the wrapper's log by its own banner lines."""
    i = txt.find(start)
    if i < 0:
        return ""
    j = txt.find(end, i + len(start)) if end else -1
    return txt[i:j if j > 0 else len(txt)]


def grab(pat, default=""):
    m = re.search(pat, TXT)
    return m.group(1).strip() if m else default


# ---- what the run was ------------------------------------------------------
CFG = section(TXT, "  --- configuration passed to topup", "  --- end configuration ---")
CFG = "\n".join(l[4:] if l.startswith("  | ") else l for l in CFG.splitlines()[1:])
CMD = section(TXT, "  --- topup command line ---", "  --- end command line ---")
CMD = "\n".join(l[4:] if l.startswith("  | ") else l for l in CMD.splitlines()[1:])
AUTO = "\n".join(l.strip() for l in TXT.splitlines() if l.lstrip().startswith("auto-config:"))
HEAD = section(TXT, "=== topup_scale.sh ===", "Generated config")
TRACE = [l for l in TXT.splitlines() if l.startswith("SSD =")]

FACTS = [("λ at the finest level", grab(r"lambda\(finest, native\)=([^\s]+)")),
         ("derived from", grab(r"lambda\(finest, native\)=\S+ = (.+)")),
         ("readout time t_RO", grab(r"t_RO=([^\s]+ s)")),
         ("voxel, phase-encode s_PE", grab(r"s_PE=([\d.]+ mm)")),
         ("brain scale S", grab(r"S=([\d.]+)")),
         ("levels", grab(r"levels=(\d+)")),
         ("predicted stretch K", grab(r"predicted stretch K=([\d.]+ at [\d.]+ T)")),
         ("minimum Jacobian in brain", grab(r"min Jacobian in brain = ([-\d.]+)")),
         ("λ·BE", grab(r"lambda\*BE = ([\d.]+)"))]
# ---- what topup_qc.sh made of the run ---------------------------------
# Its numbers are the ones a reader will quote, so they are lifted out and
# tabulated rather than left inside a block of text; the block is kept whole
# underneath, because it carries the reference values each number is read
# against and those matter more than the number.
STXT = ""
SFACTS = []
sp = ARG.get("stretch", "")
if sp and os.path.exists(sp):
    STXT = open(sp, errors="replace").read()
    for label, pat in (("stretch K", r"stretch K\s+([\d.]+)"),
                       ("reference, 3 T", r"stretch K\s+[\d.]+\s+\[([^\]]+)\]"),
                       ("minimum Jacobian", r"min Jacobian in brain\s+([-\d.]+)"),
                       ("folded voxels", r"folded voxels\s+(\d+)"),
                       ("extreme stretch / sd", r"extreme stretch / sd\s+([\d.]+)"),
                       ("fine-scale roughness |J − G(J)|", r"roughness \|J - G\(J\)\|\s+([\d.]+)"),
                       ("gradient-to-residual ratio ⟨g²⟩/ssd₀", r"<g\^2>/ssd_0\s+([\d.]+)"),
                       ("spread of the field, dB", r"field dB\s+([\d]+ Hz)"),
                       ("displacement", r"displacement\s+(.+?)\n"),
                       ("phase encode", r"phase encode\s+(.+?)\n"),
                       ("brain", r"brain\s+(\d+ mm3.*?)\n"),
                       ("λ used, relative to the prescribed λ", r"lambda actually used\s+(.+?)\n")):
        m = re.search(pat, STXT)
        if m:
            SFACTS.append((label, " ".join(m.group(1).split())))

VERDICT = []
if "no folding." in TXT:
    VERDICT.append(("ok", "No voxel inside the mask has a Jacobian at or below zero, so the warp does not fold."))
if "WARNING: the warp folds over" in TXT:
    VERDICT.append(("bad", "The Jacobian is at or below zero in at least one voxel, which indicates that the order of voxels along the phase-encode axis is reversed (folding)."))
if "positive but very small" in TXT:
    VERDICT.append(("warn", "The minimum Jacobian is positive but close to zero; a λ one decade larger would provide a margin against folding."))
if "near zero - the regularisation" in TXT:
    VERDICT.append(("bad", "λ·BE is close to zero, which indicates that the regularisation has a negligible effect on the solution."))

# ---- pictures --------------------------------------------------------------
IMGS = []
try:
    import numpy as np, nibabel as nib
    import matplotlib; matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    def _png(fig):
        b = io.BytesIO(); fig.savefig(b, format="png", dpi=110, facecolor="white",
                                      bbox_inches="tight", pad_inches=0.02)
        plt.close(fig); b.seek(0)
        return "data:image/png;base64," + base64.b64encode(b.read()).decode()

    AFF = {}

    def _find(p):
        for c in (p, p + ".nii.gz", p + ".nii"):
            if c and os.path.exists(c):
                return c
        return None

    def _load(p):
        c = _find(p)
        if not c:
            return None
        im = nib.load(c)
        AFF.setdefault("a", im.affine)
        return np.asanyarray(im.dataobj, dtype=np.float64)

    def _codes():
        """Which way the array axes run, e.g. ('L','A','S').

        A picture of a brain with no side on it is not evidence of anything --
        a left-right flip is the one error that looks entirely normal. The codes
        come from the affine, so the labels follow the data rather than a
        convention about how the data ought to be stored.
        """
        try:
            return nib.orientations.aff2axcodes(AFF["a"])
        except Exception:
            return None

    # Each panel is rot90 of a slice, so the horizontal axis of the sagittal
    # view runs along array axis 1 and of the coronal and axial views along axis
    # 0; the vertical axis runs backwards along axis 2 (sagittal, coronal) or
    # axis 1 (axial). The end labels are read off the affine accordingly, and
    # the opposite of each code gives the far edge.
    OPP = {"L": "R", "R": "L", "A": "P", "P": "A", "S": "I", "I": "S"}

    def _edges():
        cd = _codes()
        if not cd:
            return [("", ""), ("", ""), ("", "")]
        x, y, z = cd
        return [(OPP[y], y), (OPP[x], x), (OPP[x], x)]

    def _tiles(vols, names, cmap="gray", vmin=None, vmax=None, m=None, over=None,
               cbar=None):
        idx = [s // 2 for s in vols[0].shape[:3]]
        if m is not None and m.any():
            idx = [int(round(np.mean(np.nonzero(m)[k]))) for k in range(3)]
        eg = _edges()
        fig, axs = plt.subplots(len(vols), 3, figsize=(6.9, 2.45 * len(vols)),
                                gridspec_kw=dict(wspace=0.02, hspace=0.06))
        axs = np.atleast_2d(axs)
        for r, (v, nm) in enumerate(zip(vols, names)):
            cut = (np.rot90(v[idx[0]]), np.rot90(v[:, idx[1]]), np.rot90(v[:, :, idx[2]]))
            ov = None
            if over is not None:
                ov = (np.rot90(over[idx[0]]), np.rot90(over[:, idx[1]]),
                      np.rot90(over[:, :, idx[2]]))
            for c, im in enumerate(cut):
                ax = axs[r, c]
                ax.imshow(im, cmap=cmap, vmin=vmin, vmax=vmax, interpolation="nearest")
                if ov is not None and ov[c].any():
                    ax.contour(ov[c], levels=[0.5], colors=["#e03131"], linewidths=0.9)
                ax.set_axis_off()
                lo, hi = eg[c]
                if lo:
                    ax.text(0.015, .5, lo, transform=ax.transAxes, va="center", ha="left",
                            fontsize=8, color="#f0f0f0",
                            bbox=dict(fc="#00000080", ec="none", pad=1.2))
                    ax.text(0.985, .5, hi, transform=ax.transAxes, va="center", ha="right",
                            fontsize=8, color="#f0f0f0",
                            bbox=dict(fc="#00000080", ec="none", pad=1.2))
                if c == 0:
                    ax.text(-0.04, .5, nm, transform=ax.transAxes, rotation=90,
                            va="center", ha="center", fontsize=8, color="#333")
        # A colour without a scale is a picture, not a measurement: whoever reads
        # a field map needs to know whether the red is 50 Hz or 500.
        if cbar is not None and vmin is not None and vmax is not None:
            sm = plt.cm.ScalarMappable(cmap=cmap,
                                       norm=matplotlib.colors.Normalize(vmin, vmax))
            sm.set_array([])
            cb = fig.colorbar(sm, ax=axs.ravel().tolist(), location="bottom",
                              fraction=0.035, pad=0.03, aspect=46)
            cb.set_label(cbar, fontsize=8)
            cb.ax.tick_params(labelsize=7)
        return _png(fig)

    imain = _load(ARG.get("imain", ""))
    iout = _load(ARG.get("iout", ""))

    # The mask first, because every number in the report is a statistic over it.
    # A brain extraction that has slipped -- onto the orbit, the temporal muscle,
    # the neck -- does not announce itself in a table; it has to be looked at.
    msk3 = _load(ARG.get("mask", ""))
    if msk3 is not None:
        msk3 = (msk3 > 0.5).astype(float)
        base = None
        for cand in (ARG.get("mask", "").replace("_mask", "_src"), ARG.get("iout", ""),
                     ARG.get("imain", "")):
            base = _load(cand) if cand else None
            if base is not None:
                break
        if base is not None:
            if base.ndim == 4:
                base = base.mean(3)
            IMGS.append(("Brain mask used for the measurements",
                         "Outline of the mask over the image from which it was made. All measures in "
                         "this report are computed inside this mask. Because the field is largest in the "
                         "orbit, the temporal muscle and the neck, a mask that includes these regions "
                         "places the minimum Jacobian outside the brain.",
                         _tiles([base], ["mask over its source"], vmin=0,
                                vmax=np.percentile(base[base > 0], 99) if (base > 0).any() else None,
                                m=msk3 > 0.5, over=msk3)))
    if imain is not None and imain.ndim == 4:
        h = imain.shape[3] // 2
        a0, b0_ = imain[..., :h].mean(3), imain[..., h:].mean(3)
        msk = a0 > np.percentile(a0, 70)
        hi = np.percentile(a0[msk], 99)
        rows, nms = [a0, b0_], ["polarity 1, in", "polarity 2, in"]
        if iout is not None and iout.ndim == 4:
            rows.append(iout.mean(3)); nms.append("corrected mean")
        IMGS.append(("Input images of opposite phase-encode polarity and the corrected mean",
                     "The two halves of --imain are distorted in opposite directions along the phase-encode "
                     "axis; after a correct estimate of the field, both are mapped onto the same anatomy.",
                     _tiles(rows, nms, vmin=0, vmax=hi, m=msk)))
        if iout is not None and iout.ndim == 4:
            ca, cp = iout[..., :h].mean(3), iout[..., h:].mean(3)
            db, da = np.abs(a0 - b0_), np.abs(ca - cp)
            IMGS.append(("Absolute difference between the two polarities before and after correction",
                         "Both maps are shown on the same scale. The mean absolute difference over the "
                         "bright voxels decreased from %.3g to %.3g, by a factor of %.1f." % (db[msk].mean(), da[msk].mean(),
                                                              db[msk].mean() / max(da[msk].mean(), 1e-12)),
                         _tiles([db, da], ["|1 − 2| before", "|1 − 2| after"], cmap="inferno",
                                vmin=0, vmax=np.percentile(db[msk], 99), m=msk)))
    # ---- the polarity asymmetry of the phase-encode derivative -------------
    # The measure the calibration is built on, as a map. Both polarities are
    # corrected with the SAME field applied with opposite sign, so the anatomy
    # -- unchanged when the polarity is flipped, even in polarity -- cancels in
    # the difference of their derivatives along the phase encode. What survives
    # is the error of whatever field was applied, to first order and odd in
    # polarity. A correct field leaves noise here; a field that is too smooth,
    # or too free, leaves structure.
    #
    # Same arithmetic as the paper's: each image divided by the pair's mean
    # intensity first, so the map is in units of the image and comparable
    # between runs, and S is the standard deviation of the difference.
    if iout is not None and iout.ndim == 4 and imain is not None:
        try:
            pe = int(ARG.get("pe", "1"))
            zs = nib.load(_find(ARG.get("iout", ""))).header.get_zooms()[:3]
            h4 = iout.shape[3] // 2
            A, B = iout[..., :h4].mean(3), iout[..., h4:].mean(3)
            mm = msk3 > 0.5 if msk3 is not None else (A > np.percentile(A, 70))
            sc = 0.5 * (A[mm].mean() + B[mm].mean())
            dA = np.gradient(A / sc, zs[pe], axis=pe)
            dB = np.gradient(B / sc, zs[pe], axis=pe)
            dif = (dA - dB) * mm
            S = float(dif[mm].std())
            lim2 = np.percentile(np.abs(dif[mm]), 99)
            IMGS.append(("Polarity asymmetry of the phase-encode derivative",
                         "The difference between the phase-encode derivatives of the two corrected polarities, "
                         "shown as a map rather than as a single summary value. Both polarities are corrected "
                         "with the same field applied with opposite sign, so that the anatomy, which does not "
                         "change when the polarity is reversed, cancels in the difference, and the remainder "
                         "reflects, to first order, the error of the estimated field. A correct field leaves "
                         "noise; a field that is too smooth, or one that has absorbed structure that is not "
                         "part of the field, leaves spatial structure. Each image is first divided by the mean "
                         "intensity of the pair, so that the values are in image units per millimetre and "
                         "comparable between runs. The standard deviation S of the map inside the mask is %.4f." % S,
                         _tiles([dif], ["∂/∂PE difference"], cmap="RdBu_r",
                                vmin=-lim2, vmax=lim2, m=mm,
                                cbar="asymmetry of ∂(image)/∂(phase encode), image units per mm")))
        except Exception as _e:
            pass

    f = _load(ARG.get("fout", ""))
    if f is not None:
        lim = np.percentile(np.abs(f[np.isfinite(f)]), 99)
        IMGS.append(("Estimated off-resonance field", "Field in Hz; red and blue indicate opposite "
                     "signs of the off-resonance frequency.",
                     _tiles([f], ["field (Hz)"], cmap="RdBu_r", vmin=-lim, vmax=lim,
                            cbar="off-resonance (Hz)",
                            m=(imain[..., 0] > np.percentile(imain[..., 0], 70)) if imain is not None else None)))
    jl = sorted(glob.glob(ARG.get("jacout", "") + "*.nii.gz")) if ARG.get("jacout") else []
    if jl:
        j = _load(jl[0])
        IMGS.append(("Jacobian determinant of the warp", "Values at or below zero indicate folded voxels, in which "
                     "the order along the phase-encode axis is reversed and the signal cannot be recovered by any correction.",
                     _tiles([j], ["Jacobian"], cmap="viridis", vmin=0, vmax=2.0,
                            cbar="Jacobian  (1 = undistorted, 0 = folded)",
                            m=(imain[..., 0] > np.percentile(imain[..., 0], 70)) if imain is not None else None)))
    # 2026-10-06: the fine-scale roughness |J - G(J)| of the same Jacobian, G a Gaussian of sigma 1 voxel, on a
    # fixed scale (0-0.1) so that runs can be compared; inside the brain mask when one is given
    if jl:
        from scipy.ndimage import gaussian_filter as _gf
        _rp = np.abs(j - _gf(j, 1.0))
        _mr = (msk3 > 0.5) if msk3 is not None else ((imain[..., 0] > np.percentile(imain[..., 0], 70)) if imain is not None else None)
        IMGS.append(("Fine-scale roughness of the Jacobian", "|J − G(J)|, where G is a Gaussian with σ = 1 voxel, "
                     "measures the structure of the stretch at the scale of one voxel. Because a susceptibility "
                     "field varies smoothly away from air–tissue boundaries, a warp estimated at too small a λ "
                     "contains structure that is not part of the field, and the roughness therefore increases as λ "
                     "decreases. Its level also depends on the protocol (noise and voxel size), so that it should be "
                     "compared only between runs of the same protocol. Fixed display range, 0–0.1.",
                     _tiles([_rp], ["fine-scale roughness"], cmap="inferno", vmin=0, vmax=0.1,
                            cbar="fine-scale roughness |J − G(J)|", m=_mr)))
    if TRACE:
        ssd = [float(x.split()[2]) for x in TRACE]
        fig, ax = plt.subplots(figsize=(5.4, 2.1))
        ax.plot(ssd, "-", color="#1b6ca8", lw=1.4)
        ax.set_xlabel("iteration", fontsize=8.5); ax.set_ylabel("SSD", fontsize=8.5)
        ax.set_yscale("log"); ax.tick_params(labelsize=7.5)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        ax.grid(alpha=.15, lw=.6); ax.set_axisbelow(True)
        IMGS.append(("Convergence of topup", "Sum of squared differences between the corrected "
                     "polarities at each iteration, across all levels of the configuration.", _png(fig)))
except Exception as e:                       # a report is not worth a failed run
    IMGS.append(("Images that could not be drawn", "%s: %s" % (type(e).__name__, e), None))

# ---- write -----------------------------------------------------------------
E = lambda s: html.escape(s or "")
P = ['<!doctype html><meta charset="utf-8"><title>topup — %s</title>' % E(os.path.basename(OUT)),
     '''<style>
body{font:14px/1.62 Roboto,"Helvetica Neue",Arial,sans-serif;max-width:1000px;margin:2rem auto;padding:0 1.2rem;color:#202124}
h1{font-size:1.45rem;font-weight:500;margin:0 0 .15rem}
h2{font-size:1.1rem;font-weight:500;margin:2.1rem 0 .4rem;border-bottom:1px solid #e6e6e6;padding-bottom:.25rem}
h3{font-size:.95rem;font-weight:500;margin:1.3rem 0 .3rem;color:#444}
.sub{color:#5f6368;margin:0 0 1.4rem;font-size:13px}
table{border-collapse:collapse;margin:.5rem 0 1rem;font-size:13px}
th,td{padding:.26rem .85rem;text-align:left;border-bottom:1px solid #f0f0f0}
th{font-weight:500;color:#5f6368} td.n{text-align:right;font-variant-numeric:tabular-nums}
pre{background:#fafafa;border:1px solid #eee;padding:.7rem;overflow-x:auto;font-size:11.5px;line-height:1.5;white-space:pre-wrap}
img{max-width:100%;border:1px solid #ececec;border-radius:3px;margin:.2rem 0}
.note{color:#5f6368;font-size:13px;margin:.15rem 0 .7rem}
.v{padding:.45rem .8rem;border-radius:3px;margin:.35rem 0;font-size:13px}
.v.ok{background:#eef7ee;color:#1e7e34} .v.warn{background:#fdf6e3;color:#a07a00} .v.bad{background:#fdeeee;color:#b3261e}
details{margin:.5rem 0} summary{cursor:pointer;color:#5f6368;font-size:13px}
</style>''',
     "<h1>%s — %s</h1>" % ("topup_scale.sh" if WRAPPED else "topup_qc.sh", E(os.path.basename(OUT))),
     '<p class="sub">%s on %s. λ was derived from the acquisition parameters alone, '
     'λ = C·t<sub>RO</sub><sup>2</sup>·s<sub>PE</sub><sup>4</sup>; it was not adjusted to these data.</p>'
     % (time.strftime("%Y-%m-%d %H:%M"), E(socket.gethostname()))]
if not WRAPPED:
    P[-1] = ('<p class="sub">%s on %s. A topup run evaluated by topup_qc.sh. Because it was not run through '
             'topup_scale.sh, the configuration passed to topup is not recorded here.</p>'
             % (time.strftime("%Y-%m-%d %H:%M"), E(socket.gethostname())))

for cls, msg in VERDICT:
    P.append('<div class="v %s">%s</div>' % (cls, E(msg)))

if any(v for _, v in FACTS):
    P.append("<h2>Derived configuration</h2><table>")
    for k, v in FACTS:
        if v:
            P.append("<tr><th>%s</th><td class=n>%s</td></tr>" % (E(k), E(v)))
    P.append("</table>")

# The pictures are built in whatever order their inputs were loaded; they are
# read in the order the run happened and the evidence accumulates -- what went
# in, whether the two polarities came out agreeing, the field that did it, the
# Jacobian and its fine-scale roughness, then the mask everything below is measured in, the criterion as a
# map, and the convergence last.
ORDER = ["Input images of opposite phase-encode polarity and the corrected mean",
         "Absolute difference between the two polarities before and after correction",
         "Estimated off-resonance field",
         "Jacobian determinant of the warp",
         "Fine-scale roughness of the Jacobian",
         "Brain mask used for the measurements",
         "Polarity asymmetry of the phase-encode derivative",
         "Convergence of topup"]
IMGS.sort(key=lambda t: ORDER.index(t[0]) if t[0] in ORDER else len(ORDER))

for title, note, src in IMGS:
    P.append("<h2>%s</h2>" % E(title))
    P.append('<p class="note">%s</p>' % E(note))
    if src:
        P.append('<img src="%s">' % src)

for _t, _b in (("Configuration passed to topup", CFG), ("topup command line", CMD),
               ("Derivation of the configuration", AUTO)):
    if _b.strip():
        P.append("<h2>%s</h2><pre>%s</pre>" % (_t, E(_b)))
if HEAD.strip():
    P.append("<details><summary>Header of the run (all options as read by topup_scale.sh)</summary><pre>%s</pre></details>" % E(HEAD))
if TXT:
    P.append("<details><summary>Complete log (%d lines%s)</summary><pre>%s</pre></details>"
             % (TXT.count("\n") + 1, ", including the iteration trace of topup" if TRACE else "", E(TXT)))

# Last, because it happened last: the stretch is read off the finished run.
if SFACTS:
    P.append("<h2>Stretch of the acquisition and margin against folding</h2>")
    P.append('<p class="note">The stretch K describes how unevenly the acquisition displaces tissue. '
             'A voxel is displaced along the phase-encode axis by <i>d</i> = <i>f</i> · t<sub>RO</sub> · '
             's<sub>PE</sub>, that is, the field in hertz converted to millimetres by the readout time and '
             'the phase-encode voxel size. A uniform displacement only shifts the image; the distortion '
             'arises from the spatial variation of <i>d</i>, the local stretch ∂<i>d</i>/∂<i>x</i> along the '
             'phase-encode axis, which is dimensionless and equal to the Jacobian of topup minus one. K is '
             'the standard deviation of this stretch inside the brain mask. Where the local stretch reaches 1, '
             'the Jacobian reaches zero, the order of voxels along the phase-encode axis is reversed, signal '
             'from several locations is combined in one voxel, and no correction can recover it. All values '
             'are computed by <code>topup_qc.sh</code> from the completed run; nothing is re-estimated.</p>')
    P.append("<table>")
    for k, v in SFACTS:
        P.append("<tr><th>%s</th><td class=n>%s</td></tr>" % (E(k), E(v)))
    P.append("</table>")
    P.append("<details open><summary>Complete measurement output with the reference values "
             "for each measure</summary><pre>%s</pre></details>" % E(STXT))

open(HTMLOUT, "w").write("\n".join(P))
sys.stderr.write("  report: %s\n" % HTMLOUT)
PYREPORT
fi
