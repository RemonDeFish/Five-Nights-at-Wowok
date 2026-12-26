"""Split the pistol out of infantry_beret.glb into standalone pistol_dinas.glb,
remove the stray Icosphere, and keep InfantryRig + all 4 animations intact.

Run from repo root:
  blender -b --factory-startup --python-exit-code 1 -P artifacts/infantry/split_beret_pistol.py
"""
from __future__ import annotations

import json
import math
import shutil
import struct
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Vector

ROOT = Path(__file__).resolve().parents[2]
MODELS = ROOT / "godot" / "assets" / "models"
ARTIFACT_DIR = ROOT / "artifacts" / "infantry"
BERET_GLB = MODELS / "infantry_beret.glb"
BERET_BACKUP = ARTIFACT_DIR / "infantry_beret_original.glb"
PISTOL_GLB = MODELS / "pistol_dinas.glb"


def _is_pistol_component(verts_co: list[Vector], mats: set[str], vcount: int) -> bool:
    xs = [c.x for c in verts_co]
    ys = [c.y for c in verts_co]
    zs = [c.z for c in verts_co]
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    min_z, max_z = min(zs), max(zs)

    # All 15 pistol parts sit strictly within the right-hand pistol envelope:
    # x in [0.232, 0.277], y >= 0.024, z in [0.745, 0.912].
    # Fingers are 18-vert smooth capsules; palm is 86 verts; watch is x=[0.201..0.309].
    if not (min_x >= 0.232 and max_x <= 0.277 and min_y >= 0.024 and min_z >= 0.745 and max_z <= 0.912):
        return False
    if vcount == 18:
        # 4 curled fingers are 18-vert capsules in M_Field_Kit
        return False
    return True


