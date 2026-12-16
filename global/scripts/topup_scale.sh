#!/bin/bash
# =============================================================================
# topup_scale.sh - FSL topup with the configuration derived from the image
#                  header and the acqp file.
#
#   warpres, fwhm  the base config's ladder in units of the voxel size
#   levels         how many spline knot spacings fit across the brain (from S)
#   lambda         C * t_RO^2 * s_PE^4, x10 per coarser level
#
# --imain is run unchanged; every output is in its original space. After topup,
# the minimum Jacobian (folding check) and lambda*BE are printed.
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
# Requires: FSL (topup, fslval, fslmaths, fslstats, fslcpgeom), python3
# =============================================================================
set -eu

usage() {
    cat << 'EOF'
Usage: topup_scale.sh --imain=<img> --datain=<acqp> --out=<base> [options]

Required (on the command line, or inside --config):
  --imain=<img>       Input 4D image
  --datain=<acqp>     Acquisition parameters (--acqp is a synonym). Passed to
                      topup unchanged; column 4 (total readout time) and
                      columns 1-3 (phase-encode axis) are read for lambda
  --out=<base>        Base name for topup output files

Options:
  --scale=<S>         Brain scale relative to human, (1600000 mm^3/V_brain)^(1/3):
                      1 human, 1.6 chimpanzee, 2.5 macaque, 5.8 marmoset, 10 rat.
                      Sets only the number of levels [default: 1]
  --levels=<n>        Override the number of levels
  --config=<file>     Use this topup config instead of deriving one
  --baseconfig=<file> Ladder shape to derive from instead of the built-in one
                      (the constant C was calibrated with the built-in shape)
  --b0=<T>            Field strength as the scanner reports it (2.89 for a
                      Siemens "3 T", 6.98 for a Siemens "7 T"), used only for
                      the predicted stretch K [default: 2.89]
  --dryrun            Print the derived configuration and stop
  --logout=<file>     Log file [default: <out>.topup_scale_log]

  --fout --iout --jacout --dfout --rbmout and any other topup option are passed
  to topup. --nthr=4 and -v are added unless given.

Example:
  topup_scale.sh --imain=all_b0 --datain=acqparams.txt --out=topup_results \
                 --fout=field --iout=corrected --jacout=jac --scale=2.5
EOF
    exit 0
}
[[ $# -eq 0 ]] && usage

SCALE=""; NLEV=""; IMAIN=""; OUT=""; DATAIN=""; LOGOUT=""; B0=2.89; DRYRUN=0
FOUT=""; IOUT=""; JOUT=""; DFOUT=""; RBMOUT=""; CONFIG="auto"
BASECONFIG=""
TOPUP_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)      usage ;;
        --scale=*)      SCALE="${1#*=}" ;;
        --scale)        SCALE="$2"; shift ;;
        --levels=*)     NLEV="${1#*=}" ;;
        --imain=*)      IMAIN="${1#*=}"; IMAIN="${IMAIN%.nii.gz}" ;;
        --out=*)        OUT="${1#*=}";   OUT="${OUT%.nii.gz}" ;;
        --fout=*)       FOUT="${1#*=}";  FOUT="${FOUT%.nii.gz}" ;;
        --iout=*)       IOUT="${1#*=}";  IOUT="${IOUT%.nii.gz}" ;;
        --jacout=*)     JOUT="${1#*=}";  JOUT="${JOUT%.nii.gz}" ;;
        --dfout=*)      DFOUT="${1#*=}"; DFOUT="${DFOUT%.nii.gz}" ;;
        --rbmout=*)     RBMOUT="${1#*=}" ;;
        --config=*)     CONFIG="${1#*=}" ;;
        --baseconfig=*) BASECONFIG="${1#*=}" ;;
        --datain=*|--acqp=*) DATAIN="${1#*=}" ;;
        --datain|--acqp)     DATAIN="$2"; shift ;;
        --logout=*)     LOGOUT="${1#*=}" ;;
        --b0=*)         B0="${1#*=}" ;;
        --dryrun)       DRYRUN=1 ;;
        *)              TOPUP_ARGS+=("$1") ;;
    esac
    shift
done

