extends SceneTree
## Verifikasi headless latar 12 November 1991 + Mode Perang FPS Night 5 (Call of Duty).

var _fails := 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ok   " + msg)
	else:
		_fails += 1
		push_error("FAIL: " + msg)
		print("  FAIL " + msg)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var game := root.get_node_or_null("Game")
	_check(game != null, "Autoload Game tersedia")

	print("== Timeline 8-13 November 1991")
	_check(game.get_night_date_full(1) == "8 NOVEMBER 1991", "Night 1 = 8 NOVEMBER 1991")
	_check(game.get_night_date_full(4) == "11 NOVEMBER 1991", "Night 4 = 11 NOVEMBER 1991")
	_check(game.get_night_date_full(5) == "12 NOVEMBER 1991", "Night 5 = 12 NOVEMBER 1991")
	_check(game.get_night_date_full(6) == "13 NOVEMBER 1991", "Night 6 = 13 NOVEMBER 1991")
	_check(not game.is_fps_night(1) and game.is_fps_night(5) and not game.is_fps_night(6), "Mode FPS aktif eksklusif di Night 5")
	_check(game.get_night_tape_wear(5) > game.get_night_tape_wear(1), "Tape wear VHS-C 1991 meningkat menuju Night 5")
	_check(game.get_night_dim_factor(5) < game.get_night_dim_factor(1), "Pencahayaan gedung makin redup menuju Night 5")

	print("== Mulai Night 5 (12 November 1991) & Props 1991")
	var main_scene := load("res://scenes/main.tscn") as PackedScene
	var main := main_scene.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	main.start_night(5)
	await process_frame
	await process_frame

	var world = main.world
	var player = world.player
	var enemy = world.enemy
	var hud = main.hud
	var pos_room = world.get_node_or_null("Rooms/PosSekuritiTenggara")

	_check(pos_room != null and pos_room.get_node_or_null("Calendar1991") == null, "Kalender dinding prosedural sudah dihilangkan")
	_check(pos_room != null and pos_room.get_node_or_null("ArchiveMemo1991") != null, "Memo Arsip 1991 terpasang di meja Pos Sekuriti")
	_check(world.get_node_or_null("Night5AmmoPickups") != null and world.get_node("Night5AmmoPickups").get_child_count() == 6, "6 kotak amunisi 9mm tersebar di Night 5")
	_check(player.has_gun and player.gun.visible, "Pemain otomatis memegang Pistol Dinas 1991 di Night 5")
	_check(game.ammo == 12 and game.ammo_reserve == 36, "Amunisi awal 12 / 36")
	_check(enemy._armed_pistol and enemy._pistol_node != null and enemy._pistol_node.visible, "Prabowo membawa pistol 3D di Night 5")
	_check(hud.cam_datestamp_label.text.contains("NOV. 12 1991"), "Datestamp kamera menampilkan NOV. 12 1991")
	_check(hud._fps_layer != null and hud._fps_layer.visible, "HUD FPS Call of Duty tampil di Night 5")

	print("== Simulasi Kontak Senjata, CoD HP Regen, & Boss HP")
	game.damage_player(34.0, enemy.global_position)
	_check(game.state == game.S.PLAYING and is_equal_approx(game.player_hp, 66.0), "Tertembak 1x tidak langsung mati (HP 66/100)")
	game._hp_regen_delay = 0.0
	game._process(1.0)
	_check(game.player_hp > 66.0, "CoD HP Regen memulihkan darah saat berlindung")

	game.add_ammo_reserve(12)
	_check(game.ammo_reserve == 48, "Pickup amunisi menambah peluru cadangan")

	enemy.take_gunshot_damage(40.0, false)
	_check(game.boss_hp == game.boss_max_hp, "Patroli Prabowo tidak dapat dilewati dengan menembaknya lebih awal")
	enemy.assault_office()
	enemy.take_gunshot_damage(40.0, false)
	_check(is_equal_approx(game.boss_hp, 200.0), "Tembakan pemain mengurangi HP Bos Prabowo (200/240)")

	enemy.take_gunshot_damage(200.0, true)
	_check(game.boss_defeated and game.state == game.S.WON, "Mengalahkan Bos Prabowo menamatkan Night 5 (12 Nov 1991)")

	main.queue_free()
	await process_frame
	print("== HASIL: %s (%d gagal)" % ["LULUS" if _fails == 0 else "GAGAL", _fails])
	quit(0 if _fails == 0 else 1)
