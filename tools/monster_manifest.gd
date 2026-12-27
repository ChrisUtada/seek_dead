extends Node

# ============================================================================
# 全怪物体系 · 阶段 0 · 61 配置清单（唯一索引，只读）
# 运行：
#   Godot --headless --fixed-fps 60 --path . res://tools/monster_manifest.tscn -- \
#       [--out=res://docs/_evidence/monster_stage0_2026-12-13/manifest.json]
#
# 口径：
#   · 61 = 36 普通（12/幕）+ 12 精英（4/幕）+ 12 常规 BOSS（4/幕）+ 1 真·最终 BOSS；
#   · 每行记录 config_id / 房路径 / 幕 / 类型 / duty / intent_cycle / gimmick /
#     当前基础 HP·ATK（房优先，否则行为族）/ 实际可出现的节点与中档 ria /
#     按节点 ria 推导的有效 HP·ATK / 软狂暴阈值 / 反制标签；
#   · 只读 RoomData 与 balance_config，不修改任何资源与生产代码。
# ============================================================================

const OUT_DEFAULT := "res://docs/_evidence/monster_stage0_2026-12-13/manifest.json"

var OUT := OUT_DEFAULT
var duel: DuelController
var rows: Array = []
var _fails := 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
	SaveSystem.reset_lobby_data()
	duel = load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_build_rows()
	var counts := _counts()
	var ok := _fails == 0 \
		and int(counts.get("normal", 0)) == 36 \
		and int(counts.get("elite", 0)) == 12 \
		and int(counts.get("boss", 0)) == 12 \
		and int(counts.get("final", 0)) == 1 \
		and rows.size() == 61
	var data := {
		"generated_by": "tools/monster_manifest.gd",
		"stage": "stage0_baseline_freeze",
		"date": "2026-12-13",
		"player_hp_base": int(duel.BALANCE.player_hp_base),
		"node_ria_table": _node_ria_table(),
		"soft_rage_turn": {"normal": 7, "elite": 9, "boss": 0},
		"counts": counts,
		"total": rows.size(),
		"rows": rows,
	}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f == null:
		_fails += 1
	else:
		f.store_string(JSON.stringify(data, "  "))
		f.close()
	print("MONSTERMANIFEST|RESULT %s (total=%d normal=%d elite=%d boss=%d final=%d fails=%d) out=%s" % [
		"PASS" if ok else "FAIL", rows.size(), int(counts.get("normal", 0)),
		int(counts.get("elite", 0)), int(counts.get("boss", 0)),
		int(counts.get("final", 0)), _fails, OUT])
	SaveSystem.reset_lobby_data()
	get_tree().quit(0 if ok else 1)


func _build_rows() -> void:
	for room in duel.ALL_ROOMS:
		if not (room is RoomData):
			continue
		var kind := String(room.kind)
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue
		var slots := _node_slots(room)
		if slots.is_empty():
			_fails += 1
			print("MONSTERMANIFEST|FAIL|no_node_slot|%s|duty=%s" % [room.name, String(room.duty)])
			continue
		var base_hp := int(room.hp)
		if base_hp <= 0 and room.archetype != null:
			base_hp = int(room.archetype.hp_base)
		var base_atk := int(room.atk)
		if base_atk <= 0 and room.archetype != null:
			base_atk = int(room.archetype.atk_base)
		if base_hp <= 0 or base_atk <= 0:
			_fails += 1
			print("MONSTERMANIFEST|FAIL|bad_base|%s|hp=%d|atk=%d" % [room.name, base_hp, base_atk])
			continue
		var hp_by_ria := {}
		var atk_by_ria := {}
		var rias: Array[int] = []
		for s in slots:
			var ria := int(s["ria"])
			if not rias.has(ria):
				rias.append(ria)
			var scale := _scale(room, ria)
			hp_by_ria[str(ria)] = int(round(float(base_hp) * float(scale["hp"])))
			atk_by_ria[str(ria)] = int(round(float(base_atk) * float(scale["atk"])))
		rias.sort()
		var gpath := ""
		if room.gimmick_script != null:
			gpath = String(room.gimmick_script.resource_path)
		var row := {
			"config_id": String(room.resource_path).get_file().get_basename(),
			"name": String(room.name),
			"room_path": String(room.resource_path),
			"act": int(room.act),
			"kind": kind,
			"final_boss": bool(room.final_boss),
			"duty": String(room.duty),
			"intent_cycle": _str_list(room.intent_cycle),
			"intent_ids": _intent_ids(room),
			"gimmick": gpath.get_file().get_basename() if gpath != "" else "none",
			"gimmick_path": gpath,
			"gimmick_trait": String(room.gimmick_params.get("trait", "")),
			"element": String(room.element),
			"attack_element": String(room.attack_element),
			"armor": int(room.armor),
			"hp_base": base_hp,
			"atk_base": base_atk,
			"hp_eff_by_ria": hp_by_ria,
			"atk_eff_by_ria": atk_by_ria,
			"nodes": slots,
			"ria_values": rias,
			"soft_rage_turn": _soft_rage(room),
			"counter_tags": _str_list(room.counter_tags),
			"mechanic_summary": String(room.mechanic_summary),
			"struct_ok": _struct_ok(room),
		}
		rows.append(row)