# A user config may itself carry --imain, --out etc.; the command line wins.
if [[ "$CONFIG" != "auto" ]]; then
    [[ -f "$CONFIG" ]] || { echo "ERROR: config not found: ${CONFIG}"; exit 1; }
    from_config() {
        grep -E "^[[:space:]]*--$1[[:space:]]*[=[:space:]]" "$CONFIG" | tail -1 \
            | sed "s/^[[:space:]]*--$1[[:space:]]*[=[:space:]]*//" | tr -d ' \t' || true
    }
    v=$(from_config imain);  [[ -z "$IMAIN"  && -n "$v" ]] && IMAIN="${v%.nii.gz}"
    v=$(from_config out);    [[ -z "$OUT"    && -n "$v" ]] && OUT="${v%.nii.gz}"
    v=$(from_config datain); [[ -z "$DATAIN" && -n "$v" ]] && DATAIN="$v"
    v=$(from_config acqp);   [[ -z "$DATAIN" && -n "$v" ]] && DATAIN="$v"
    v=$(from_config fout);   [[ -z "$FOUT"   && -n "$v" ]] && FOUT="${v%.nii.gz}"
    v=$(from_config iout);   [[ -z "$IOUT"   && -n "$v" ]] && IOUT="${v%.nii.gz}"
    v=$(from_config jacout); [[ -z "$JOUT"   && -n "$v" ]] && JOUT="${v%.nii.gz}"
    v=$(from_config dfout);  [[ -z "$DFOUT"  && -n "$v" ]] && DFOUT="${v%.nii.gz}"
    v=$(from_config rbmout); [[ -z "$RBMOUT" && -n "$v" ]] && RBMOUT="$v"
fi

if [[ -n "$SCALE" ]]; then SCALE_SRC="--scale"; else SCALE=1; SCALE_SRC="default, no --scale given"; fi
V_HUMAN_REF=1600000   # human brain volume (mm^3) that defines S = 1

err=0
[[ -z "$IMAIN"  ]] && { echo "ERROR: --imain is required"; err=1; }
[[ -z "$OUT"    ]] && { echo "ERROR: --out is required"; err=1; }
[[ -z "$DATAIN" ]] && { echo "ERROR: --datain (or --acqp) is required"; err=1; }
(( err )) && exit 1
[[ -f "$DATAIN" ]] || { echo "ERROR: datain not found: $DATAIN"; exit 1; }
IMAIN_FILE="${IMAIN}.nii.gz"
[[ -f "$IMAIN_FILE" ]] || { echo "ERROR: imain not found: $IMAIN_FILE"; exit 1; }

WORKDIR="${OUT}_scale"
mkdir -p "$WORKDIR"
LOGOUT="${LOGOUT:-${OUT}.topup_scale_log}"
exec > >(tee "$LOGOUT") 2>&1
trap 'rm -rf "$WORKDIR"' EXIT

echo "=== topup_scale.sh ==="
echo "  SCALE     : ${SCALE}  (from ${SCALE_SRC})  [config only; imain is not scaled]"
echo "  imain     : ${IMAIN_FILE}"
echo "  out       : ${OUT}"
echo "  datain    : ${DATAIN} (passed through unchanged)"
if [[ "$CONFIG" == "auto" ]]; then
    echo "  config    : auto (generated from header + base config; see below)"
else
    echo "  config    : ${CONFIG} (passed to topup unchanged)"
fi
[[ -n "$FOUT"   ]] && echo "  fout      : ${FOUT}.nii.gz"
[[ -n "$IOUT"   ]] && echo "  iout      : ${IOUT}.nii.gz"
[[ -n "$JOUT"   ]] && echo "  jacout    : ${JOUT}.nii.gz"
[[ -n "$DFOUT"  ]] && echo "  dfout     : ${DFOUT}_??.nii.gz"
[[ -n "$RBMOUT" ]] && echo "  rbmout    : ${RBMOUT}_??.mat"
echo "  logout    : ${LOGOUT}"
echo "  WORKDIR   : ${WORKDIR}"

# The Jacobian is always written, since the folding check needs it.
JOUT_RUN="${JOUT:-${WORKDIR}/jout}"

# -----------------------------------------------------------------------------
# Derive the configuration
# -----------------------------------------------------------------------------
if [[ "$CONFIG" == "auto" ]]; then
    CONFIG="${WORKDIR}/config_auto.cnf"
    if [[ -z "$BASECONFIG" ]]; then
        # The built-in base (shape) configuration: the HCP diffusion ladder at 1.25 mm, warpres = 1.25*[16,8,4,2,1],
        # fwhm = warpres/2 with 0 at the finest level. The per-level keys give the SHAPE of the ladder (re-dimensioned to
        # the voxel size and truncated to the last n levels); the other keys are copied verbatim; --lambda is ignored and
        # recomputed as C * t_RO^2 * s_PE^4. C was calibrated with exactly this shape, so it is part of the method and is
        # kept inside the script (until 2026-12-15 it was a separate file, topup_scale.cnf, beside this script).
        BASECONFIG="${WORKDIR}/topup_scale_base.cnf"
        cat > "$BASECONFIG" << 'CNFEOF'
