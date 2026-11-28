extends SceneTree
func _init() -> void:
	await process_frame
	for id in ["survivor1", "survivor10"]:
		var rig := CharacterRig.new()
		root.add_child(rig)
		rig.setup(id, ["idle", "walk", "run", "injured", "sprint"], false, false)
		for a in ["idle", "walk", "run", "injured", "sprint"]:
			rig.play(a)
			var L := rig.player.get_animation(a).length
			var mn := 999.0; var mx := -999.0
			for k in 12:
				rig.player.seek(L * k / 12.0, true)
				await process_frame
				var h := rig.bone_at("mixamorig_Head"); var top := rig.bone_at("mixamorig_HeadTop_End")
				var nk := rig.bone_at("mixamorig_Neck")
				var up := (h - nk).normalized()
				var pitch := rad_to_deg(atan2(up.z, up.y)) # + = head tipped forward (they face +z)
				mn = minf(mn, pitch); mx = maxf(mx, pitch)
			print(id, " ", a, " neck-to-head lean forward: ", snappedf(mn, 0.1), " .. ", snappedf(mx, 0.1), " deg")
		rig.queue_free()
	quit()