func _node_slots(room: RoomData) -> Array:
	var out: Array = []
	if bool(room.final_boss):
		out.append({"node": 0, "label": "final", "ria": int(duel.NODE_RIA_FINAL)})
		return out
	var act := clampi(int(room.act), 1, 3)
	var table: Dictionary = duel.NODE_RIA_TABLE.get(act, {})
	var duty := String(room.duty)
	match String(room.kind):
		"normal":
			for n in [1, 2, 4, 7]:
				var w: Dictionary = duel.RUN_NODES.NORMAL_WEIGHTS_BY_NODE.get(n, {})
				if int(w.get(duty, 0)) > 0:
					out.append({"node": n, "label": "normal_%s" % duty, "ria": int(table.get(n, -1))})
		"elite":
			for n in [5, 8]:
				if String(duel.RUN_NODES.ELITE_DUTY_BY_NODE.get(n, "")) == duty:
					out.append({"node": n, "label": "elite_%s" % duty, "ria": int(table.get(n, -1))})
		"boss":
			out.append({"node": 10, "label": "act_boss", "ria": int(table.get(10, -1))})
	for s in out:
		if int(s["ria"]) < 0:
			return []
	return out


func _scale(room: RoomData, ria: int) -> Dictionary:
	var a := clampi(int(room.act), 1, 3)
	return {
		"hp": pow(float(duel.BALANCE.ante_act_step_hp), a - 1) * pow(float(duel.BALANCE.ante_room_step_hp), ria),
		"atk": pow(float(duel.BALANCE.ante_act_step_atk), a - 1) * pow(float(duel.BALANCE.ante_room_step_atk), ria),
	}


func _intent_ids(room: RoomData) -> Array:
	var out: Array = []
	for it in room.intents:
		if it != null and String(it.id) != "" and not out.has(String(it.id)):
			out.append(String(it.id))
	out.sort()
	return out


func _soft_rage(room: RoomData) -> int:
	var kind := String(room.kind)
	if kind != "normal" and kind != "elite":
		return 0
	if int(room.enrage_start_turn) > 0:
		return int(room.enrage_start_turn)
	return 7 if kind == "normal" else 9


func _struct_ok(room: RoomData) -> bool:
	if bool(room.final_boss):
		return true
	if String(room.duty) == "none":
		return false
	if room.intent_cycle.is_empty():
		return false
	if room.counter_tags.size() < 2:
		return false
	if String(room.mechanic_summary).strip_edges() == "":
		return false
	return true


func _str_list(arr) -> Array:
	var out: Array = []
	for v in arr:
		out.append(String(v))
	return out


func _counts() -> Dictionary:
	var c := {"normal": 0, "elite": 0, "boss": 0, "final": 0}
	for r in rows:
		if bool(r.get("final_boss", false)):
			c["final"] = int(c["final"]) + 1
		else:
			var k := String(r.get("kind", ""))
			c[k] = int(c.get(k, 0)) + 1
	return c


func _node_ria_table() -> Dictionary:
	var out := {}
	for act in [1, 2, 3]:
		var row: Dictionary = duel.NODE_RIA_TABLE.get(act, {})
		var o := {}
		for n in [1, 2, 3, 4, 6, 7, 9]:
			o[str(n)] = int(row.get(n, -1))
		out[str(act)] = o
	out["final"] = int(duel.NODE_RIA_FINAL)
	return out
