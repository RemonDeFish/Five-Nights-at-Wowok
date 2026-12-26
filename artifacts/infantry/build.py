"""Build the Night 5 Rusdi soldier model with Blender 5.2 in background mode.

Generates:
  - artifacts/infantry/rusdi_soldier.blend  (full rigged & animated source .blend)
  - godot/assets/models/infantry.glb        (Godot-ready skinned GLB with PBR textures & 4 animations)

Run from the repo root:
  blender -b --factory-startup --python-exit-code 1 -P artifacts/infantry/build.py
"""
from __future__ import annotations

import json
import math
import struct
import zlib
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

ROOT = Path(__file__).resolve().parents[2]
ARTIFACT_DIR = ROOT / "artifacts" / "infantry"
BLEND_OUT = ARTIFACT_DIR / "rusdi_soldier.blend"
GLB_OUT = ROOT / "godot" / "assets" / "models" / "infantry.glb"
TEX_DIR = ARTIFACT_DIR / "textures"
TEX_DIR.mkdir(parents=True, exist_ok=True)


# ---------------------------------------------------------------------------
# Procedural Texture Atlas Generator (NumPy -> PNG -> packed Blender Image)
# ---------------------------------------------------------------------------

FONT_5X7 = {
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    " ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
}


def _hex(h: str) -> np.ndarray:
    return np.array([int(h[i : i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)


def _write_png_rgba(path: Path, arr: np.ndarray) -> None:
    """Write an (H, W, 4) float32 [0, 1] top-down RGBA array to a standard PNG file."""
    h, w, _ = arr.shape
    u8 = np.clip(np.round(arr * 255.0), 0, 255).astype(np.uint8)
    # Prepend filter byte 0 to every scanline
    rows = np.concatenate([np.zeros((h, 1), dtype=np.uint8), u8.reshape(h, w * 4)], axis=1)
    compressed = zlib.compress(rows.tobytes(), level=6)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png_bytes = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    path.write_bytes(png_bytes)


def _save_np_image(name: str, arr: np.ndarray, is_data: bool = False) -> bpy.types.Image:
    """Write an (H, W, 4) float32 array in [0, 1] as PNG, load into Blender, and pack."""
    out_path = TEX_DIR / f"{name}.png"
    _write_png_rgba(out_path, arr)
    img = bpy.data.images.load(str(out_path), check_existing=False)
    img.name = name
    img.colorspace_settings.name = "Non-Color" if is_data else "sRGB"
    img.pack()
    return img


def _draw_rect(buf: np.ndarray, x0: int, y0: int, x1: int, y1: int, col: np.ndarray) -> None:
    h, w, _ = buf.shape
    x0, x1 = max(0, x0), min(w, x1)
    y0, y1 = max(0, y0), min(h, y1)
    if x1 > x0 and y1 > y0:
        buf[y0:y1, x0:x1, :3] = col
        buf[y0:y1, x0:x1, 3] = 1.0


def _draw_ellipse(
    buf: np.ndarray, cx: float, cy: float, rx: float, ry: float, col: np.ndarray, soft: float = 0.0
) -> None:
    h, w, _ = buf.shape
    x0 = max(0, int(cx - rx - 4))
    x1 = min(w, int(cx + rx + 5))
    y0 = max(0, int(cy - ry - 4))
    y1 = min(h, int(cy + ry + 5))
    if x1 <= x0 or y1 <= y0:
        return
    yy, xx = np.mgrid[y0:y1, x0:x1]
    d = ((xx - cx) / max(rx, 1e-4)) ** 2 + ((yy - cy) / max(ry, 1e-4)) ** 2
    if soft <= 0.0:
        mask = d <= 1.0
        buf[y0:y1, x0:x1, :3][mask] = col
    else:
        alpha = np.clip((1.0 - np.sqrt(d)) / soft, 0.0, 1.0)[..., None]
        buf[y0:y1, x0:x1, :3] = buf[y0:y1, x0:x1, :3] * (1.0 - alpha) + col * alpha


def _draw_text(buf: np.ndarray, text: str, x: int, y: int, scale: int, col: np.ndarray) -> None:
    cursor = x
    for ch in text:
        glyph = FONT_5X7.get(ch, FONT_5X7[" "])
        for ry, row in enumerate(glyph):
            for rx, bit in enumerate(row):
                if bit == "1":
                    _draw_rect(
                        buf,
                        cursor + rx * scale,
                        y + ry * scale,
                        cursor + (rx + 1) * scale,
                        y + (ry + 1) * scale,
                        col,
                    )
        cursor += 6 * scale


def _load_ref_rgba() -> np.ndarray | None:
    """Load rusdi_ref.jpg as top-down (H, W, 4) float32 sRGB array in [0, 1]."""
    ref_path = TEX_DIR / "rusdi_ref.jpg"
    if not ref_path.exists():
        return None
    img = bpy.data.images.load(str(ref_path), check_existing=False)
    w, h = img.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    bpy.data.images.remove(img)
    # Blender stores bottom-to-top; flip to top-down
    return np.flipud(buf.reshape((h, w, 4))).copy()


def _sample_bilinear(src: np.ndarray, x_coords: np.ndarray, y_coords: np.ndarray) -> np.ndarray:
    """Bilinearly sample (H, W, C) image at float pixel coordinates (x_coords, y_coords)."""
    sh, sw, _ = src.shape
    x0 = np.clip(np.floor(x_coords).astype(np.int32), 0, sw - 1)
    y0 = np.clip(np.floor(y_coords).astype(np.int32), 0, sh - 1)
    x1 = np.clip(x0 + 1, 0, sw - 1)
    y1 = np.clip(y0 + 1, 0, sh - 1)
    fx = (x_coords - x0)[..., None]
    fy = (y_coords - y0)[..., None]
    c00 = src[y0, x0]
    c10 = src[y0, x1]
    c01 = src[y1, x0]
    c11 = src[y1, x1]
    return (c00 * (1 - fx) + c10 * fx) * (1 - fy) + (c01 * (1 - fx) + c11 * fx) * fy


def generate_textures() -> dict[str, dict[str, bpy.types.Image]]:
    """Generate crisp PBR textures including Rusdi's real face blended onto the sculpted head UV."""
    textures: dict[str, dict[str, bpy.types.Image]] = {}
    ref = _load_ref_rgba()

    # 1) HEAD TEXTURE (512x512 cylindrical UV: u=0.5 is front face, y=0 top..512 bottom)
    H, W = 512, 512
    skin = np.zeros((H, W, 4), dtype=np.float32)
    # Sample average cheek skin color from reference photo if present
    if ref is not None:
        base_skin_col = ref[400:445, 312:342, :3].mean(axis=(0, 1))
    else:
        base_skin_col = _hex("8c6249")
    skin[:, :, :3] = base_skin_col
    skin[:, :, 3] = 1.0

    yy, xx = np.mgrid[0:H, 0:W]
    u_norm = xx / W  # 0.5 is center front face
    front_dist = np.abs(u_norm - 0.5)
    hair_col = _hex("1a1513")
    hair_line_y = 118 + 185 * np.clip((front_dist - 0.145) / 0.13, 0.0, 1.0)
    hair_mask = (yy < hair_line_y) | ((front_dist > 0.235) & (yy < 335))
    skin[:, :, :3][hair_mask] = hair_col

    if ref is not None:
        # Tight horizontal crop strictly inside cheeks/jaw, full vertical span for crisp eyes + lips + chin
        u_rel = (u_norm - 0.5) / 0.142  # -1..+1 across face width
        v_rel = (yy - 248.0) / 116.0    # -1 (visor/brows) .. +1 (chin bottom)
        src_x = 356.0 - u_rel * 48.0
        src_y = 424.0 + v_rel * 56.0
        sampled = _sample_bilinear(ref, src_x, src_y)
        # Smooth oval feather mask keeping eyes (v_rel ~ -0.55) 100% crisp and opaque
        oval_d = np.sqrt((u_rel / 0.92) ** 2 + (v_rel / 1.04) ** 2)
        alpha = np.clip((1.0 - oval_d) / 0.24, 0.0, 1.0)
        alpha = np.where(hair_mask, 0.0, alpha)[..., None]
        skin[:, :, :3] = skin[:, :, :3] * (1.0 - alpha) + sampled[:, :, :3] * alpha
        # Warm slightly to match uniform lighting & blend neck shadow cleanly
        skin[:, :, :3] = np.clip(skin[:, :, :3] * np.array([1.0, 0.95, 0.90]), 0.0, 1.0)
        _draw_ellipse(skin, 256, 405, 92, 38, base_skin_col * 0.74, soft=0.65)
    else:
        _draw_ellipse(skin, 256, 225, 78, 95, _hex("986d52"), soft=0.55)
        for sx in (-1, 1):
            bx = 256 + sx * 36
            _draw_ellipse(skin, bx, 212, 23, 5.5, _hex("1b1412"), soft=0.35)
            _draw_ellipse(skin, bx, 232, 14, 6.2, _hex("ece8e1"), soft=0.15)
            _draw_ellipse(skin, bx, 232, 6.2, 6.0, _hex("241712"), soft=0.15)
        _draw_ellipse(skin, 256, 314, 22, 5.5, _hex("6f4139"), soft=0.25)
        _draw_ellipse(skin, 256, 323, 21, 7.0, _hex("885249"), soft=0.25)

    # Skin roughness map (natural matte skin, slightly lower roughness on nose/lips, high on hair)
    skin_r = np.full((H, W, 4), 0.62, dtype=np.float32)
    skin_r[:, :, 3] = 1.0
    skin_r[:, :, :3][hair_mask] = 0.88
    _draw_ellipse(skin_r, 256, 255, 16, 28, np.array([0.46, 0.46, 0.46]), soft=0.5)
    _draw_ellipse(skin_r, 256, 312, 22, 9, np.array([0.40, 0.40, 0.40]), soft=0.4)

    textures["head"] = {
        "base": _save_np_image("T_Rusdi_Head_Base", skin, is_data=False),
        "rough": _save_np_image("T_Rusdi_Head_Rough", skin_r, is_data=True),
    }

    # 2) NAMETAG "RUSDI" TEXTURE (512x160 crisp black plate with white border & bold "RUSDI")
    nh, nw = 160, 512
    ntag = np.zeros((nh, nw, 4), dtype=np.float32)
    ntag[:, :, :3] = _hex("111214")
    ntag[:, :, 3] = 1.0
    # Crisp white outer border
    border = 10
    _draw_rect(ntag, 0, 0, nw, border, _hex("f2f2ef"))
    _draw_rect(ntag, 0, nh - border, nw, nh, _hex("f2f2ef"))
    _draw_rect(ntag, 0, 0, border, nh, _hex("f2f2ef"))
    _draw_rect(ntag, nw - border, 0, nw, nh, _hex("f2f2ef"))
    # Bold white "RUSDI" text centered
    _draw_text(ntag, "RUSDI", x=56, y=31, scale=14, col=_hex("f7f7f4"))
    textures["nametag"] = {
        "base": _save_np_image("T_Rusdi_Nametag_Base", ntag, is_data=False),
    }

    # 3) SLEEVE CHEVRON PATCH TEXTURE (256x384 red-bordered gold rank chevron shield, V pointing UP)
    ch, cw = 384, 256
    chev = np.zeros((ch, cw, 4), dtype=np.float32)
    chev[:, :, :3] = _hex("9e1c20")  # Crimson border/backing
    chev[:, :, 3] = 1.0
    yy, xx = np.mgrid[0:ch, 0:cw]
    u = (xx - cw * 0.5) / (cw * 0.45)
    v = yy / ch  # 0=top point, 1=bottom
    # Gold chevron bands (V-shaped pointing UP: lower y at center u=0, higher y at edges)
    v_peak = v - 0.48 * np.abs(u)
    band1 = (v_peak > 0.14) & (v_peak < 0.25)
    band2 = (v_peak > 0.29) & (v_peak < 0.40)
    band3 = (v_peak > 0.44) & (v_peak < 0.55)
    inner_border = (np.abs(u) < 0.86) & (v > 0.06) & (v < 0.94)
    chev[:, :, :3][inner_border & (band1 | band2 | band3)] = _hex("e5ba45")
    center_medallion = (np.abs(u) < 0.42) & (v_peak > 0.57) & (v < 0.86)
    chev[:, :, :3][center_medallion] = _hex("4d1014")
    _draw_ellipse(chev, cw * 0.5, ch * 0.74, 18, 22, _hex("e5ba45"), soft=0.1)
    textures["chevron"] = {
        "base": _save_np_image("T_Rusdi_Chevron_Base", chev, is_data=False),
    }

    # 4) CAP CREST EMBLEM TEXTURE (256x256 maroon shield with gold trim & insignia)
    eh, ew = 256, 256
    crest = np.zeros((eh, ew, 4), dtype=np.float32)
    crest[:, :, :3] = _hex("68181c")
    crest[:, :, 3] = 1.0
    # Gold border
    _draw_rect(crest, 10, 10, ew - 10, 24, _hex("e8be48"))
    _draw_rect(crest, 10, eh - 24, ew - 10, eh - 10, _hex("e8be48"))
    _draw_rect(crest, 10, 10, 24, eh - 10, _hex("e8be48"))
    _draw_rect(crest, ew - 24, 10, ew - 10, eh - 10, _hex("e8be48"))
    # Stylized gold wreath + anchor/shield centerpiece
    _draw_ellipse(crest, 128, 134, 72, 78, _hex("e8be48"), soft=0.05)
    _draw_ellipse(crest, 128, 128, 52, 58, _hex("68181c"), soft=0.05)
    _draw_rect(crest, 118, 54, 138, 198, _hex("f2d06b"))
    _draw_rect(crest, 86, 98, 170, 118, _hex("f2d06b"))
    _draw_ellipse(crest, 128, 72, 24, 18, _hex("f2d06b"), soft=0.05)
    textures["crest"] = {
        "base": _save_np_image("T_Rusdi_Crest_Base", crest, is_data=False),
    }

    # 5) ID CARD TEXTURE (256x384 blue header + light card body + ship/photo graphic)
    ih, iw = 384, 256
    card = np.zeros((ih, iw, 4), dtype=np.float32)
    card[:, :, :3] = _hex("dce3ec")
    card[:, :, 3] = 1.0
    _draw_rect(card, 0, 0, iw, 105, _hex("1b438f"))       # Royal blue header
    _draw_ellipse(card, 128, 52, 28, 28, _hex("d8b84c"))   # Header emblem
    _draw_rect(card, 22, 128, iw - 22, 275, _hex("8ca7c4"))  # Photo/ship backdrop
    _draw_rect(card, 36, 215, iw - 36, 265, _hex("3b4654"))  # Dark ship hull silhouette
    _draw_rect(card, 72, 175, 168, 215, _hex("546272"))      # Superstructure
    _draw_rect(card, 24, 300, iw - 24, 320, _hex("1b438f"))  # Bottom text stripe
    _draw_rect(card, 48, 336, iw - 48, 352, _hex("4d5866"))
    textures["idcard"] = {
        "base": _save_np_image("T_Rusdi_IDCard_Base", card, is_data=False),
    }

    # 6) KHAKI FABRIC WEAVE TEXTURE (512x512 crisp clean cotton twill)
    fh, fw = 512, 512
    yy, xx = np.mgrid[0:fh, 0:fw]
    twill = 0.025 * np.sin((xx + yy) * 1.1) + 0.012 * np.cos((xx - yy) * 0.9)
    khaki_base = _hex("b59d7f")
    fab = np.zeros((fh, fw, 4), dtype=np.float32)
    fab[:, :, :3] = np.clip(khaki_base[None, None, :] + twill[..., None], 0.0, 1.0)
    fab[:, :, 3] = 1.0
    textures["khaki"] = {
        "base": _save_np_image("T_Rusdi_Khaki_Base", fab, is_data=False),
    }

    # 7) DARK BROWN TROUSERS FABRIC (512x512)
    trouser_base = _hex("4a3a2e")
    t_fab = np.zeros((fh, fw, 4), dtype=np.float32)
    t_fab[:, :, :3] = np.clip(trouser_base[None, None, :] + twill[..., None] * 0.7, 0.0, 1.0)
    t_fab[:, :, 3] = 1.0
    textures["trousers"] = {
        "base": _save_np_image("T_Rusdi_Trousers_Base", t_fab, is_data=False),
    }

    return textures


# ---------------------------------------------------------------------------
# Material Factory (Principled BSDF, glTF-compliant)
# ---------------------------------------------------------------------------

def make_material(
    name: str,
    color_hex: str = "ffffff",
    roughness: float = 0.65,
    metallic: float = 0.0,
    base_img: bpy.types.Image | None = None,
    rough_img: bpy.types.Image | None = None,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name)
    c = _hex(color_hex)
    lin = [float((v / 12.92) if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4) for v in c]
    mat.diffuse_color = (lin[0], lin[1], lin[2], 1.0)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if base_img is not None:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = base_img
        tex.location = (-360, 260)
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = (lin[0], lin[1], lin[2], 1.0)
    if rough_img is not None:
        rtex = nt.nodes.new("ShaderNodeTexImage")
        rtex.image = rough_img
        rtex.location = (-360, -20)
        nt.links.new(rtex.outputs["Color"], bsdf.inputs["Roughness"])
    return mat


# ---------------------------------------------------------------------------
# Mesh Building Helpers (Clean Quad/Tri Lofting + Explicit UVs + Smooth Shading)
# ---------------------------------------------------------------------------

class MeshBuilder:
    """Accumulates cleanly UV-mapped, watertight sub-meshes with per-face materials and skin weights."""

    def __init__(self, name: str, materials: list[bpy.types.Material]):
        self.name = name
        self.materials = materials
        self.bm = bmesh.new()
        self.uv_layer = self.bm.loops.layers.uv.new("UVMap")
        self.deform_layer = self.bm.verts.layers.deform.new()
        self.group_map: dict[str, int] = {}

    def _gid(self, bone_name: str) -> int:
        if bone_name not in self.group_map:
            self.group_map[bone_name] = len(self.group_map)
        return self.group_map[bone_name]

    def _assign_weights(self, v: bmesh.types.BMVert, weights: dict[str, float]) -> None:
        dvert = v[self.deform_layer]
        total = sum(weights.values())
        if total <= 1e-6:
            return
        for bname, w in weights.items():
            if w > 1e-4:
                dvert[self._gid(bname)] = w / total

    def add_loft(
        self,
        center: tuple[float, float, float],
        rings: list[tuple[float, float, float, float, dict[str, float]]],
        mat_idx: int,
        count: int = 8,
        rotation: Matrix | None = None,
        square: float = 1.0,
        uv_mode: str = "cyl",
        cap_bottom: bool = True,
        cap_top: bool = True,
        smooth: bool = False,
    ) -> list[bmesh.types.BMVert]:
        """Loft elliptical/super-elliptical rings.
        Each ring: (z, rx, ry, y_offset, bone_weights_dict).
        """
        cvec = Vector(center)
        ring_verts: list[list[bmesh.types.BMVert]] = []
        created: list[bmesh.types.BMVert] = []

        for r_idx, (z, rx, ry, y_off, weights) in enumerate(rings):
            rv = []
            for i in range(count):
                # Angle starts at -Y (back) so u=0.5 is +Y (front face)!
                a = -math.pi * 0.5 + (i / count) * math.tau
                u = math.cos(a)
                v = math.sin(a)
                if square < 0.999:
                    u = math.copysign(abs(u) ** square, u)
                    v = math.copysign(abs(v) ** square, v)
                p = Vector((u * rx, v * ry + y_off, z))
                if rotation is not None:
                    p = rotation @ p
                vert = self.bm.verts.new(p + cvec)
                self._assign_weights(vert, weights)
                rv.append(vert)
                created.append(vert)
            ring_verts.append(rv)

        n_rings = len(rings)
        for k in range(n_rings - 1):
            v0 = k / max(n_rings - 1, 1)
            v1 = (k + 1) / max(n_rings - 1, 1)
            for i in range(count):
                j = (i + 1) % count
                verts = (ring_verts[k][i], ring_verts[k][j], ring_verts[k + 1][j], ring_verts[k + 1][i])
                try:
                    f = self.bm.faces.new(verts)
                except ValueError:
                    continue
                f.material_index = mat_idx
                f.smooth = smooth
                u0 = i / count
                u1 = (i + 1) / count
                uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
                for loop, uv in zip(f.loops, uvs):
                    loop[self.uv_layer].uv = uv

        # Pole-capped ends (clean watertight fans with non-zero radial disk UVs)
        if cap_bottom and n_rings > 0:
            z, _, _, y_off, weights = rings[0]
            p = Vector((0.0, y_off, z))
            if rotation is not None:
                p = rotation @ p
            center_v = self.bm.verts.new(p + cvec)
            self._assign_weights(center_v, weights)
            for i in range(count):
                j = (i + 1) % count
                try:
                    f = self.bm.faces.new((ring_verts[0][j], ring_verts[0][i], center_v))
                    f.material_index = mat_idx
                    f.smooth = smooth
                    ai = (i / count) * math.tau
                    aj = (j / count) * math.tau
                    uvs = [
                        (0.5 + 0.03 * math.cos(aj), 0.05 + 0.03 * math.sin(aj)),
                        (0.5 + 0.03 * math.cos(ai), 0.05 + 0.03 * math.sin(ai)),
                        (0.5, 0.05),
                    ]
                    for loop, uv in zip(f.loops, uvs):
                        loop[self.uv_layer].uv = uv
                except ValueError:
                    pass

        if cap_top and n_rings > 0:
            z, _, _, y_off, weights = rings[-1]
            p = Vector((0.0, y_off, z))
            if rotation is not None:
                p = rotation @ p
            center_v = self.bm.verts.new(p + cvec)
            self._assign_weights(center_v, weights)
            for i in range(count):
                j = (i + 1) % count
                try:
                    f = self.bm.faces.new((ring_verts[-1][i], ring_verts[-1][j], center_v))
                    f.material_index = mat_idx
                    f.smooth = smooth
                    ai = (i / count) * math.tau
                    aj = (j / count) * math.tau
                    uvs = [
                        (0.5 + 0.03 * math.cos(ai), 0.95 + 0.03 * math.sin(ai)),
                        (0.5 + 0.03 * math.cos(aj), 0.95 + 0.03 * math.sin(aj)),
                        (0.5, 0.95),
                    ]
                    for loop, uv in zip(f.loops, uvs):
                        loop[self.uv_layer].uv = uv
                except ValueError:
                    pass

        return created

    def add_box(
        self,
        center: tuple[float, float, float],
        dims: tuple[float, float, float],
        mat_idx: int,
        weights: dict[str, float],
        rot_euler: tuple[float, float, float] = (0.0, 0.0, 0.0),
        front_uv_full: bool = False,
    ) -> None:
        """Add a clean beveled-style box with explicit planar UVs (front_uv_full maps +Y face to 0..1)."""
        hx, hy, hz = dims[0] * 0.5, dims[1] * 0.5, dims[2] * 0.5
        rot = Euler(rot_euler, "XYZ").to_matrix()
        c = Vector(center)
        corners = [
            Vector((-hx, -hy, -hz)),
            Vector((+hx, -hy, -hz)),
            Vector((+hx, +hy, -hz)),
            Vector((-hx, +hy, -hz)),
            Vector((-hx, -hy, +hz)),
            Vector((+hx, -hy, +hz)),
            Vector((+hx, +hy, +hz)),
            Vector((-hx, +hy, +hz)),
        ]
        bverts = []
        for p in corners:
            v = self.bm.verts.new((rot @ p) + c)
            self._assign_weights(v, weights)
            bverts.append(v)

        # Outward-wound faces; index 2 is the +Y (front) face.
        # Note: PNG row 0 (top) maps to UV v=1 in Blender, so (3,7,6,2) maps bottom-to-top cleanly!
        face_defs = [
            ((0, 3, 2, 1), [(0, 0), (0, 1), (1, 1), (1, 0)]),  # -Z bottom
            ((4, 5, 6, 7), [(0, 0), (1, 0), (1, 1), (0, 1)]),  # +Z top
            ((3, 7, 6, 2), [(1, 0), (1, 1), (0, 1), (0, 0)]),  # +Y front (z_bottom->v=0, z_top->v=1)
            ((0, 1, 5, 4), [(0, 0), (1, 0), (1, 1), (0, 1)]),  # -Y back
            ((0, 4, 7, 3), [(0, 0), (0, 1), (1, 1), (1, 0)]),  # -X left
            ((1, 2, 6, 5), [(0, 0), (1, 0), (1, 1), (0, 1)]),  # +X right
        ]
        for idx, (fidx, uvs) in enumerate(face_defs):
            f = self.bm.faces.new(tuple(bverts[i] for i in fidx))
            f.material_index = mat_idx
            f.smooth = False
            for loop, uv in zip(f.loops, uvs):
                if front_uv_full and idx == 2:
                    loop[self.uv_layer].uv = uv
                elif front_uv_full:
                    # Small non-zero quad UV in border region so no zero-area UV faces occur
                    loop[self.uv_layer].uv = (0.01 + uv[0] * 0.04, 0.01 + uv[1] * 0.04)
                else:
                    loop[self.uv_layer].uv = uv

    def add_tube(
        self,
        a: tuple[float, float, float],
        b: tuple[float, float, float],
        r_start: float,
        r_end: float,
        mat_idx: int,
        w_start: dict[str, float],
        w_end: dict[str, float],
        count: int = 8,
        segments: int = 3,
        smooth: bool = False,
    ) -> None:
        va, vb = Vector(a), Vector(b)
        d = vb - va
        length = d.length
        if length < 1e-5:
            return
        rot = d.to_track_quat("Z", "Y").to_matrix()
        rings = []
        for s in range(segments + 1):
            t = s / segments
            r = r_start * (1.0 - t) + r_end * t
            w: dict[str, float] = {}
            for k, val in w_start.items():
                w[k] = w.get(k, 0.0) + val * (1.0 - t)
            for k, val in w_end.items():
                w[k] = w.get(k, 0.0) + val * t
            rings.append((t * length, r, r, 0.0, w))
        self.add_loft(a, rings, mat_idx, count=count, rotation=rot, smooth=smooth)

    def finalize(self) -> bpy.types.Object:
        bmesh.ops.remove_doubles(self.bm, verts=self.bm.verts, dist=1e-4)
        bmesh.ops.recalc_face_normals(self.bm, faces=self.bm.faces)
        mesh = bpy.data.meshes.new(self.name)
        obj = bpy.data.objects.new(self.name, mesh)
        bpy.context.collection.objects.link(obj)
        # Create vertex groups BEFORE transferring deform layer so validate() sees valid indices
        ordered = sorted(self.group_map.items(), key=lambda kv: kv[1])
        for bname, _ in ordered:
            obj.vertex_groups.new(name=bname)
        self.bm.to_mesh(mesh)
        self.bm.free()
        for mat in self.materials:
            mesh.materials.append(mat)
        mesh.update()
        assert not mesh.validate(verbose=True), f"Mesh {self.name} failed validation"
        return obj


# ---------------------------------------------------------------------------
# Sculpted Head Builder (Anatomical Facial Forms + Procedural Sculpt Polish)
# ---------------------------------------------------------------------------

def build_sculpted_head(
    mb: MeshBuilder,
    mat_head: int,
    mat_skin_solid: int,
    mat_cap_brown: int,
    mat_cap_visor: int,
    mat_gold: int,
    mat_crest: int,
    mat_red: int,
) -> None:
    """Build an anatomically proportioned sculpted 3D head + peaked cap (Topi Pet)."""
    w_head = {"Head": 1.0}
    w_neck = {"Neck": 0.7, "Head": 0.3}
    w_neck_base = {"Chest": 0.45, "Neck": 0.55}

    # 1) Neck + Head base loft (natural human neck length, cap visor right over brows!)
    rings = [
        (1.425, 0.068, 0.064, 0.005, w_neck_base),
        (1.460, 0.059, 0.058, 0.008, w_neck),
        (1.490, 0.058, 0.059, 0.010, w_neck),
        (1.512, 0.064, 0.070, 0.018, {"Neck": 0.25, "Head": 0.75}),
        (1.530, 0.072, 0.088, 0.024, w_head),  # Chin & jaw bottom (crisper jawline)
        (1.556, 0.082, 0.098, 0.022, w_head),  # Jawline / mouth level
        (1.588, 0.088, 0.102, 0.018, w_head),  # Cheeks / nose base
        (1.620, 0.091, 0.104, 0.014, w_head),  # Eye sockets / cheekbones
        (1.648, 0.091, 0.105, 0.012, w_head),  # Brow ridge
        (1.682, 0.089, 0.103, 0.008, w_head),  # Forehead
        (1.718, 0.080, 0.092, 0.004, w_head),  # Upper cranium
        (1.745, 0.056, 0.064, 0.002, w_head),  # Crown
    ]
    verts = mb.add_loft((0.0, 0.0, 0.0), rings, mat_head, count=20, cap_bottom=True, cap_top=True, smooth=True)

    # 2) Procedural anatomical sculpting on head vertices (nose, brow, lips, chin, cheeks, eye sockets)
    for v in verts:
        x, y, z = v.co.x, v.co.y, v.co.z
        if y < 0.015:
            continue
        brow = math.exp(-((z - 1.642) / 0.014) ** 2) * math.exp(-(x / 0.055) ** 2)
        y += 0.008 * brow
        for sx in (-1.0, 1.0):
            eye_d = ((x - sx * 0.031) / 0.018) ** 2 + ((z - 1.622) / 0.012) ** 2
            y -= 0.007 * math.exp(-eye_d)
        nose_x = math.exp(-(x / 0.014) ** 2)
        nose_z = math.exp(-((z - 1.596) / 0.020) ** 2)
        nose_tip = math.exp(-(x / 0.015) ** 2) * math.exp(-((z - 1.586) / 0.011) ** 2)
        y += 0.017 * nose_x * nose_z + 0.012 * nose_tip
        for sx in (-1.0, 1.0):
            cheek = math.exp(-((x - sx * 0.048) / 0.022) ** 2 - ((z - 1.596) / 0.018) ** 2)
            y += 0.006 * cheek
        upper_lip = math.exp(-(x / 0.022) ** 2) * math.exp(-((z - 1.564) / 0.006) ** 2)
        lower_lip = math.exp(-(x / 0.020) ** 2) * math.exp(-((z - 1.554) / 0.007) ** 2)
        y += 0.0085 * upper_lip + 0.008 * lower_lip
        chin = math.exp(-(x / 0.024) ** 2) * math.exp(-((z - 1.534) / 0.012) ** 2)
        y += 0.009 * chin
        v.co.y = y

    # 3) Sculpted Ears (aligned with eyes/nose)
    for sx in (-1.0, 1.0):
        ear_rot = Euler((0.0, sx * 0.14, -sx * 0.25), "XYZ").to_matrix()
        mb.add_loft(
            (sx * 0.088, 0.004, 1.608),
            [
                (-0.026, 0.007, 0.012, 0.0, w_head),
                (-0.010, 0.011, 0.017, 0.0, w_head),
                (0.010, 0.012, 0.018, 0.0, w_head),
                (0.027, 0.008, 0.013, 0.0, w_head),
            ],
            mat_skin_solid,
            count=10,
            rotation=ear_rot,
        )

    # 4) Peaked Cap (Topi Pet — sits cleanly right above Rusdi's eyes!)
    cap_tilt = Euler((-0.06, 0.0, 0.0), "XYZ").to_matrix()
    mb.add_loft(
        (0.0, 0.006, 1.658),
        [
            (0.000, 0.096, 0.110, 0.004, w_head),
            (0.036, 0.098, 0.112, 0.006, w_head),
            (0.075, 0.128, 0.136, 0.016, w_head),
            (0.118, 0.144, 0.148, 0.022, w_head),
            (0.148, 0.132, 0.136, 0.020, w_head),
            (0.160, 0.082, 0.086, 0.014, w_head),
        ],
        mat_cap_brown,
        count=12,
        rotation=cap_tilt,
        smooth=False,
    )
    visor_rot = Euler((0.26, 0.0, 0.0), "XYZ").to_matrix()
    mb.add_loft(
        (0.0, 0.086, 1.658),
        [
            (-0.006, 0.094, 0.068, 0.014, w_head),
            (0.000, 0.098, 0.072, 0.016, w_head),
            (0.006, 0.094, 0.066, 0.012, w_head),
        ],
        mat_cap_visor,
        count=10,
        rotation=visor_rot,
        square=0.72,
        smooth=False,
    )
    mb.add_loft(
        (0.0, 0.008, 1.669),
        [
            (0.000, 0.104, 0.119, 0.007, w_head),
            (0.017, 0.104, 0.119, 0.007, w_head),
        ],
        mat_gold,
        count=12,
        rotation=cap_tilt,
        smooth=False,
    )
    for sx in (-1.0, 1.0):
        mb.add_box((sx * 0.105, 0.026, 1.677), (0.012, 0.014, 0.014), mat_gold, w_head)

    mb.add_box(
        (0.0, 0.163, 1.754),
        (0.068, 0.016, 0.070),
        mat_crest,
        w_head,
        rot_euler=(-0.22, 0.0, 0.0),
        front_uv_full=True,
    )


# ---------------------------------------------------------------------------
# Full Body, Uniform, Insignia, & Service Pistol Builder
# ---------------------------------------------------------------------------

def build_soldier_mesh(mats: dict[str, bpy.types.Material]) -> bpy.types.Object:
    mat_list = list(mats.values())
    idx = {k: i for i, k in enumerate(mats.keys())}
    mb = MeshBuilder("SK_Rusdi_Infantry", mat_list)

    # --- 1) SCULPTED HEAD & PEAKED CAP ---
    build_sculpted_head(
        mb,
        mat_head=idx["head"],
        mat_skin_solid=idx["skin"],
        mat_cap_brown=idx["cap_brown"],
        mat_cap_visor=idx["visor"],
        mat_gold=idx["gold"],
        mat_crest=idx["crest"],
        mat_red=idx["red"],
    )

    # --- 2) TORSO / KHAKI SHORT-SLEEVE DUTY SHIRT (crisp Poly Pizza low-poly V-taper) ---
    torso_rings = [
        (0.905, 0.164, 0.110, 0.000, {"Hips": 0.90, "Spine": 0.10}),
        (0.985, 0.160, 0.108, 0.002, {"Hips": 0.45, "Spine": 0.55}),
        (1.070, 0.168, 0.114, 0.005, {"Spine": 0.80, "Chest": 0.20}),
        (1.180, 0.192, 0.124, 0.008, {"Spine": 0.25, "Chest": 0.75}),
        (1.295, 0.212, 0.128, 0.008, {"Chest": 1.0}),
        (1.385, 0.222, 0.114, 0.004, {"Chest": 1.0}),
        (1.440, 0.142, 0.090, 0.004, {"Chest": 0.75, "Neck": 0.25}),
    ]
    mb.add_loft((0.0, 0.0, 0.0), torso_rings, idx["khaki"], count=10, square=0.72, smooth=False)

    # Open pointed shirt collar (left & right wings wrapping neck cleanly)
    w_chest = {"Chest": 1.0}
    w_collar = {"Chest": 0.85, "Neck": 0.15}
    mb.add_loft(
        (0.0, 0.004, 1.430),
        [
            (0.000, 0.088, 0.082, 0.004, w_collar),
            (0.036, 0.082, 0.078, 0.002, w_collar),
        ],
        idx["khaki"],
        count=16,
    )
    for sx in (-1.0, 1.0):
        # Collar lapel points
        mb.add_box(
            (sx * 0.056, 0.076, 1.425),
            (0.058, 0.016, 0.044),
            idx["khaki"],
            w_collar,
            rot_euler=(0.24, sx * 0.22, -sx * 0.48),
        )
        # Small gold collar pin on each lapel
        mb.add_box(
            (sx * 0.060, 0.085, 1.422),
            (0.014, 0.008, 0.014),
            idx["gold"],
            w_collar,
            rot_euler=(0.24, sx * 0.22, -sx * 0.48),
        )

    # Center button placket + buttons (cleanly offset along +Y, no coplanar overlap)
    mb.add_box((0.0, 0.128, 1.185), (0.028, 0.012, 0.410), idx["khaki"], w_chest)
    for bz in (1.36, 1.29, 1.21, 1.13, 1.05):
        mb.add_box((0.0, 0.137, bz), (0.011, 0.006, 0.011), idx["khaki_dark"], w_chest)

    # Two buttoned chest pockets (cleanly staggered depths: pocket 0.128, flap 0.136, button 0.143)
    for sx in (-1.0, 1.0):
        mb.add_box((sx * 0.092, 0.128, 1.212), (0.102, 0.014, 0.114), idx["khaki"], w_chest)
        mb.add_box((sx * 0.092, 0.136, 1.262), (0.106, 0.012, 0.032), idx["khaki_dark"], w_chest)
        mb.add_box((sx * 0.092, 0.143, 1.254), (0.010, 0.008, 0.010), idx["khaki"], w_chest)

    # Shoulder boards (epaulettes: overlap 3mm into base so not floating, outer faces >= 4mm apart so no z-fighting)
    for sx in (-1.0, 1.0):
        ep_rot = (0.04, sx * 0.20, 0.0)
        mb.add_box((sx * 0.148, 0.006, 1.422), (0.112, 0.048, 0.016), idx["red"], w_chest, rot_euler=ep_rot)
        mb.add_box((sx * 0.148, 0.006, 1.428), (0.098, 0.032, 0.014), idx["cap_brown"], w_chest, rot_euler=ep_rot)
        mb.add_box((sx * 0.165, 0.006, 1.434), (0.030, 0.024, 0.012), idx["gold"], w_chest, rot_euler=ep_rot)

    # RIGHT CHEST (+X is character's right, matching photo viewer's left!):
    # Black "RUSDI" nametag right above right pocket (embedded 4mm into chest, proud 6mm)
    mb.add_box(
        (0.094, 0.132, 1.306),
        (0.092, 0.016, 0.029),
        idx["nametag"],
        w_chest,
        front_uv_full=True,
    )
    # Small gold star pin on right pocket
    mb.add_box((0.072, 0.138, 1.242), (0.018, 0.014, 0.018), idx["gold"], w_chest)

    # LEFT CHEST (-X is character's left, matching photo viewer's right!):
    # Gold qualification bar above left pocket (embedded cleanly into chest)
    mb.add_box((-0.092, 0.132, 1.322), (0.054, 0.016, 0.014), idx["gold"], w_chest)
    mb.add_box((-0.092, 0.133, 1.334), (0.022, 0.016, 0.016), idx["gold"], w_chest)
    # Two medals on left pocket flap (gold + bronze/red)
    mb.add_box((-0.072, 0.139, 1.250), (0.026, 0.014, 0.032), idx["gold"], w_chest)
    mb.add_box((-0.112, 0.139, 1.246), (0.024, 0.014, 0.032), idx["bronze"], w_chest)
    # Circular gold badge below left pocket
    mb.add_box((-0.092, 0.131, 1.148), (0.028, 0.014, 0.028), idx["gold"], w_chest)

    # BLUE LANYARD & ID CARD (tucked neatly under shirt collar, curving down chest to clip)
    for sx in (-1.0, 1.0):
        mb.add_tube(
            (sx * 0.052, 0.062, 1.438),
            (sx * 0.036, 0.136, 1.320),
            0.007,
            0.007,
            idx["lanyard"],
            {"Chest": 0.9, "Neck": 0.1},
            {"Chest": 1.0},
            count=8,
            segments=2,
        )
        mb.add_tube(
            (sx * 0.036, 0.136, 1.320),
            (sx * 0.008, 0.145, 1.146),
            0.007,
            0.007,
            idx["lanyard"],
            {"Chest": 1.0},
            {"Chest": 0.7, "Spine": 0.3},
            count=8,
            segments=3,
        )
    # Silver lanyard clip (connecting lanyard ends into ID card top)
    mb.add_box((0.0, 0.144, 1.132), (0.014, 0.014, 0.034), idx["steel"], {"Chest": 0.5, "Spine": 0.5})
    # Hanging rectangular ID badge
    mb.add_box(
        (0.0, 0.142, 1.072),
        (0.058, 0.012, 0.092),
        idx["idcard"],
        {"Spine": 0.8, "Chest": 0.2},
        front_uv_full=True,
    )

    # BLACK LEATHER BELT & GOLD BRASS BUCKLE (offset >= 4mm proud of waist)
    w_belt = {"Hips": 0.85, "Spine": 0.15}
    mb.add_loft(
        (0.0, 0.0, 0.0),
        [
            (0.922, 0.178, 0.123, 0.002, w_belt),
            (0.976, 0.178, 0.123, 0.002, w_belt),
        ],
        idx["leather"],
        count=20,
        square=0.78,
    )
    mb.add_box((0.0, 0.132, 0.949), (0.068, 0.014, 0.056), idx["gold"], w_belt)

    # --- 3) ARMS (SHORT KHAKI SLEEVES + PROMINENT CHEVRONS + EXPOSED FOREARMS + HANDS) ---
    # Rest pose: relaxed A-pose (arms slightly angled down/out) so skeletal deformation is clean.
    for sx, side in [(-1.0, "L"), (1.0, "R")]:
        b_up = f"UpperArm.{side}"
        b_fo = f"Forearm.{side}"
        b_ha = f"Hand.{side}"

        shoulder = Vector((sx * 0.205, 0.002, 1.375))
        sleeve_end = Vector((sx * 0.236, 0.008, 1.215))
        elbow = Vector((sx * 0.250, 0.008, 1.115))
        wrist = Vector((sx * 0.255, 0.042, 0.875))

        # Rounded deltoid shoulder cap blending smoothly into torso
        mb.add_loft(
            (sx * 0.195, 0.002, 1.375),
            [
                (-0.045, 0.058, 0.062, 0.0, {"Chest": 0.4, b_up: 0.6}),
                (0.000, 0.072, 0.074, 0.0, {"Chest": 0.5, b_up: 0.5}),
                (0.038, 0.058, 0.060, 0.0, {"Chest": 0.7, b_up: 0.3}),
                (0.055, 0.028, 0.030, 0.0, {"Chest": 0.85, b_up: 0.15}),
            ],
            idx["khaki"],
            count=14,
        )
        # Short khaki sleeve (shoulder -> mid-bicep)
        mb.add_tube(
            (sx * 0.195, 0.002, 1.375),
            sleeve_end,
            0.070,
            0.068,
            idx["khaki"],
            {"Chest": 0.35, b_up: 0.65},
            {b_up: 1.0},
            count=14,
            segments=3,
        )
        # Sleeve cuff hem ring (clearly proud of sleeve radius by 5mm)
        mb.add_tube(
            sleeve_end + Vector((0, 0, 0.018)),
            sleeve_end - Vector((0, 0, 0.006)),
            0.074,
            0.074,
            idx["khaki_dark"],
            {b_up: 1.0},
            {b_up: 1.0},
            count=14,
            segments=1,
        )

        # Prominent Red/Gold Rank Chevron patch on outer sleeve (V pointing UP!)
        chev_pos = shoulder.lerp(sleeve_end, 0.56) + Vector((sx * 0.073, 0.0, 0.0))
        mb.add_box(
            tuple(chev_pos),
            (0.062, 0.012, 0.098),
            idx["chevron"],
            {b_up: 1.0},
            rot_euler=(0.0, sx * 0.12, -sx * math.pi * 0.5),
            front_uv_full=True,
        )

        # Exposed lower bicep (skin) -> elbow
        mb.add_tube(
            sleeve_end + Vector((0, 0, 0.012)),
            elbow,
            0.056,
            0.049,
            idx["skin"],
            {b_up: 1.0},
            {b_up: 0.55, b_fo: 0.45},
            count=14,
            segments=2,
        )
        # Exposed muscular forearm (skin) -> wrist (extends 15mm into hand for seamless bend)
        mb.add_tube(
            elbow,
            wrist + Vector((0.0, 0.004, -0.015)),
            0.048,
            0.036,
            idx["skin"],
            {b_up: 0.20, b_fo: 0.80},
            {b_fo: 0.65, b_ha: 0.35},
            count=14,
            segments=4,
        )
        # Hand (palm + curled fingers silhouette, overlapping wrist cleanly)
        hand_center = wrist + Vector((0.0, 0.012, -0.046))
        mb.add_box(tuple(hand_center), (0.042, 0.072, 0.092), idx["skin"], {b_ha: 1.0})
        # Thumb
        mb.add_box(
            tuple(hand_center + Vector((-sx * 0.022, 0.028, 0.012))),
            (0.022, 0.042, 0.026),
            idx["skin"],
            {b_ha: 1.0},
        )

    # --- 4) SERVICE PISTOL (PISTOL DINAS 1991) IN RIGHT HAND ---
    # Oriented in rest pose so when Hand.R + Forearm.R raise forward in Aim/Shoot,
    # the barrel points straight ahead along +Y (Godot -Z)!
    # In rest pose the arm hangs down (-Z), so the pistol grip sits inside the right palm
    # and the barrel points forward (+Y) and slightly down (-Z) matching natural grip ergonomics.
    w_hand_r = {"Hand.R": 1.0}
    grip_center = Vector((0.255, 0.056, 0.822))
    # Pistol grip (dark checkered grip panels)
    mb.add_box(tuple(grip_center), (0.030, 0.052, 0.105), idx["pistol_grip"], w_hand_r, rot_euler=(-0.18, 0.0, 0.0))
    # Pistol slide + receiver (gunmetal steel) pointing along +Y
    slide_center = grip_center + Vector((0.0, 0.068, 0.056))
    mb.add_box(tuple(slide_center), (0.032, 0.195, 0.036), idx["steel"], w_hand_r)
    # Lower frame + dust cover (cleanly below slide without coplanar overlap)
    mb.add_box(tuple(slide_center + Vector((0.0, 0.008, -0.028))), (0.026, 0.155, 0.016), idx["steel_dark"], w_hand_r)
    # Trigger guard
    mb.add_box(tuple(grip_center + Vector((0.0, 0.044, 0.014))), (0.014, 0.044, 0.026), idx["steel_dark"], w_hand_r)
    # Barrel muzzle tip
    mb.add_tube(
        tuple(slide_center + Vector((0.0, 0.092, 0.002))),
        tuple(slide_center + Vector((0.0, 0.114, 0.002))),
        0.009,
        0.009,
        idx["steel_dark"],
        w_hand_r,
        w_hand_r,
        count=10,
        segments=1,
    )
    # Front & rear iron sights (cleanly proud of slide top)
    mb.add_box(tuple(slide_center + Vector((0.0, 0.086, 0.024))), (0.008, 0.012, 0.009), idx["steel_dark"], w_hand_r)
    mb.add_box(tuple(slide_center + Vector((0.0, -0.082, 0.024))), (0.018, 0.012, 0.009), idx["steel_dark"], w_hand_r)

    # --- 5) PELVIS & DARK BROWN UNIFORM TROUSERS + BLOCKY LOW-POLY BOOTS (Poly Pizza style) ---
    pelvis_rings = [
        (0.790, 0.158, 0.110, -0.004, {"Hips": 1.0}),
        (0.865, 0.172, 0.118, -0.002, {"Hips": 1.0}),
        (0.935, 0.170, 0.114, 0.000, {"Hips": 0.90, "Spine": 0.10}),
    ]
    mb.add_loft((0.0, 0.0, 0.0), pelvis_rings, idx["trousers"], count=10, square=0.74, smooth=False)

    for sx, side in [(-1.0, "L"), (1.0, "R")]:
        b_th = f"Thigh.{side}"
        b_sh = f"Shin.{side}"
        b_ft = f"Foot.{side}"
        x = sx * 0.105

        # Crisp 8-sided faceted trousers (matching Poly Pizza Soldier leg silhouette)
        leg_rings = [
            (0.165, 0.070, 0.074, 0.004, {b_sh: 1.0}),
            (0.240, 0.074, 0.078, 0.002, {b_sh: 1.0}),
            (0.355, 0.080, 0.084, -0.003, {b_sh: 1.0}),
            (0.455, 0.078, 0.082, 0.004, {b_sh: 0.70, b_th: 0.30}),
            (0.505, 0.084, 0.088, 0.006, {b_sh: 0.30, b_th: 0.70}),
            (0.650, 0.096, 0.102, 0.002, {b_th: 1.0}),
            (0.815, 0.104, 0.112, 0.000, {b_th: 0.85, "Hips": 0.15}),
            (0.905, 0.096, 0.100, 0.000, {b_th: 0.40, "Hips": 0.60}),
        ]
        mb.add_loft((x, 0.0, 0.0), leg_rings, idx["trousers"], count=8, square=0.80, smooth=False)

        # Crisp angular low-poly Black Leather Duty Boot (matching Poly Pizza boot silhouette)
        boot_rings = [
            (0.022, 0.062, 0.136, 0.046, {b_ft: 1.0}),
            (0.068, 0.064, 0.130, 0.044, {b_ft: 1.0}),
            (0.100, 0.060, 0.094, 0.020, {b_ft: 0.80, b_sh: 0.20}),
            (0.138, 0.060, 0.070, 0.004, {b_ft: 0.25, b_sh: 0.75}),
            (0.195, 0.064, 0.070, 0.004, {b_sh: 1.0}),
        ]
        mb.add_loft((x, 0.0, 0.0), boot_rings, idx["boot"], count=8, square=0.70, smooth=False)
        mb.add_box((x, 0.046, 0.014), (0.128, 0.278, 0.028), idx["rubber"], {b_ft: 1.0})

    return mb.finalize()


# ---------------------------------------------------------------------------
# Armature Rig Builder
# ---------------------------------------------------------------------------

def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("RusdiRig")
    arm_obj = bpy.data.objects.new("RusdiRig", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")

    eb = arm_data.edit_bones

    def add_bone(name: str, head: tuple[float, float, float], tail: tuple[float, float, float], parent: str | None = None):
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        b.use_deform = True
        if parent:
            b.parent = eb[parent]
        return b

    add_bone("Root", (0.0, 0.0, 0.0), (0.0, 0.0, 0.20))
    add_bone("Hips", (0.0, 0.0, 0.92), (0.0, 0.0, 1.04), "Root")
    add_bone("Spine", (0.0, 0.0, 1.04), (0.0, 0.0, 1.22), "Hips")
    add_bone("Chest", (0.0, 0.0, 1.22), (0.0, 0.0, 1.44), "Spine")
    add_bone("Neck", (0.0, 0.008, 1.44), (0.0, 0.012, 1.53), "Chest")
    add_bone("Head", (0.0, 0.012, 1.53), (0.0, 0.012, 1.80), "Neck")

    for sx, side in [(-1.0, "L"), (1.0, "R")]:
        add_bone(f"UpperArm.{side}", (sx * 0.205, 0.002, 1.375), (sx * 0.250, 0.008, 1.115), "Chest")
        add_bone(f"Forearm.{side}", (sx * 0.250, 0.008, 1.115), (sx * 0.255, 0.042, 0.875), f"UpperArm.{side}")
        add_bone(f"Hand.{side}", (sx * 0.255, 0.042, 0.875), (sx * 0.255, 0.056, 0.760), f"Forearm.{side}")

        add_bone(f"Thigh.{side}", (sx * 0.105, 0.0, 0.895), (sx * 0.105, 0.004, 0.475), "Hips")
        add_bone(f"Shin.{side}", (sx * 0.105, 0.004, 0.475), (sx * 0.105, 0.002, 0.095), f"Thigh.{side}")
        add_bone(f"Foot.{side}", (sx * 0.105, 0.002, 0.095), (sx * 0.105, 0.145, 0.020), f"Shin.{side}")

    bpy.ops.object.mode_set(mode="OBJECT")

    # Parent mesh to armature with Armature modifier
    mesh_obj.parent = arm_obj
    mod = mesh_obj.modifiers.new("Armature", "ARMATURE")
    mod.object = arm_obj
    return arm_obj


# ---------------------------------------------------------------------------
# Skeletal Animations (Walk, Aim, Shoot, Fall) -> Exported as glTF Clips
# ---------------------------------------------------------------------------

def _set_pose(
    arm_obj: bpy.types.Object,
    frame: int,
    rotations: dict[str, tuple[float, float, float]],
    locations: dict[str, tuple[float, float, float]] | None = None,
) -> None:
    pb = arm_obj.pose.bones
    # Reset all pose bones first so each keyframe is clean and self-contained
    for bone in pb:
        bone.rotation_mode = "XYZ"
        bone.rotation_euler = (0.0, 0.0, 0.0)
        bone.location = (0.0, 0.0, 0.0)

    for bname, rot_deg in rotations.items():
        if bname in pb:
            pb[bname].rotation_euler = tuple(math.radians(a) for a in rot_deg)
    if locations:
        for bname, loc in locations.items():
            if bname in pb:
                pb[bname].location = loc

    for bone in pb:
        bone.keyframe_insert(data_path="rotation_euler", frame=frame)
        if bone.name in ("Root", "Hips"):
            bone.keyframe_insert(data_path="location", frame=frame)


def build_animations(arm_obj: bpy.types.Object) -> None:
    """Create 4 crisp skeletal animations and stash them on NLA tracks for glTF export."""
    bpy.context.scene.render.fps = 24
    arm_obj.animation_data_create()

    def make_clip(name: str, keyframes: list[tuple[int, dict, dict | None]]) -> None:
        act = bpy.data.actions.new(name=name)
        arm_obj.animation_data.action = act
        for frame, rots, locs in keyframes:
            _set_pose(arm_obj, frame, rots, locs)
        # Stash as NLA track so glTF exporter exports every clip cleanly
        track = arm_obj.animation_data.nla_tracks.new()
        track.name = name
        start_f = keyframes[0][0]
        strip = track.strips.new(name, start_f, act)
        strip.name = name
        arm_obj.animation_data.action = None

    # Note on bone local axes:
    # For vertical bones pointing DOWN (-Z: UpperArm, Forearm, Thigh, Shin):
    #   +X rotation swings the limb FORWARD (+Y in Blender, -Z in Godot)!
    #   -X rotation swings the limb BACKWARD (-Y in Blender)!
    # For vertical bones pointing UP (+Z: Hips, Spine, Chest, Neck, Head):
    #   -X rotation leans FORWARD (+Y in Blender)!
    #   +X rotation leans BACKWARD (-Y in Blender)!

    # 1) WALK (24 frames = 1.0s loop) — tactical jog with right hand holding pistol ready
    walk_frames = [
        (
            0,
            {
                "Spine": (-8, 0, -6),
                "Chest": (-6, 0, -8),
                "Head": (10, 0, 12),
                "Thigh.L": (32, 0, 0),
                "Shin.L": (-14, 0, 0),
                "Thigh.R": (-26, 0, 0),
                "Shin.R": (-38, 0, 0),
                "UpperArm.L": (-24, 0, -8),
                "Forearm.L": (34, 0, 0),
                "UpperArm.R": (36, -6, 8),
                "Forearm.R": (44, 0, 0),
                "Hand.R": (-12, 0, 0),
            },
            {"Hips": (0.0, 0.0, -0.02)},
        ),
        (
            6,
            {
                "Spine": (-6, 0, 0),
                "Chest": (-4, 0, 0),
                "Head": (8, 0, 0),
                "Thigh.L": (6, 0, 0),
                "Shin.L": (-10, 0, 0),
                "Thigh.R": (10, 0, 0),
                "Shin.R": (-56, 0, 0),
                "UpperArm.L": (4, 0, -8),
                "Forearm.L": (28, 0, 0),
                "UpperArm.R": (40, -6, 8),
                "Forearm.R": (42, 0, 0),
                "Hand.R": (-12, 0, 0),
            },
            {"Hips": (0.0, 0.0, 0.015)},
        ),
        (
            12,
            {
                "Spine": (-8, 0, 6),
                "Chest": (-6, 0, 8),
                "Head": (10, 0, -12),
                "Thigh.L": (-26, 0, 0),
                "Shin.L": (-38, 0, 0),
                "Thigh.R": (32, 0, 0),
                "Shin.R": (-14, 0, 0),
                "UpperArm.L": (26, 0, -8),
                "Forearm.L": (42, 0, 0),
                "UpperArm.R": (32, -6, 8),
                "Forearm.R": (46, 0, 0),
                "Hand.R": (-12, 0, 0),
            },
            {"Hips": (0.0, 0.0, -0.02)},
        ),
        (
            18,
            {
                "Spine": (-6, 0, 0),
                "Chest": (-4, 0, 0),
                "Head": (8, 0, 0),
                "Thigh.L": (10, 0, 0),
                "Shin.L": (-56, 0, 0),
                "Thigh.R": (6, 0, 0),
                "Shin.R": (-10, 0, 0),
                "UpperArm.L": (4, 0, -8),
                "Forearm.L": (28, 0, 0),
                "UpperArm.R": (40, -6, 8),
                "Forearm.R": (42, 0, 0),
                "Hand.R": (-12, 0, 0),
            },
            {"Hips": (0.0, 0.0, 0.015)},
        ),
        (
            24,
            {
                "Spine": (-8, 0, -6),
                "Chest": (-6, 0, -8),
                "Head": (10, 0, 12),
                "Thigh.L": (32, 0, 0),
                "Shin.L": (-14, 0, 0),
                "Thigh.R": (-26, 0, 0),
                "Shin.R": (-38, 0, 0),
                "UpperArm.L": (-24, 0, -8),
                "Forearm.L": (34, 0, 0),
                "UpperArm.R": (36, -6, 8),
                "Forearm.R": (44, 0, 0),
                "Hand.R": (-12, 0, 0),
            },
            {"Hips": (0.0, 0.0, -0.02)},
        ),
    ]
    make_clip("Walk", walk_frames)

    # 2) AIM (24 frames = 1.0s subtle breathing loop)
    # Right arm extended cleanly forward aiming service pistol; left arm at side/hip
    # so the entire chest ("RUSDI" nametag, badges, blue lanyard & ID) is 100% visible!
    aim_pose_a = {
        "Spine": (-4, 0, -10),
        "Chest": (-3, 0, -8),
        "Head": (6, 0, 16),
        "Thigh.L": (12, 0, -5),
        "Shin.L": (-14, 0, 0),
        "Thigh.R": (-10, 0, 5),
        "Shin.R": (-10, 0, 0),
        "UpperArm.L": (-8, 0, -14),
        "Forearm.L": (24, 0, 6),
        "UpperArm.R": (82, 0, 10),
        "Forearm.R": (10, 0, 4),
        "Hand.R": (-88, 0, 0),
    }
    aim_pose_b = {
        **aim_pose_a,
        "Chest": (-1.5, 0, -8),
        "UpperArm.R": (84, 0, 10),
    }
    make_clip(
        "Aim",
        [
            (0, aim_pose_a, {"Hips": (0.0, 0.0, -0.025)}),
            (12, aim_pose_b, {"Hips": (0.0, 0.0, -0.018)}),
            (24, aim_pose_a, {"Hips": (0.0, 0.0, -0.025)}),
        ],
    )

    # 3) SHOOT (10 frames = 0.42s crisp pistol recoil + recovery)
    recoil_pose = {
        **aim_pose_a,
        "Spine": (2, 0, -12),
        "Chest": (4, 0, -10),
        "Head": (-2, 0, 18),
        "UpperArm.R": (98, 0, 12),
        "Forearm.R": (22, 0, 4),
        "Hand.R": (-76, 0, 0),
    }
    make_clip(
        "Shoot",
        [
            (0, aim_pose_a, {"Hips": (0.0, 0.0, -0.025)}),
            (2, recoil_pose, {"Hips": (0.0, -0.02, -0.030)}),
            (6, aim_pose_b, {"Hips": (0.0, -0.005, -0.022)}),
            (10, aim_pose_a, {"Hips": (0.0, 0.0, -0.025)}),
        ],
    )

    # 4) FALL (16 frames = 0.67s non-looping collapse onto back)
    make_clip(
        "Fall",
        [
            (0, aim_pose_a, {"Hips": (0.0, 0.0, -0.025)}),
            (
                5,
                {
                    "Hips": (28, 0, 0),
                    "Spine": (18, 0, -8),
                    "Chest": (14, 0, -6),
                    "Head": (18, 0, 10),
                    "Thigh.L": (24, 0, -12),
                    "Shin.L": (-52, 0, 0),
                    "Thigh.R": (16, 0, 10),
                    "Shin.R": (-44, 0, 0),
                    "UpperArm.L": (32, 0, -35),
                    "Forearm.L": (28, 0, 0),
                    "UpperArm.R": (46, 0, 28),
                    "Forearm.R": (18, 0, 0),
                },
                {"Hips": (0.0, -0.18, -0.22)},
            ),
            (
                11,
                {
                    "Hips": (68, 0, 4),
                    "Spine": (12, 0, -4),
                    "Chest": (8, 0, 0),
                    "Head": (10, 0, 8),
                    "Thigh.L": (10, 0, -14),
                    "Shin.L": (-24, 0, 0),
                    "Thigh.R": (6, 0, 12),
                    "Shin.R": (-18, 0, 0),
                    "UpperArm.L": (12, 0, -52),
                    "Forearm.L": (18, 0, 0),
                    "UpperArm.R": (18, 0, 46),
                    "Forearm.R": (12, 0, 0),
                },
                {"Hips": (0.0, -0.52, -0.62)},
            ),
            (
                16,
                {
                    "Hips": (88, 0, 6),
                    "Spine": (4, 0, 0),
                    "Chest": (2, 0, 0),
                    "Head": (-6, 0, 12),
                    "Thigh.L": (4, 0, -16),
                    "Shin.L": (-12, 0, 0),
                    "Thigh.R": (2, 0, 14),
                    "Shin.R": (-8, 0, 0),
                    "UpperArm.L": (-8, 0, -64),
                    "Forearm.L": (14, 0, 0),
                    "UpperArm.R": (-4, 0, 58),
                    "Forearm.R": (10, 0, 0),
                },
                {"Hips": (0.0, -0.78, -0.80)},
            ),
        ],
    )

    # Mute NLA tracks in the saved scene so the rest pose sits cleanly at ground_z = 0.0
    # (glTF exporter with export_animation_mode="NLA_TRACKS" still exports all tracks cleanly!)
    for trk in arm_obj.animation_data.nla_tracks:
        trk.mute = True
    # Reset pose to rest pose cleanly before saving/exporting
    for bone in arm_obj.pose.bones:
        bone.rotation_euler = (0.0, 0.0, 0.0)
        bone.location = (0.0, 0.0, 0.0)


# ---------------------------------------------------------------------------
# Main Build & Export
# ---------------------------------------------------------------------------

def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.unit_settings.system = "METRIC"
    bpy.context.scene.unit_settings.scale_length = 1.0

    tex = generate_textures()
    mats = {
        "head": make_material("M_Rusdi_Head", color_hex="8c6249", roughness=0.55, base_img=tex["head"]["base"], rough_img=tex["head"]["rough"]),
        "skin": make_material("M_Rusdi_Skin", color_hex="8c6249", roughness=0.56),
        "khaki": make_material("M_Rusdi_Khaki", color_hex="b59d7f", roughness=0.78, base_img=tex["khaki"]["base"]),
        "khaki_dark": make_material("M_Rusdi_KhakiDark", color_hex="968065", roughness=0.80),
        "trousers": make_material("M_Rusdi_Trousers", color_hex="4a3a2e", roughness=0.76, base_img=tex["trousers"]["base"]),
        "cap_brown": make_material("M_Rusdi_CapBrown", color_hex="3b2822", roughness=0.70),
        "visor": make_material("M_Rusdi_Visor", color_hex="0d0e10", roughness=0.14),
        "gold": make_material("M_Rusdi_Gold", color_hex="e8be45", roughness=0.26, metallic=0.85),
        "bronze": make_material("M_Rusdi_Bronze", color_hex="c27345", roughness=0.34, metallic=0.78),
        "red": make_material("M_Rusdi_Red", color_hex="9e1c20", roughness=0.65),
        "lanyard": make_material("M_Rusdi_Lanyard", color_hex="1e4ca3", roughness=0.68),
        "leather": make_material("M_Rusdi_Belt", color_hex="181616", roughness=0.32),
        "boot": make_material("M_Rusdi_Boot", color_hex="161618", roughness=0.26),
        "rubber": make_material("M_Rusdi_Rubber", color_hex="1e1f22", roughness=0.85),
        "steel": make_material("M_Rusdi_PistolSteel", color_hex="3b4046", roughness=0.34, metallic=0.82),
        "steel_dark": make_material("M_Rusdi_PistolDark", color_hex="212428", roughness=0.45, metallic=0.72),
        "pistol_grip": make_material("M_Rusdi_PistolGrip", color_hex="241b16", roughness=0.72),
        "nametag": make_material("M_Rusdi_Nametag", color_hex="111214", roughness=0.35, base_img=tex["nametag"]["base"]),
        "chevron": make_material("M_Rusdi_Chevron", color_hex="9e1c20", roughness=0.74, base_img=tex["chevron"]["base"]),
        "crest": make_material("M_Rusdi_Crest", color_hex="68181c", roughness=0.38, metallic=0.35, base_img=tex["crest"]["base"]),
        "idcard": make_material("M_Rusdi_IDCard", color_hex="dce3ec", roughness=0.28, base_img=tex["idcard"]["base"]),
    }

    mesh_obj = build_soldier_mesh(mats)
    arm_obj = build_armature(mesh_obj)
    build_animations(arm_obj)
    bpy.context.view_layer.update()

    # Save source .blend
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_OUT))

    # Export Godot-ready GLB with all NLA skeletal animations
    res = bpy.ops.export_scene.gltf(
        filepath=str(GLB_OUT),
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_skins=True,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_materials="EXPORT",
        export_texcoords=True,
        export_normals=True,
        export_def_bones=True,
        export_rest_position_armature=True,
    )
    assert res == {"FINISHED"}, f"glTF export failed: {res}"

    # Verify exported GLB structure
    blob = GLB_OUT.read_bytes()
    gltf = json.loads(blob[20 : 20 + struct.unpack_from("<I", blob, 12)[0]])
    anim_names = [a.get("name") for a in gltf.get("animations", [])]
    tris = sum(len(p.vertices) - 2 for p in mesh_obj.data.polygons)
    print(
        json.dumps(
            {
                "ok": True,
                "blend": str(BLEND_OUT),
                "glb": str(GLB_OUT),
                "glb_bytes": GLB_OUT.stat().st_size,
                "tris": tris,
                "dimensions": [round(v, 3) for v in mesh_obj.dimensions],
                "materials": len(mesh_obj.data.materials),
                "skins": len(gltf.get("skins", [])),
                "animations": anim_names,
                "images": len(gltf.get("images", [])),
            }
        )
    )


if __name__ == "__main__":
    main()
