#!/usr/bin/env python3
"""Rebuild the picture-projected 3D models as round, plush-style figures.

Each player-supplied character picture (App/Resources/Characters/cNN.png) is
"inflated" into a closed 3D shape:

  * shape: Poisson inflation of the silhouette (thickness follows local width,
    so bodies are round and thin props stay thin), extracted with marching cubes,
    smoothed and decimated;
  * front: the picture itself (projected straight on);
  * sides and back: the picture's own body colours with the face, lines and
    small details removed, so turning the figure never shows smeared texture.

Output matches the sculpted models supplied with the game: Y-up, metres, feet at
y = 0, largest side 0.18 m, one mesh /Character/Body with a UsdPreviewSurface
material /Character/Paint (texture 0/paint.jpg).

Usage: python tools/rebuild_models.py OUT_DIR [ids...]
Needs: numpy scipy scikit-image opencv-python-headless trimesh fast-simplification usd-core
"""

import os
import sys

import cv2
import fast_simplification
import numpy as np
import trimesh
from PIL import Image
from scipy import ndimage, sparse
from scipy.sparse.linalg import splu, spsolve
from skimage import measure

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHAR_DIR = os.path.join(ROOT, "App", "Resources", "Characters")

GRID = 256          # field resolution (the 500 px picture is sampled at this size)
DEPTH = 0.78        # half-thickness relative to a sphere (1 = round as a ball)
FACES = 10000       # target triangle count (normals come from the field, so shading stays smooth)
TEX = 512           # each half of the texture atlas is TEX x TEX
SIZE = 0.18         # largest side in metres, like the sculpted figures


def load(cid):
    im = Image.open(os.path.join(CHAR_DIR, f"c{cid:02d}.png")).convert("RGBA")
    a = np.asarray(im).astype(np.float32) / 255
    return a[..., :3], a[..., 3]


def clean_mask(alpha):
    """Silhouette for the figure, as a soft field S whose 0.5 level is the outline (so the
    inflation can use the outline's sub-pixel position). The drawn outline's zigzags and
    fur scallops are smoothed away (they would become ridges round the sides), hairline
    strokes dropped, and props that really stick out (antennae, swords, forks) kept."""
    hard = alpha > 0.5
    hard = ndimage.binary_opening(hard, structure=np.ones((3, 3)), iterations=1)
    soft = cv2.GaussianBlur(hard.astype(np.float32), (0, 0), 10.0)
    smooth = soft > 0.5
    rest = hard & ~smooth
    lab, n = ndimage.label(rest)
    if n:
        reach = ndimage.distance_transform_edt(~smooth)
        far = ndimage.maximum(reach, lab, range(1, n + 1))
        props = np.isin(lab, 1 + np.flatnonzero(far > 6)) & ndimage.binary_dilation(hard, iterations=1)
        # props keep their own shape, softened a little
        soft = np.maximum(soft, cv2.GaussianBlur(props.astype(np.float32), (0, 0), 1.5))
    mask = soft > 0.5
    lab, n = ndimage.label(mask)
    if n > 1:
        sizes = ndimage.sum(mask, lab, range(1, n + 1))
        drop = np.isin(lab, 1 + np.flatnonzero(sizes < 0.03 * sizes.max()))
        soft[ndimage.binary_dilation(drop, iterations=3)] = 0
        mask = soft > 0.5
    # fill pinholes only; real gaps (between an arm and a prop) stay open
    holes = ndimage.binary_fill_holes(mask) & ~mask
    lab, n = ndimage.label(holes)
    if n:
        sizes = ndimage.sum(holes, lab, range(1, n + 1))
        small = np.isin(lab, 1 + np.flatnonzero(sizes < 300))
        soft[ndimage.binary_dilation(small, iterations=2) & ~mask | small] = 1
        mask = soft > 0.5
    return mask, soft


def extend_colors(rgb, mask, iterations=40):
    """Pushes edge colours outwards so texture filtering never pulls in the background."""
    out = rgb.copy()
    known = mask.copy()
    for _ in range(iterations):
        grown = ndimage.binary_dilation(known)
        ring = grown & ~known
        if not ring.any():
            break
        acc = np.zeros_like(out)
        cnt = np.zeros(out.shape[:2], np.float32)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                k = np.roll(np.roll(known, dy, 0), dx, 1)
                v = np.roll(np.roll(out, dy, 0), dx, 1)
                acc += v * k[..., None]
                cnt += k
        fill = ring & (cnt > 0)
        out[fill] = acc[fill] / cnt[fill][:, None]
        known = known | fill
    out[~known] = out[known].mean(0)
    return out


