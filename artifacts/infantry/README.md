# Infanteri Night 5

## Model aktif dengan baret hijau

Semua regu di `godot/scripts/siege_soldier.gd` memakai `res://assets/models/infantry_beret.glb`. Sumber yang bisa diedit ada di `artifacts/infantry/infantry_beret.blend`. Tekstur sudah dikemas dalam kedua berkas.

Seragam mengikuti foto referensi dengan baret miring, emblem bergaya, pita TNI AD, bendera merah putih di lengan kanan, kemeja dan celana loreng, serta sepatu bot bertali. Wajah dibuat sebagai karakter 3D bergaya. Nama RUSDI dan pistol dinas mengikuti aset sebelumnya.

| Komponen | Hasil |
| --- | --- |
| Objek | 1 mesh `SK_Beret_Infantry` dan 1 armature `InfantryRig` |
| Dimensi X × Y × Z di Blender | 0,654 × 0,394 × 1,810 m |
| Geometri | 11.196 segitiga |
| Material | 3 material untuk kain, atribut dan logam |
| Tekstur | Loreng 512 × 512 dan atlas detail 1024 × 1024 |
| Rig | 18 tulang dengan klip `Walk`, `Aim`, `Shoot` dan `Fall` |

Untuk membuat ulang model dari direktori utama, jalankan perintah ini dengan Blender 5.2. Skrip memakai pembuat mesh, rig dan animasi dari `build.py`. Proses ini menimpa model baret dan dua teksturnya.

```sh
blender -b --factory-startup --python-exit-code 1 -P artifacts/infantry/field_uniform.py
```

Pemeriksaan geometri profil `game` lulus setelah koreksi lipatan baret, penutup lengan yang ikut tertarik saat bergerak, permukaan saku dan pelindung pelatuk. Tidak ditemukan bagian lepas, bidang berkedip, atau verteks tanpa bobot. Peringatan UV tumpang tindih (93,81%) diterima karena beberapa bagian berbagi palet dan pola kain berulang. Gunakan UV terpisah bila ingin memanggang pencahayaan unik per permukaan.

## Arsip versi seragam khaki

Versi sebelumnya tetap tersimpan di `godot/assets/models/infantry.glb` dengan topi pet, kemeja khaki lengan pendek, lanyard dan kartu ID.

Model di-rig penuh dengan Armature (`RusdiRig`) dan 4 klip animasi skeletal (`Walk`, `Aim`, `Shoot`, `Fall`) yang dijalankan oleh `AnimationPlayer` di `siege_soldier.gd`.

Untuk membuat ulang berkas `.blend` dan `.glb`, jalankan perintah berikut dari direktori utama proyek dengan Blender 5.2:

```sh
blender -b --factory-startup --python-exit-code 1 -P artifacts/infantry/build.py
```

## Ringkasan Aset

- **Sumber Blender**: `artifacts/infantry/rusdi_soldier.blend`
- **Ekspor Godot**: `godot/assets/models/infantry.glb` (~520 KB, 8 tekstur PBR tersemat)
- **Geometri**: 4.424 segitiga, 1 mesh skinned (`SK_Rusdi_Infantry`), 1 Armature (`RusdiRig`, 18 deform bones)
- **Animasi**: `Walk`, `Aim`, `Shoot`, `Fall`

## Pengujian di Godot 4.7

```sh
godot --headless --path godot --fixed-fps 60 res://tests/test_office_siege.tscn
godot --headless --path godot --script res://tests/test_1991_night5.gd
```
