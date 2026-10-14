#!/usr/bin/env python3
# =============================================================================
# so3_sulc_align.py  --  data-driven initial rotation for MSMSulc
#
# WHY: MSMSulc's initial mesh (`*.sphere.rot.native`) is a crude affine-regression
# of the FreeSurfer folding reg (FreeSurfer2CaretConvertAndRegisterNonlinear.sh
# lines 444-447). For some hemispheres this lands the level-3 discrete optimizer
# (HOCR/QPBO) in a non-submodular basin where it hangs indefinitely (observed:
# A23111001 R, ~5h at 100% CPU, no convergence). Perturbing the initial rotation
# escapes the hang, but an ARBITRARY angle is not defensible.
#
# WHAT: this script estimates a REPRODUCIBLE initial rotation R in SO(3) that
# maximises the Pearson correlation between the subject's native sulc and the
# reference refsulc, then writes the rotated sphere so MSM starts already
# globally aligned (closer to the optimum -> gentler energy, no hang, less
# deformation). It is the same rigid pre-alignment FreeSurfer's mris_register
# does before its nonlinear stage.
#
# HOW (nearest-neighbour spherical resample; rotation of the source mesh):
#   corr(R) = pearson( refdata_i , srcdata[ nn_src( R^{-1} p_i ) ] )
#   over a coarse SO(3) Euler grid, then two local refinements around the peak.
#   Rotating the source mesh by R moves its data with it; nearest source vertex
#   to a ref point p is argmin_j |R v_j - p| = argmin_j |v_j - R^{-1} p|, so the
#   KD-tree over the (fixed) source vertices is built ONCE and only the query
#   points are rotated -- cheap enough for a full global search in seconds.
#
# Identity (the pipeline's current init) is always evaluated and reported as the
# baseline, so you can see whether the search actually improves the start.
#
# PIPELINE INTEGRATION (FreeSurfer2CaretConvertAndRegisterNonlinear.sh, right
# after line 447 which creates ${Subject}.${Hemisphere}.sphere.rot.native):
#
#   python3 ${StudyScriptDir}/so3_sulc_align.py \
#       --in-sphere  "$AtlasSpaceFolder"/"$NativeFolder"/${Subject}.${Hemisphere}.sphere.rot.native.surf.gii \
#       --in-data    "$AtlasSpaceFolder"/"$NativeFolder"/${Subject}.${Hemisphere}.sulc.native.shape.gii \
#       --ref-sphere "$AtlasSpaceFolder"/${Subject}.${Hemisphere}.sphere."$HighResMesh"k_fs_LR.surf.gii \
#       --ref-data   "$AtlasSpaceFolder"/${Subject}.${Hemisphere}.refsulc."$HighResMesh"k_fs_LR.shape.gii \
#       --out-sphere "$AtlasSpaceFolder"/"$NativeFolder"/${Subject}.${Hemisphere}.sphere.rot.native.surf.gii \
#       --out-matrix "$AtlasSpaceFolder"/"$NativeFolder"/MSMSulc/${Hemisphere}.so3init.mat
#
# It overwrites sphere.rot.native in place (identity output == no-op if the crude
# init was already optimal), so MSM downstream is unchanged. Guard it with a
# species/flag check if you only want it for rat.
# =============================================================================
import argparse, sys
import numpy as np
import nibabel as nib
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation


def load_surf(path):
    g = nib.load(path)
    coord = next(d for d in g.darrays if d.intent == nib.nifti1.intent_codes['NIFTI_INTENT_POINTSET'])
    tri   = next((d for d in g.darrays if d.intent == nib.nifti1.intent_codes['NIFTI_INTENT_TRIANGLE']), None)
    return g, coord, tri


def load_data(path):
    return nib.load(path).darrays[0].data.astype(np.float64).ravel()


def euler_grid(step_deg):
    """Coarse-ish near-uniform SO(3) sampling via an X-Y-Z Euler grid."""
    ax = np.arange(0, 360, step_deg)
    ay = np.arange(0, 180 + 1e-6, step_deg)   # polar: 0..180 inclusive
    az = np.arange(0, 360, step_deg)
    grid = np.array([[x, y, z] for x in ax for y in ay for z in az], dtype=float)
    return grid


def local_grid(center_deg, half_deg, step_deg):
    a = [np.arange(c - half_deg, c + half_deg + 1e-6, step_deg) for c in center_deg]
    return np.array([[x, y, z] for x in a[0] for y in a[1] for z in a[2]], dtype=float)


def corr_for(euler_batch, tree, src_data, ref_pts, ref_data, ref_mean, ref_c):
    """Pearson correlation of resampled src vs ref, for each Euler triple."""
    out = np.empty(len(euler_batch))
    for i, e in enumerate(euler_batch):
        Rinv = Rotation.from_euler('XYZ', e, degrees=True).inv()
        q = Rinv.apply(ref_pts)                      # rotate query points by R^-1
        _, idx = tree.query(q, k=1)
        s = src_data[idx]
        sc = s - s.mean()
        denom = np.sqrt((sc * sc).sum()) * ref_mean
        out[i] = (sc @ ref_c) / denom if denom > 0 else -1.0
    return out