--warpres=20,10,5,2.5,1.25
--subsamp=1,1,1,1,1
--fwhm=10,5,2.5,1.25,0
--miter=20,20,30,30,20
--lambda=1e-12,1e-11,1e-10,1e-9,1e-8
--ssqlambda=1
--estmov=1,1,1,1,1
--minmet=0,0,0,0,0
--regmod=bending_energy
--splineorder=3
--numprec=double
--interp=spline
--scale=1
--regrid=1
CNFEOF
        BASE_LABEL="built-in base configuration"
    else
        [[ -f "$BASECONFIG" ]] || { echo "ERROR: base config not found: ${BASECONFIG}"; exit 1; }
        echo "  WARNING   : --baseconfig=${BASECONFIG}: the constant C was calibrated with the built-in ladder shape,"
        echo "              not with this one"
        BASE_LABEL="$BASECONFIG"
    fi
    python3 - "$IMAIN_FILE" "$SCALE" "$V_HUMAN_REF" "${NLEV:-0}" "$CONFIG" "$BASECONFIG" "$DATAIN" "$B0" "$BASE_LABEL" << 'PYEOF' || exit 1
import sys, subprocess
img, S, v_human, nlev_req, out, base, datain, b0, base_label = sys.argv[1:10]
S, v_human, nlev_req, b0 = float(S), float(v_human), int(nlev_req), float(b0)

def fslval(k):
    return float(subprocess.check_output(["fslval", img, k]).decode().strip())
pix = [fslval("pixdim%d" % i) for i in (1, 2, 3)]
s_vox = (pix[0] * pix[1] * pix[2]) ** (1.0 / 3.0)   # geometric mean voxel size
L = (v_human ** (1.0 / 3.0)) / S                   # brain linear extent, mm

# acqp: column 4 = total readout time, columns 1-3 = phase-encode direction.
rot_rows, pe_axes = [], []
try:
    with open(datain) as fh:
        for line in fh:
            f = line.split()
            if len(f) < 4:
                continue
            try:
                v = [float(x) for x in f[:4]]
            except ValueError:
                continue
            ax = max(range(3), key=lambda i: abs(v[i]))
            if abs(v[ax]) < 0.5 or v[3] <= 0:
                continue
            rot_rows.append(v[3])
            pe_axes.append(ax)
except OSError as e:
    sys.exit("ERROR: cannot read acqp file %s: %s" % (datain, e))
if not rot_rows:
    sys.exit("ERROR: no usable rows in acqp file %s -- lambda needs the total\n"
             "       readout time (column 4) and the phase-encode direction\n"
             "       (columns 1-3)" % datain)