def harmonic_fill(rgb, known):
    """Colours everywhere from the `known` pixels, blended smoothly (Laplace equation with
    the known pixels held fixed), at half resolution."""
    h, w = known.shape
    small_rgb = cv2.resize(rgb, (w // 2, h // 2), interpolation=cv2.INTER_AREA)
    k = cv2.resize(known.astype(np.float32), (w // 2, h // 2), interpolation=cv2.INTER_AREA) > 0.5
    if not k.any():
        return np.broadcast_to(rgb.reshape(-1, 3).mean(0), rgb.shape).copy()
    hh, ww = k.shape
    idx = -np.ones((hh, ww), np.int64)
    ys, xs = np.nonzero(~k)
    n = len(ys)
    idx[ys, xs] = np.arange(n)
    rows, cols, vals = [], [], []
    diag = np.zeros(n)
    rhs = np.zeros((n, 3))
    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        ny, nx = ys + dy, xs + dx
        inb = (ny >= 0) & (ny < hh) & (nx >= 0) & (nx < ww)
        diag += inb
        nyc, nxc = np.clip(ny, 0, hh - 1), np.clip(nx, 0, ww - 1)
        j = idx[nyc, nxc]
        unk = inb & (j >= 0)
        kn = inb & (j < 0)
        rows.append(np.arange(n)[unk])
        cols.append(j[unk])
        vals.append(-np.ones(unk.sum()))
        rhs[kn] += small_rgb[nyc[kn], nxc[kn]]
    rows.append(np.arange(n))
    cols.append(np.arange(n))
    vals.append(diag)
    A = sparse.csc_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(n, n))
    lu = splu(A)
    out = small_rgb.copy()
    for c in range(3):
        out[ys, xs, c] = lu.solve(rhs[:, c])
    return cv2.resize(out, (w, h), interpolation=cv2.INTER_LINEAR)


def body_colors(rgb, mask):
    """What the sides and back look like: the colours just inside the character's outer
    edge (past the drawn outline), blended across the whole figure. A hood, mane or dark
    body stays that colour all round; faces, blush and lines never reach the back."""
    dist = ndimage.distance_transform_edt(mask)
    local_max = ndimage.maximum_filter(dist, size=9)
    inner = np.minimum(7.0, local_max * 0.8)          # thin props: sample their centre line
    ring = mask & (dist >= inner) & (dist <= 20)
    u8 = (rgb * 255).astype(np.uint8)
    light = cv2.cvtColor(u8, cv2.COLOR_RGB2LAB)[..., 0].astype(np.float32)
    dark = light < 140                                # lines, including their grey edges
    # Dark pixels are lines unless they form a large dark area of the edge (a dark hood).
    frac = cv2.GaussianBlur((ring & dark).astype(np.float32), (0, 0), 8) / (
        cv2.GaussianBlur(ring.astype(np.float32), (0, 0), 8) + 1e-6)
    lab, n = ndimage.label(ring & dark)
    big = np.zeros_like(ring)
    if n:
        sizes = ndimage.sum(ring & dark, lab, range(1, n + 1))
        big = np.isin(lab, 1 + np.flatnonzero(sizes > 600))
    keep = ring & (~dark | (big & (frac > 0.75)))
    out = harmonic_fill(rgb, keep)
    return cv2.GaussianBlur(out, (0, 0), 4.0)


def front_colors(rgb, mask, slope):
    """The picture on front-facing surfaces; body colour where the surface turns
    steeply away (the sides), where the picture would only show as a smear. Dark
    line pixels give way a little earlier than coloured detail."""
    body = body_colors(rgb, mask)
    u8 = (rgb * 255).astype(np.uint8)
    light = cv2.cvtColor(u8, cv2.COLOR_RGB2LAB)[..., 0].astype(np.float32)
    dark = np.clip((130 - light) / 40, 0, 1)
    t_color = np.clip((2.6 - slope) / 1.0, 0, 1)
    t_line = np.clip((2.0 - slope) / 0.8, 0, 1)
    t = t_color * (1 - dark) + np.minimum(t_color, t_line) * dark
    t[~mask] = 0
    t = t[..., None]
    return rgb * t + body * (1 - t), body


def poisson_subpixel(S):
    """Solves -laplace(u) = 1 inside {S > 0.5} with u = 0 on the 0.5 level of S, placed at
    its sub-pixel position along each grid line (Shortley-Weller differences). A boundary
    snapped to pixel centres would step along near-vertical edges, and each step becomes a
    visible band on the figure's side.
    Returns u inside and, outside, the linear continuation through the true boundary."""
    inside = S > 0.5
    idx = -np.ones(S.shape, np.int64)
    ys, xs = np.nonzero(inside)
    n = len(ys)
    idx[ys, xs] = np.arange(n)
    si = S[ys, xs]
    rows, cols, vals = [], [], []
    diag = np.zeros(n)
    theta = {}
    for axis in ((0, 1), (1, 0)):
        h, nb = [], []
        for sgn in (-1, 1):
            ny, nx = ys + sgn * axis[0], xs + sgn * axis[1]
            j = idx[ny, nx]
            sj = S[ny, nx]
            t = np.where(j >= 0, 1.0, np.clip((si - 0.5) / np.maximum(si - sj, 1e-6), 0.05, 1.0))
            h.append(t)
            nb.append(j)
            theta[(axis, sgn)] = (t, j, ny, nx)
        hl, hr = h
        for t, j in zip(h, nb):
            c = 2.0 / (t * (hl + hr))
            diag += c
            ok = j >= 0
            rows.append(np.arange(n)[ok])
            cols.append(j[ok])
            vals.append(-c[ok])
    rows.append(np.arange(n))
    cols.append(np.arange(n))
    vals.append(diag)
    A = sparse.csr_matrix((np.concatenate(vals), (np.concatenate(rows), np.concatenate(cols))), shape=(n, n))
    u = spsolve(A, np.ones(n))
    F = np.zeros(S.shape)
    F[ys, xs] = u
    # Outside: first ring continues each inside value linearly through the boundary point.
    acc = np.zeros(S.shape)
    cnt = np.zeros(S.shape)
    slopes = []
    for (axis, sgn), (t, j, ny, nx) in theta.items():
        b = j < 0
        val = u[b] * (1 - 1 / t[b])
        np.add.at(acc, (ny[b], nx[b]), val)
        np.add.at(cnt, (ny[b], nx[b]), 1)
        slopes.append(u[b] / t[b])
    ring = cnt > 0
    F[ring] = acc[ring] / cnt[ring]
    slope = np.median(np.concatenate(slopes)) if slopes else 1.0
    far = ~inside & ~ring
    d_out = ndimage.distance_transform_edt(~inside)
    F[far] = -d_out[far] * slope
    return F


def field(S_hi):
    """Inflation field F on the GRID (with padding), |z| = 2·DEPTH·sqrt(F), plus the
    surface slope at picture size (for the front texture)."""
    pad = 24
    S = cv2.resize(S_hi.astype(np.float32), (GRID, GRID), interpolation=cv2.INTER_AREA)
    S = np.pad(S, pad)
    F = poisson_subpixel(S)
    m = S > 0.5
    half = 2 * DEPTH * np.sqrt(np.maximum(F, 0))     # half-thickness, sphere when DEPTH = 1
    gy, gx = np.gradient(half)
    slope = np.hypot(gx, gy)[pad:-pad, pad:-pad]
    slope[~m[pad:-pad, pad:-pad]] = 99
    h, w = S_hi.shape
    slope_hi = cv2.resize(slope.astype(np.float32), (w, h), interpolation=cv2.INTER_LINEAR)
    return m, half, pad, slope_hi, F


def build_mesh(m, half, pad, F):
    # Implicit surface  F(x, y) = (z / 2·DEPTH)^2, i.e. |z| = half(x, y). F is smooth up to
    # the silhouette and continues below zero outside it, so marching cubes gives an even
    # side wall that closes smoothly (half itself has a square-root spike at the edge).
    field2 = F
    zmax = int(np.ceil(half.max())) + 3
    zs = np.arange(-zmax, zmax + 1, dtype=np.float32)
    vol = field2.astype(np.float32)[:, :, None] - (zs / (2 * DEPTH))[None, None, :] ** 2
    verts, faces, _, _ = measure.marching_cubes(vol, 0.0)
    # verts are (row, col, zi): to x right, y up, z towards the viewer (in grid px)
    y = verts[:, 0] - pad
    x = verts[:, 1] - pad
    z = verts[:, 2] - zmax
    mesh = trimesh.Trimesh(np.c_[x, -y, z], faces[:, ::-1], process=True)
    trimesh.smoothing.filter_taubin(mesh, lamb=0.5, nu=-0.53, iterations=20)
    v, f = fast_simplification.simplify(mesh.vertices.astype(np.float32), mesh.faces.astype(np.int32),
                                        target_reduction=max(0.0, 1 - FACES / len(mesh.faces)))
    mesh = trimesh.Trimesh(v, f, process=True)
    trimesh.repair.fix_normals(mesh)
    return mesh, zmax


def field_normals(verts, F, pad):
    """Outward normals straight from the implicit surface F(x, y) - (z / 2·DEPTH)^2 = 0:
    smooth shading however the mesh happens to be tessellated."""
    Fr, Fc = np.gradient(F)
    rows = -verts[:, 1] + pad
    cols = verts[:, 0] + pad
    fr = ndimage.map_coordinates(Fr, [rows, cols], order=1, mode="nearest")
    fc = ndimage.map_coordinates(Fc, [rows, cols], order=1, mode="nearest")
    n = np.c_[-fc, fr, verts[:, 2] / (2 * DEPTH ** 2)]
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-12)


def split_and_uv(mesh, F, pad):
    """Front (z >= 0) and back halves get separate atlas halves; seam vertices are
    duplicated so neither half samples the other's texture."""
    out_v, out_f, out_n, out_uv = [], [], [], []
    base = 0
    for side, plane_normal in (("front", [0, 0, 1]), ("back", [0, 0, -1])):
        p = trimesh.intersections.slice_mesh_plane(mesh, plane_normal=plane_normal, plane_origin=[0, 0, 0])
        u = p.vertices[:, 0] / GRID
        v = 1 + p.vertices[:, 1] / GRID         # y is negative downwards from the top
        uu = u * 0.5 if side == "front" else 0.5 + u * 0.5
        out_v.append(p.vertices)
        out_f.append(p.faces + base)
        out_n.append(field_normals(p.vertices, F, pad))
        out_uv.append(np.c_[uu, v])
        base += len(p.vertices)
    return (np.concatenate(out_v), np.concatenate(out_f), np.concatenate(out_n), np.concatenate(out_uv))


def atlas(front, back):
    f = cv2.resize((front * 255).astype(np.uint8), (TEX, TEX), interpolation=cv2.INTER_AREA)
    b = cv2.resize((back * 255).astype(np.uint8), (TEX, TEX), interpolation=cv2.INTER_AREA)
    return np.concatenate([f, b], axis=1)


def normalize(verts):
    """Grid px -> metres; feet on y = 0, centred, largest side SIZE."""
    v = verts.copy()
    mn, mx = v.min(0), v.max(0)
    scale = SIZE / max(mx[0] - mn[0], mx[1] - mn[1])
    v[:, 0] -= (mn[0] + mx[0]) / 2
    v[:, 2] -= 0
    v[:, 1] -= mn[1]
    return v * scale


def write_usdz(path, verts, faces, normals, uvs, tex_rgb):
    from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdUtils, Vt
    work = path + ".work"
    os.makedirs(os.path.join(work, "0"), exist_ok=True)
    Image.fromarray(tex_rgb).save(os.path.join(work, "0", "paint.jpg"), quality=90, optimize=True)
    usdc = os.path.join(work, "Character.usdc")
    st = Usd.Stage.CreateNew(usdc)
    UsdGeom.SetStageUpAxis(st, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(st, 1.0)
    root = UsdGeom.Xform.Define(st, "/Character")
    st.SetDefaultPrim(root.GetPrim())
    mesh = UsdGeom.Mesh.Define(st, "/Character/Body")
    mesh.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(verts.astype(np.float32)))
    mesh.CreateFaceVertexCountsAttr(Vt.IntArray([3] * len(faces)))
    mesh.CreateFaceVertexIndicesAttr(Vt.IntArray(faces.astype(np.int32).ravel().tolist()))
    mesh.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(normals.astype(np.float32)))
    mesh.SetNormalsInterpolation(UsdGeom.Tokens.vertex)
    mesh.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
    mesh.CreateDoubleSidedAttr(False)
    lo, hi = verts.min(0), verts.max(0)
    mesh.CreateExtentAttr(Vt.Vec3fArray([Gf.Vec3f(*lo.tolist()), Gf.Vec3f(*hi.tolist())]))
    pv = UsdGeom.PrimvarsAPI(mesh).CreatePrimvar("st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.vertex)
    pv.Set(Vt.Vec2fArray.FromNumpy(uvs.astype(np.float32)))
    mat = UsdShade.Material.Define(st, "/Character/Paint")
    surf = UsdShade.Shader.Define(st, "/Character/Paint/Surface")
    surf.CreateIdAttr("UsdPreviewSurface")
    surf.CreateInput("metallic", Sdf.ValueTypeNames.Float).Set(0.0)
    surf.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(0.78)
    reader = UsdShade.Shader.Define(st, "/Character/Paint/UV")
    reader.CreateIdAttr("UsdPrimvarReader_float2")
    reader.CreateInput("varname", Sdf.ValueTypeNames.String).Set("st")
    reader.CreateOutput("result", Sdf.ValueTypeNames.Float2)
    texs = UsdShade.Shader.Define(st, "/Character/Paint/Color")
    texs.CreateIdAttr("UsdUVTexture")
    texs.CreateInput("file", Sdf.ValueTypeNames.Asset).Set("0/paint.jpg")
    texs.CreateInput("sourceColorSpace", Sdf.ValueTypeNames.Token).Set("sRGB")
    texs.CreateInput("wrapS", Sdf.ValueTypeNames.Token).Set("clamp")
    texs.CreateInput("wrapT", Sdf.ValueTypeNames.Token).Set("clamp")
    texs.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(reader.ConnectableAPI(), "result")
    texs.CreateOutput("rgb", Sdf.ValueTypeNames.Float3)
    surf.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).ConnectToSource(texs.ConnectableAPI(), "rgb")
    surf.CreateOutput("surface", Sdf.ValueTypeNames.Token)
    mat.CreateSurfaceOutput().ConnectToSource(surf.ConnectableAPI(), "surface")
    UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(mat)
    st.GetRootLayer().Save()
    if os.path.exists(path):
        os.remove(path)
    cwd = os.getcwd()
    os.chdir(work)
    try:
        ok = UsdUtils.CreateNewARKitUsdzPackage(Sdf.AssetPath("Character.usdc"), os.path.abspath(os.path.join(cwd, path)) if not os.path.isabs(path) else path)
    finally:
        os.chdir(cwd)
    assert ok, "usdz packaging failed"
    for r, _, fs in os.walk(work, topdown=False):
        for f in fs:
            os.remove(os.path.join(r, f))
        os.rmdir(r)


def write_glb(path, verts, faces, normals, uvs, tex_rgb):
    mat = trimesh.visual.material.PBRMaterial(baseColorTexture=Image.fromarray(tex_rgb), metallicFactor=0.0, roughnessFactor=0.78)
    m = trimesh.Trimesh(verts, faces, vertex_normals=normals, visual=trimesh.visual.TextureVisuals(uv=uvs, material=mat), process=False)
    m.export(path)


def rebuild(cid, out_dir):
    rgb, alpha = load(cid)
    mask, soft = clean_mask(alpha)
    m, half, pad, slope, F = field(soft)
    front, back = front_colors(rgb, mask, slope)
    mesh, _ = build_mesh(m, half, pad, F)
    verts, faces, normals, uvs = split_and_uv(mesh, F, pad)
    tex = atlas(front, back)
    v = normalize(verts)
    write_usdz(os.path.join(out_dir, f"m{cid:02d}.usdz"), v, faces, normals, uvs, tex)
    write_glb(os.path.join(out_dir, f"m{cid:02d}.glb"), v, faces, normals, uvs, tex)
    if os.environ.get("PLAIN_GLB"):  # geometry check: same mesh, uniform grey texture
        write_glb(os.path.join(out_dir, f"p{cid:02d}.glb"), v, faces, normals, uvs, np.full_like(tex, 200))
    return len(faces)


if __name__ == "__main__":
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    ids = [int(a) for a in sys.argv[2:]] or [9] + list(range(11, 37))
    for cid in ids:
        n = rebuild(cid, out)
        print(f"m{cid:02d}: {n} triangles")