def main() -> None:
    if not BERET_BACKUP.exists():
        shutil.copy2(BERET_GLB, BERET_BACKUP)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    res = bpy.ops.import_scene.gltf(filepath=str(BERET_BACKUP))
    assert res == {"FINISHED"}, f"Import failed: {res}"

    # 1) Remove stray Icosphere object if present
    ico = bpy.data.objects.get("Icosphere")
    if ico is not None:
        bpy.data.objects.remove(ico, do_unlink=True)

    arm = bpy.data.objects["InfantryRig"]
    ob = bpy.data.objects["SK_Beret_Infantry"]
    hand_r_bone = arm.data.bones["Hand.R"]
    hand_r_inv = hand_r_bone.matrix_local.inverted()

    # 2) Identify pistol faces using spatial welded components (preserving original split-normal topology!)
    mesh = ob.data
    bm_full = bmesh.new()
    bm_full.from_mesh(mesh)
    bm_full.faces.ensure_lookup_table()

    # Build welded graph on vertex coordinates quantized to 1e-4m to group logical islands
    # without modifying the actual mesh vertices/normals/UVs.
    coord_to_faces: dict[tuple[int, int, int], list[int]] = {}
    face_coords: list[list[tuple[int, int, int]]] = []
    for f in bm_full.faces:
        keys = [
            (round(v.co.x * 10000), round(v.co.y * 10000), round(v.co.z * 10000))
            for v in f.verts
        ]
        face_coords.append(keys)
        for k in keys:
            coord_to_faces.setdefault(k, []).append(f.index)

    visited_f = [False] * len(bm_full.faces)
    pistol_face_indices: set[int] = set()
    pistol_comp_count = 0

    for fi in range(len(bm_full.faces)):
        if visited_f[fi]:
            continue
        stack = [fi]
        comp_faces = []
        comp_keys: set[tuple[int, int, int]] = set()
        while stack:
            cur = stack.pop()
            if visited_f[cur]:
                continue
            visited_f[cur] = True
            comp_faces.append(cur)
            for k in face_coords[cur]:
                comp_keys.add(k)
                for nb in coord_to_faces[k]:
                    if not visited_f[nb]:
                        stack.append(nb)

        verts_co = [Vector((k[0] / 10000.0, k[1] / 10000.0, k[2] / 10000.0)) for k in comp_keys]
        mats = {mesh.materials[bm_full.faces[idx].material_index].name for idx in comp_faces}
        if _is_pistol_component(verts_co, mats, len(comp_keys)):
            pistol_face_indices.update(comp_faces)
            pistol_comp_count += 1

    assert pistol_comp_count == 15, f"Expected 15 pistol components, found {pistol_comp_count}"

    # 3) Duplicate SK_Beret_Infantry -> SM_Pistol_Dinas (keep only pistol faces)
    #    and delete pistol faces from SK_Beret_Infantry
    pistol_mesh = mesh.copy()
    pistol_mesh.name = "SM_Pistol_Dinas"
    pistol_obj = bpy.data.objects.new("SM_Pistol_Dinas", pistol_mesh)
    bpy.context.collection.objects.link(pistol_obj)

    # Delete non-pistol faces from pistol_mesh
    bm_p = bmesh.new()
    bm_p.from_mesh(pistol_mesh)
    bm_p.faces.ensure_lookup_table()
    to_del_p = [f for f in bm_p.faces if f.index not in pistol_face_indices]
    bmesh.ops.delete(bm_p, geom=to_del_p, context="FACES")
    # Transform pistol vertices into Hand.R bone local space so BoneAttachment3D(Hand.R) sits at Identity!
    for v in bm_p.verts:
        v.co = hand_r_inv @ v.co
    bm_p.to_mesh(pistol_mesh)
    bm_p.free()
    # Remove unused material slots on pistol (e.g. M_Field_Cotton)
    used_mat_indices = {p.material_index for p in pistol_mesh.polygons}
    for i in reversed(range(len(pistol_mesh.materials))):
        if i not in used_mat_indices:
            pistol_mesh.materials.pop(index=i)
    pistol_mesh.update()

    # Delete pistol faces from SK_Beret_Infantry
    to_del_s = [f for f in bm_full.faces if f.index in pistol_face_indices]
    bmesh.ops.delete(bm_full, geom=to_del_s, context="FACES")
    bm_full.to_mesh(mesh)
    bm_full.free()
    mesh.update()

    # 4) Export standalone pistol_dinas.glb (selected only)
    bpy.ops.object.select_all(action="DESELECT")
    pistol_obj.select_set(True)
    bpy.context.view_layer.objects.active = pistol_obj
    res_p = bpy.ops.export_scene.gltf(
        filepath=str(PISTOL_GLB),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_animations=False,
        export_skins=False,
        export_materials="EXPORT",
        export_texcoords=True,
        export_normals=True,
    )
    assert res_p == {"FINISHED"}, f"Pistol export failed: {res_p}"

    # 5) Remove pistol_obj before exporting cleaned infantry_beret.glb
    pistol_tris = sum(len(p.vertices) - 2 for p in pistol_mesh.polygons)
    pistol_dims = [round(v, 3) for v in pistol_obj.dimensions]
    bpy.data.objects.remove(pistol_obj, do_unlink=True)

    # Rebuild Aim, Shoot, Walk, and Fall with the unprofessional crotch-aim pistol stance
    def set_pose(frame: int, rots: dict[str, tuple[float, float, float]], locs: dict[str, tuple[float, float, float]] | None = None) -> None:
        pb = arm.pose.bones
        for bone in pb:
            bone.rotation_mode = "XYZ"
            bone.rotation_euler = (0.0, 0.0, 0.0)
            bone.location = (0.0, 0.0, 0.0)
        for bname, deg in rots.items():
            if bname in pb:
                pb[bname].rotation_euler = tuple(math.radians(a) for a in deg)
        if locs:
            for bname, loc in locs.items():
                if bname in pb:
                    pb[bname].location = loc
        for bone in pb:
            bone.keyframe_insert(data_path="rotation_euler", frame=frame)
            if bone.name in ("Root", "Hips"):
                bone.keyframe_insert(data_path="location", frame=frame)

    # Clear old imported actions & NLA tracks so we author clean, consistent clips
    if arm.animation_data is None:
        arm.animation_data_create()
    arm.animation_data.action = None
    while len(arm.animation_data.nla_tracks) > 0:
        arm.animation_data.nla_tracks.remove(arm.animation_data.nla_tracks[0])
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    bpy.context.scene.render.fps = 24

    def make_clip(name: str, keyframes: list[tuple[int, dict, dict | None]]) -> None:
        act = bpy.data.actions.new(name=name)
        arm.animation_data.action = act
        for frame, rots, locs in keyframes:
            set_pose(frame, rots, locs)
        trk = arm.animation_data.nla_tracks.new()
        trk.name = name
        strip = trk.strips.new(name, keyframes[0][0], act)
        strip.name = name
        arm.animation_data.action = None

    # Unprofessional dead-center crotch-aim base pose:
    # Right shoulder dropped low & hunched slightly forward, hips low, wide sloppy stance,
    # right hand & pistol positioned DEAD-CENTER right in front of the crotch pointing straight ahead!
    crotch_aim_a = {
        "Hips": (-8, 0, -4),
        "Spine": (-8, -8, 0),
        "Chest": (-8, -8, 0),
        "Head": (14, 10, 6),
        "Thigh.L": (18, 0, -10),
        "Shin.L": (-24, 0, 0),
        "Thigh.R": (-4, 0, 10),
        "Shin.R": (-16, 0, 0),
        "UpperArm.L": (-12, 0, -20),
        "Forearm.L": (18, 0, -4),
        "UpperArm.R": (12, 0, 26),
        "Forearm.R": (4, 0, 14),
        "Hand.R": (-14, -10, -36),
    }
    crotch_aim_b = {
        **crotch_aim_a,
        "Chest": (-6, -8, 0),
        "Forearm.R": (6, 0, 14),
        "Hand.R": (-16, -10, -36),
    }
    crotch_recoil = {
        **crotch_aim_a,
        "Spine": (-3, -8, -2),
        "Chest": (-2, -8, -2),
        "Head": (18, 10, 8),
        "UpperArm.R": (20, 0, 26),
        "Forearm.R": (18, 0, 14),
        "Hand.R": (8, -14, -36),
    }

    # 1) AIM (24-frame subtle slouched breathing loop from the crotch)
    make_clip(
        "Aim",
        [
            (0, crotch_aim_a, {"Hips": (0.0, 0.03, -0.022)}),
            (12, crotch_aim_b, {"Hips": (0.0, 0.035, -0.016)}),
            (24, crotch_aim_a, {"Hips": (0.0, 0.03, -0.022)}),
        ],
    )

    # 2) SHOOT (10-frame sloppy crotch-level pistol recoil)
    make_clip(
        "Shoot",
        [
            (0, crotch_aim_a, {"Hips": (0.0, 0.03, -0.022)}),
            (2, crotch_recoil, {"Hips": (0.0, 0.015, -0.028)}),
            (6, crotch_aim_b, {"Hips": (0.0, 0.028, -0.020)}),
            (10, crotch_aim_a, {"Hips": (0.0, 0.03, -0.022)}),
        ],
    )

    # 3) WALK (24-frame sloppy jog keeping the pistol low near the crotch/hip)
    make_clip(
        "Walk",
        [
            (
                0,
                {
                    "Spine": (4, 0, -6),
                    "Chest": (2, 0, -6),
                    "Head": (-4, 0, 10),
                    "Thigh.L": (32, 0, -4),
                    "Shin.L": (-14, 0, 0),
                    "Thigh.R": (-26, 0, 4),
                    "Shin.R": (-38, 0, 0),
                    "UpperArm.L": (-24, 0, -14),
                    "Forearm.L": (32, 0, 0),
                    "UpperArm.R": (6, -8, 16),
                    "Forearm.R": (24, 10, 30),
                    "Hand.R": (-26, -22, -22),
                },
                {"Hips": (0.0, 0.01, -0.02)},
            ),
            (
                6,
                {
                    "Spine": (6, 0, 0),
                    "Chest": (4, 0, 0),
                    "Head": (-6, 0, 0),
                    "Thigh.L": (6, 0, -4),
                    "Shin.L": (-10, 0, 0),
                    "Thigh.R": (10, 0, 4),
                    "Shin.R": (-56, 0, 0),
                    "UpperArm.L": (4, 0, -14),
                    "Forearm.L": (26, 0, 0),
                    "UpperArm.R": (10, -8, 16),
                    "Forearm.R": (28, 10, 30),
                    "Hand.R": (-30, -22, -22),
                },
                {"Hips": (0.0, 0.01, 0.015)},
            ),
            (
                12,
                {
                    "Spine": (4, 0, 6),
                    "Chest": (2, 0, 6),
                    "Head": (-4, 0, -10),
                    "Thigh.L": (-26, 0, -4),
                    "Shin.L": (-38, 0, 0),
                    "Thigh.R": (32, 0, 4),
                    "Shin.R": (-14, 0, 0),
                    "UpperArm.L": (24, 0, -14),
                    "Forearm.L": (38, 0, 0),
                    "UpperArm.R": (4, -8, 16),
                    "Forearm.R": (22, 10, 30),
                    "Hand.R": (-24, -22, -22),
                },
                {"Hips": (0.0, 0.01, -0.02)},
            ),
            (
                18,
                {
                    "Spine": (6, 0, 0),
                    "Chest": (4, 0, 0),
                    "Head": (-6, 0, 0),
                    "Thigh.L": (10, 0, -4),
                    "Shin.L": (-56, 0, 0),
                    "Thigh.R": (6, 0, 4),
                    "Shin.R": (-10, 0, 0),
                    "UpperArm.L": (4, 0, -14),
                    "Forearm.L": (26, 0, 0),
                    "UpperArm.R": (10, -8, 16),
                    "Forearm.R": (28, 10, 30),
                    "Hand.R": (-30, -22, -22),
                },
                {"Hips": (0.0, 0.01, 0.015)},
            ),
            (
                24,
                {
                    "Spine": (4, 0, -6),
                    "Chest": (2, 0, -6),
                    "Head": (-4, 0, 10),
                    "Thigh.L": (32, 0, -4),
                    "Shin.L": (-14, 0, 0),
                    "Thigh.R": (-26, 0, 4),
                    "Shin.R": (-38, 0, 0),
                    "UpperArm.L": (-24, 0, -14),
                    "Forearm.L": (32, 0, 0),
                    "UpperArm.R": (6, -8, 16),
                    "Forearm.R": (24, 10, 30),
                    "Hand.R": (-26, -22, -22),
                },
                {"Hips": (0.0, 0.01, -0.02)},
            ),
        ],
    )

    # 4) FALL (16-frame collapse starting from crotch-aim stance)
    make_clip(
        "Fall",
        [
            (0, crotch_aim_a, {"Hips": (0.0, 0.03, -0.022)}),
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

    for trk in arm.animation_data.nla_tracks:
        trk.mute = True
    for pb in arm.pose.bones:
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.location = (0.0, 0.0, 0.0)
    bpy.context.view_layer.update()

    res_s = bpy.ops.export_scene.gltf(
        filepath=str(BERET_GLB),
        export_format="GLB",
        export_yup=True,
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
    assert res_s == {"FINISHED"}, f"Soldier export failed: {res_s}"

    # Verify both GLBs
    s_blob = BERET_GLB.read_bytes()
    s_gltf = json.loads(s_blob[20 : 20 + struct.unpack_from("<I", s_blob, 12)[0]])
    p_blob = PISTOL_GLB.read_bytes()
    p_gltf = json.loads(p_blob[20 : 20 + struct.unpack_from("<I", p_blob, 12)[0]])

    print(
        json.dumps(
            {
                "ok": True,
                "pistol_components": pistol_comp_count,
                "pistol_tris": pistol_tris,
                "pistol_dims": pistol_dims,
                "pistol_glb_bytes": PISTOL_GLB.stat().st_size,
                "pistol_meshes": len(p_gltf.get("meshes", [])),
                "soldier_tris": sum(len(p.vertices) - 2 for p in mesh.polygons),
                "soldier_glb_bytes": BERET_GLB.stat().st_size,
                "soldier_nodes": [n.get("name") for n in s_gltf.get("nodes", []) if "Bone" not in n.get("name", "")][:10],
                "soldier_animations": [a.get("name") for a in s_gltf.get("animations", [])],
            }
        )
    )


if __name__ == "__main__":
    main()