def main():
    ap = argparse.ArgumentParser(description="SO(3) sulc-correlation initial rotation for MSMSulc")
    ap.add_argument('--in-sphere', required=True, help='source sphere carrying the native data (sphere.rot.native)')
    ap.add_argument('--in-data',   required=True, help='source per-vertex data (sulc.native.shape.gii)')
    ap.add_argument('--ref-sphere', required=True, help='reference sphere (sphere.164k_fs_LR)')
    ap.add_argument('--ref-data',   required=True, help='reference per-vertex data (refsulc.164k_fs_LR)')
    ap.add_argument('--out-sphere', required=True, help='output rotated sphere (may equal --in-sphere)')
    ap.add_argument('--out-matrix', default=None, help='optional 4x4 world rotation matrix (wb_command-compatible)')
    ap.add_argument('--coarse-step', type=float, default=30.0, help='coarse Euler step in degrees (default 30)')
    ap.add_argument('--nsamp', type=int, default=8000, help='ref vertices sampled for correlation (default 8000)')
    ap.add_argument('--seed', type=int, default=1234, help='subsample seed (reproducible)')
    args = ap.parse_args()

    # nibabel infers the writer from the extension: --out-sphere must end in .gii
    if not args.out_sphere.endswith('.gii'):
        sys.exit(f"ERROR: --out-sphere must end in .gii (nibabel picks format by extension); got {args.out_sphere}")

    g_src, src_coord, _ = load_surf(args.in_sphere)
    Vsrc = src_coord.data.astype(np.float64)
    src_data = load_data(args.in_data)
    if len(src_data) != len(Vsrc):
        sys.exit(f"ERROR: in-data N={len(src_data)} != in-sphere V={len(Vsrc)}")

    _, ref_coord, _ = load_surf(args.ref_sphere)
    Vref = ref_coord.data.astype(np.float64)
    ref_data = load_data(args.ref_data)
    if len(ref_data) != len(Vref):
        sys.exit(f"ERROR: ref-data N={len(ref_data)} != ref-sphere V={len(Vref)}")

    in_radius = float(np.linalg.norm(Vsrc, axis=1).mean())

    # unit vectors for angular nearest-neighbour
    Usrc = Vsrc / np.linalg.norm(Vsrc, axis=1, keepdims=True)
    Uref = Vref / np.linalg.norm(Vref, axis=1, keepdims=True)
    tree = cKDTree(Usrc)

    # subsample ref for speed; drop NaNs
    rng = np.random.default_rng(args.seed)
    good = np.where(~np.isnan(ref_data))[0]
    n = min(args.nsamp, len(good))
    sel = np.sort(rng.choice(good, size=n, replace=False))
    ref_pts = Uref[sel]
    ref_val = ref_data[sel]
    ref_c = ref_val - ref_val.mean()
    ref_mean = np.sqrt((ref_c * ref_c).sum())

    def best_over(grid):
        c = corr_for(grid, tree, src_data, ref_pts, ref_val, ref_mean, ref_c)
        k = int(np.argmax(c))
        return grid[k], c[k]

    # baseline = identity (the pipeline's current crude init)
    id_corr = corr_for(np.zeros((1, 3)), tree, src_data, ref_pts, ref_val, ref_mean, ref_c)[0]

    # stage 1: coarse global
    cg = euler_grid(args.coarse_step)
    be, bc = best_over(cg)
    print(f"[so3] identity(baseline) corr = {id_corr:.4f}")
    print(f"[so3] coarse  ({len(cg)} rots @ {args.coarse_step:g}deg): best corr = {bc:.4f} at euler={be}")

    # stage 2+3: local refinement
    for half, step in [(args.coarse_step, args.coarse_step / 3.0),
                       (args.coarse_step / 3.0, args.coarse_step / 9.0)]:
        lg = local_grid(be, half, step)
        be2, bc2 = best_over(lg)
        if bc2 >= bc:
            be, bc = be2, bc2
        print(f"[so3] refine (+/-{half:g} @ {step:g}deg, {len(lg)} rots): best corr = {bc:.4f} at euler={be}")

    # if the search cannot beat identity, keep identity (no-op)
    use_identity = bc <= id_corr + 1e-4
    R = np.eye(3) if use_identity else Rotation.from_euler('XYZ', be, degrees=True).as_matrix()
    final_corr = id_corr if use_identity else bc
    print(f"[so3] chosen: {'IDENTITY (baseline already optimal)' if use_identity else 'euler='+str(be)}"
          f"  final corr = {final_corr:.4f}  (gain {final_corr-id_corr:+.4f})")

    # apply to ALL vertices, reproject to input radius, write (preserving faces + metadata)
    Vout = (R @ Vsrc.T).T
    Vout = Vout / np.linalg.norm(Vout, axis=1, keepdims=True) * in_radius
    src_coord.data = Vout.astype(np.float32)
    nib.save(g_src, args.out_sphere)
    print(f"[so3] wrote {args.out_sphere} (radius {in_radius:.2f})")

    if args.out_matrix:
        M = np.eye(4); M[:3, :3] = R
        np.savetxt(args.out_matrix, M, fmt="%.10f")
        print(f"[so3] wrote matrix {args.out_matrix}")


if __name__ == '__main__':
    main()