_r = sorted(rot_rows)
t_ro = _r[len(_r) // 2] if len(_r) % 2 else 0.5 * (_r[len(_r) // 2 - 1] + _r[len(_r) // 2])
if max(rot_rows) > 1.05 * min(rot_rows):
    sys.stderr.write("  auto-config: WARNING readout times in %s span %.3g-%.3g s "
                     "(%.2fx);\n               lambda uses the median %.4g s\n"
                     % (datain, min(rot_rows), max(rot_rows),
                        max(rot_rows) / min(rot_rows), t_ro))
if len(set(pe_axes)) > 1:
    sys.stderr.write("  auto-config: note %d phase-encode axes in %s; s_PE taken "
                     "from the first\n" % (len(set(pe_axes)), datain))
s_pe = pix[pe_axes[0]]

# Base config: per-level ladders (comma lists) and verbatim keys, in file order.
base_arr, base_other, base_order = {}, {}, []
with open(base) as fh:
    for line in fh:
        t = line.strip()
        if not t or t.startswith("#") or "=" not in t:
            continue
        k, v = t.split("=", 1)
        k = k.strip().lstrip("-")
        v = v.split("#")[0].strip()
        base_order.append(k)
        if "," in v:
            base_arr[k] = [float(x) for x in v.split(",")]
        else:
            base_other[k] = v
for need in ("warpres", "fwhm", "miter"):
    if need not in base_arr:
        sys.exit("ERROR: base config %s has no per-level --%s" % (base, need))
s_base = base_arr["warpres"][-1]          # finest warpres = voxel size it was tuned at
nlev_base = len(base_arr["warpres"])

# Regularisation constant C of lambda = C * t_RO^2 * s_PE^4 (the manuscript's
# lambda rule; fitted across species and protocols).
LAM_C = 5.710e-5

# Levels: largest n with L / (s_vox * 2^(n-1)) >= 4, i.e. at least four knots
# across the brain at the coarsest level, capped at the base's level count.
nlev = nlev_req
if not nlev:
    nlev = 1
    while nlev < nlev_base and L / (s_vox * 2 ** nlev) >= 4.0:
        nlev += 1
warpres = [s_vox * (w / s_base) for w in base_arr["warpres"][-nlev:]]
fwhm    = [s_vox * (f / s_base) for f in base_arr["fwhm"][-nlev:]]
subsamp = [1] * nlev
lam_fin = LAM_C * t_ro ** 2 * s_pe ** 4
lam = [lam_fin * 10.0 ** (i - (nlev - 1)) for i in range(nlev)]

j = lambda v, f="%g": ",".join(f % x for x in v)
derived = {"warpres": j(warpres), "fwhm": j(fwhm),
           "subsamp": j(subsamp, "%d"), "lambda": j(lam, "%.4g")}
with open(out, "w") as fh:
    fh.write("# auto-generated by topup_scale.sh from the %s\n" % base_label if base_label.startswith("built-in") else "# auto-generated by topup_scale.sh from %s\n" % base_label)
    fh.write("# native voxel s=%.4g mm, s_PE=%.4g mm, brain scale S=%.4g, %d of %d levels\n"
             % (s_vox, s_pe, S, nlev, nlev_base))
    fh.write("# base s=%.4g mm; lambda = %.3g * t_RO^2 * s_PE^4 "
             "= %.3g * %.5g^2 * %.4g^4\n" % (s_base, LAM_C, LAM_C, t_ro, s_pe))
    fh.write("# t_RO read from %s; S enters the level count only, not lambda\n" % datain)
    fh.write("# everything here is in NATIVE mm; imain is not scaled\n")
    for k in dict.fromkeys(base_order):
        if k in derived:
            fh.write("--%s=%s\n" % (k, derived[k]))
        elif k in base_arr:           # other per-level keys: the base's last nlev
            vals = base_arr[k][-nlev:]
            fmt = "%d" if all(float(x).is_integer() for x in vals) else "%g"
            fh.write("--%s=%s\n" % (k, j(vals, fmt)))
        else:
            fh.write("--%s=%s\n" % (k, base_other[k]))
    for k in derived:
        if k not in base_order:
            fh.write("--%s=%s\n" % (k, derived[k]))
sys.stderr.write("  auto-config: base=%s (s_base=%.4g mm, %d levels)\n" % (base_label, s_base, nlev_base))
sys.stderr.write("  auto-config: s=%.4g mm  s_PE=%.4g mm  S=%.4g  L=%.4g mm  levels=%d  subsamp=%s\n"
                 % (s_vox, s_pe, S, L, nlev, j(subsamp, "%d")))
sys.stderr.write("  auto-config: t_RO=%.5g s (acqp col 4, %d rows)\n" % (t_ro, len(rot_rows)))
sys.stderr.write("  auto-config: lambda(finest, native)=%.3g = %.3g*t_RO^2*s_PE^4\n" % (lam_fin, LAM_C))

# Predicted stretch K = dB * t_RO * s_PE / L, with dB = 119 Hz measured on
# Siemens 3 T (2.89 T) scanners and scaled linearly with B0.
DB_3T, B_REF = 119.0, 2.89
k_pred = DB_3T * (b0 / B_REF) * t_ro * s_pe / L
sys.stderr.write("  auto-config: predicted stretch K=%.3f at %g T (dB=%.0f Hz)*t_RO*s_PE/L%s\n"
                 % (k_pred, b0, DB_3T * b0 / B_REF,
                    "   [S defaults to 1: give --scale for a real L]" if abs(S - 1.0) < 1e-9 else ""))
PYEOF
    echo "  Generated config: ${CONFIG}"
fi

if [[ "$DRYRUN" -eq 1 ]]; then
    echo ""
    echo "--- --dryrun: config only, topup not run ---"
    sed 's/^/  /' "$CONFIG"
    exit 0
fi

# -----------------------------------------------------------------------------
# Run topup
# -----------------------------------------------------------------------------
echo ""
echo "--- Running topup ---"
echo ""
echo "  --- configuration passed to topup (${CONFIG}) ---"
sed 's/^/  | /' "$CONFIG"
echo "  --- end configuration ---"

# topup needs --key=value; join any "--key value" pairs
ARGS=()
i=0
while [[ $i -lt ${#TOPUP_ARGS[@]} ]]; do
    a="${TOPUP_ARGS[$i]}"; n=$(( i + 1 ))
    if [[ "$a" == --* && $n -lt ${#TOPUP_ARGS[@]} && "${TOPUP_ARGS[$n]}" != -* ]]; then
        ARGS+=("${a}=${TOPUP_ARGS[$n]}"); i=$(( i + 2 ))
    else
        ARGS+=("$a"); i=$(( i + 1 ))
    fi
done

for f in "$OUT" "$FOUT" "$IOUT" "$JOUT" "$DFOUT" "$RBMOUT"; do
    [[ -n "$f" ]] && mkdir -p "$(dirname "$f")"
done

CMD=(topup --imain="$IMAIN" --out="$OUT" "${ARGS[@]}" --datain="$DATAIN" --config="$CONFIG")
[[ -n "$FOUT"   ]] && CMD+=(--fout="$FOUT")
[[ -n "$IOUT"   ]] && CMD+=(--iout="$IOUT")
CMD+=(--jacout="$JOUT_RUN")
[[ -n "$DFOUT"  ]] && CMD+=(--dfout="$DFOUT")
[[ -n "$RBMOUT" ]] && CMD+=(--rbmout="$RBMOUT")
# -v prints the per-iteration cost that the lambda*BE check reads
printf '%s\n' "${CMD[@]}" | grep -qx -- '-v' || CMD+=(-v)
printf '%s\n' "${CMD[@]}" | grep -q -- '--nthr' || CMD+=(--nthr=4)
echo ""
echo "  --- topup command line ---"
printf '  | %s\n' "${CMD[@]}"
echo "  --- end command line ---"
echo ""
TRACE="${WORKDIR}/topup_trace.log"
"${CMD[@]}" | tee "$TRACE"
TOPUP_RC=${PIPESTATUS[0]}
if (( TOPUP_RC != 0 )); then
    echo ""
    echo "ERROR: topup exited with status ${TOPUP_RC} (see the messages above); no output was checked"
    exit "$TOPUP_RC"
fi

# topup writes jacout/dfout without orientation; copy it from --imain
shopt -s nullglob
JACS=("${JOUT_RUN}"_*.nii.gz)
for f in "${JACS[@]}" ${DFOUT:+"${DFOUT}"_*.nii.gz}; do
    fslcpgeom "$IMAIN" "$f" -d
done
shopt -u nullglob

# -----------------------------------------------------------------------------
# Folding check: minimum Jacobian over every acqp row, inside a 25th-centile
# threshold of --imain (the brain only if --imain is brain-extracted).
# J <= 0 means the voxel order along PE has reversed.
# -----------------------------------------------------------------------------
FOLD=""
if [[ ${#JACS[@]} -gt 0 ]]; then
    fslmaths "$IMAIN" -Tmean -thrP 25 -bin "${WORKDIR}/foldmask"
    for f in "${JACS[@]}"; do
        fslstats "$f" -k "${WORKDIR}/foldmask" -R
    done > "${WORKDIR}/jmin.txt"
    FOLD=$(awk 'NR == 1 || $1 < m { m = $1 } END { if (NR) printf "%.4f", m }' "${WORKDIR}/jmin.txt")
fi
if [[ -n "$FOLD" ]]; then
    echo ""
    echo "  folding check: min Jacobian = ${FOLD}   (inside a 25th-centile threshold"
    echo "                 on --imain, which is the brain only if --imain is brain-extracted)"
    awk -v v="$FOLD" 'BEGIN {
        if (v <= 0)        print "    The warp reverses the voxel order along PE somewhere in that mask. If\n             --imain was not brain-extracted this is most likely outside the brain.\n             Check it on a real brain mask:\n                 topup_qc.sh --in=<out> --mask=<brain mask>"
        else if (v < 0.05) print "    positive but very small; one more decade of --lambda would leave margin."
        else               print "    no folding, and none outside the brain either."
    }'
fi

# Regularisation check: with --ssqlambda=1 topup's cost is SSD + lambda*SSD*BE,
# so Reg/SSD of the last iteration is lambda*BE.
LAMBE=$(awk '/^SSD =/ {ssd=$3; reg=$9} END {if (ssd+0>0) printf "%.4f", reg/ssd}' "$TRACE" || true)
if [[ -n "$LAMBE" ]]; then
    echo ""
    echo "  regularisation check: lambda*BE = ${LAMBE}   (0.07-0.6 at verified optima)"
    awk -v v="$LAMBE" 'BEGIN {
        if (v < 0.02)      print "    WARNING: near zero - the regularisation is not doing anything; check --lambda."
        else if (v > 1.0)  print "    far above anything seen at a verified optimum; check --lambda."
        else               print "    plausible (wide range; read the folding check instead)."
    }'
fi

echo ""
echo "=== topup_scale.sh: done ==="
