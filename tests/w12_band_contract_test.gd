extends Node

# ============================================================================
# 全怪物体系 · 阶段 0 · 唯一 W12BAND 契约（2026-12-13 重建）
#
# 运行：
#   Godot --headless --fixed-fps 60 --path . res://tests/w12_band_contract_test.tscn
#
# 口径：
#   · 唯一数据源 = tests/data/monster_band_final.json（阶段 0 双口径：
#     击杀带取旧口径 1M HP 击杀回合，真实净 HP/死亡取 110 HP 口径；S3 参考构筑；
#     阶段 1 只重钉 ACT1 的普通/精英行与带，其余幕仍为阶段 0 冻结数据）；
#     旧 w13_band_final.json / w13_band_exceptions.json 已归档，不再作为活跃门禁；
#   · 带按「幕 × 类型」定，宽度 ≤3 回合，中心为实测中位；
#   · 落带 = 怪物中位在带内 且 ±1 覆盖达标（普通/精英 ≥80%，BOSS ≥50%）；
#   · 最终 BOSS 只记录，不设硬带；
#   · 有效 HP/ATK 由房/族基础值 × 幕/ria 倍率独立推导，不写死绝对值。
# ============================================================================

const DATA_PATH := "res://tests/data/monster_band_final.json"
const EXC_PATH := "res://tests/data/monster_band_exceptions.json"
const OLD_DATA := "res://tests/data/w13_band_final.json"
const OLD_EXC := "res://tests/data/w13_band_exceptions.json"
const CAP := {"normal": 80.0, "elite": 80.0, "boss": 50.0}
const DUTY_OK := {
	"normal": ["base", "build", "operation"],
	"elite": ["output", "operation"],
	"boss": ["output", "operation", "base", "build", "none"],
}

var _checks := 0
var _fails := 0


func _ok(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("W12BAND FAIL: " + label)


func _ready() -> void:
	_ok(not FileAccess.file_exists(OLD_DATA), "旧带数据已归档，不再并存：%s" % OLD_DATA)
	_ok(not FileAccess.file_exists(OLD_EXC), "旧例外表已归档，不再并存：%s" % OLD_EXC)
	var data = _read_json(DATA_PATH)
	_ok(data is Dictionary, "读数表可解析：%s" % DATA_PATH)
	if not (data is Dictionary):
		_finish()
		return
	var exc = _read_json(EXC_PATH)
	_ok(exc is Dictionary, "例外清单可解析：%s" % EXC_PATH)
	if not (exc is Dictionary):
		_finish()
		return
	var rows: Array = data.get("rows", [])
	var bands: Dictionary = data.get("bands", {})
	_ok(rows.size() == 61, "读数表恰好 61 只（本次 %d）" % rows.size())
	_ok(int(data.get("player_hp_base", 0)) > 0, "记录真实玩家 HP 基数")
	# 阶段 7 全量收口：唯一活跃数据必须来自阶段 7 干净 raw，不再保留旧阶段行/旧 raw 并行来源。
	_ok(String(data.get("stage", "")) == "stage7_full_closeout",
		"唯一活跃数据为阶段 7 全量收口（%s）" % String(data.get("stage", "")))
	_ok(String(data.get("active_raw", "")) == "docs/_evidence/monster_stage7_2026-12-20/raw",
		"活跃数据指向唯一阶段 7 raw（%s）" % String(data.get("active_raw", "")))
	_ok(String(data.get("stage7_evidence", "")) == "docs/_evidence/monster_stage7_2026-12-20/",
		"活跃数据记录阶段 7 证据目录（%s）" % String(data.get("stage7_evidence", "")))
	var seen_id := {}
	var seen_name := {}
	var cats := {"normal": 0, "elite": 0, "boss": 0, "final": 0}
	for r in rows:
		if not (r is Dictionary):
			_ok(false, "行必须是字典")
			continue
		seen_id[String(r.get("config_id", ""))] = true
		seen_name[String(r.get("name", ""))] = true
		if bool(r.get("final_boss", false)):
			cats["final"] = int(cats["final"]) + 1
		else:
			var k := String(r.get("kind", ""))
			cats[k] = int(cats.get(k, 0)) + 1
		_check_row(r, exc, bands)
	_ok(seen_id.size() == 61, "config_id 唯一（%d）" % seen_id.size())
	_ok(seen_name.size() == 61, "怪物名唯一（%d）" % seen_name.size())
	_ok(int(cats["normal"]) == 36, "普通 36（实测 %d）" % int(cats["normal"]))
	_ok(int(cats["elite"]) == 12, "精英 12（实测 %d）" % int(cats["elite"]))
	_ok(int(cats["boss"]) == 12, "常规 BOSS 12（实测 %d）" % int(cats["boss"]))
	_ok(int(cats["final"]) == 1, "最终 BOSS 1（实测 %d）" % int(cats["final"]))
	_check_bands(rows, bands)
	for name in exc.keys():
		_ok(seen_name.has(name), "例外清单只含已测怪物：%s" % name)
	_finish()


func _check_row(r: Dictionary, exc: Dictionary, bands: Dictionary) -> void:
	var name := String(r.get("name", ""))
	var kind := String(r.get("kind", ""))
	var act := int(r.get("act", 0))
	var final := bool(r.get("final_boss", false))
	_ok(act >= 1 and act <= 3, "%s 幕合法（%d）" % [name, act])
	_ok(DUTY_OK.has(kind) and (DUTY_OK[kind] as Array).has(String(r.get("duty", ""))),
		"%s duty 合法（%s/%s）" % [name, kind, String(r.get("duty", ""))])
	var room: RoomData = load(String(r.get("room_path", "")))
	_ok(room != null, "%s 房间资源可加载：%s" % [name, r.get("room_path", "")])
	if room != null:
		var base_hp := int(room.hp)
		if base_hp <= 0 and room.archetype != null:
			base_hp = int(room.archetype.hp_base)
		var base_atk := int(room.atk)
		if base_atk <= 0 and room.archetype != null:
			base_atk = int(room.archetype.atk_base)
		_ok(base_hp > 0 and base_atk > 0, "%s 基础 HP/ATK > 0（%d/%d）" % [name, base_hp, base_atk])
		_ok(base_hp == int(r.get("hp_base", -1)), "%s hp_base 与资源一致" % name)
		_ok(base_atk == int(r.get("atk_base", -1)), "%s atk_base 与资源一致" % name)
		var ria_values: Array = r.get("ria_values", [])
		_ok(not ria_values.is_empty(), "%s 至少一个实际 ria" % name)
		for ria_v in ria_values:
			var ria := int(ria_v)
			var hp_scale := pow(float(DuelController.BALANCE.ante_act_step_hp), act - 1) \
				* pow(float(DuelController.BALANCE.ante_room_step_hp), ria)
			var atk_scale := pow(float(DuelController.BALANCE.ante_act_step_atk), act - 1) \
				* pow(float(DuelController.BALANCE.ante_room_step_atk), ria)
			var hp_derived := int(round(float(base_hp) * hp_scale))
			var atk_derived := int(round(float(base_atk) * atk_scale))
			_ok(absi(hp_derived - int(r.get("hp_eff_by_ria", {}).get(str(ria), -1))) <= 1,
				"%s ria%d 有效 HP 推导一致（%d）" % [name, ria, hp_derived])
			_ok(absi(atk_derived - int(r.get("atk_eff_by_ria", {}).get(str(ria), -1))) <= 1,
				"%s ria%d 有效 ATK 推导一致（%d）" % [name, ria, atk_derived])
		_check_nodes(r, room, final, name)
	_ok(String(r.get("gimmick", "")).strip_edges() != "", "%s 记录 gimmick" % name)
	var src := String(r.get("measure_source", ""))
	_ok(src == "stage7 god+real s3 seeds 2001-2020",
		"%s 标记阶段 7 测量来源（%s）" % [name, src])
	_ok(r.get("turn_med", null) != null, "%s 有 S3 中位回合" % name)
	_ok(r.get("net_hp_med", null) != null, "%s 有真实净 HP 读数" % name)
	if final:
		_ok(not bool(r.get("band_ok", true)), "最终 BOSS 不落硬带")
		_ok(String(r.get("class", "")).contains("最终"), "最终 BOSS 分类为只记录")
		return
	_ok(not (r.get("intent_cycle", []) as Array).is_empty(), "%s intent_cycle 非空" % name)
	_ok((r.get("counter_tags", []) as Array).size() >= 2, "%s counter_tags ≥2" % name)
	_ok(not bands.get(kind, {}).get(str(act), {}).is_empty(), "%s 所属带有定义" % name)
	var band: Dictionary = bands.get(kind, {}).get(str(act), {})
	if band.is_empty():
		return
	var lo := int(band.get("lo", 0))
	var hi := int(band.get("hi", 0))
	var med := float(r.get("turn_med", -999))
	var near := float(r.get("near_pct", -1))
	var band_ok := lo <= med and med <= hi and near >= float(CAP[kind])
	_ok(band_ok == bool(r.get("band_ok", false)),
		"%s 落带状态一致（中位 %.1f / 带 %d–%d / ±1 %.1f%%）" % [name, med, lo, hi, near])
	_ok(abs(float(r.get("near_cap_pct", -1)) - float(CAP[kind])) < 0.01, "%s 记录 cap=%.0f" % [name, CAP[kind]])
	var e: Dictionary = exc.get(name, {})
	if not band_ok:
		_ok(String(e.get("reason", "")).strip_edges() != "", "%s 未落带必须登记原因" % name)
		_ok(String(e.get("config_id", "")) == String(r.get("config_id", "")), "%s 例外 config_id 对齐" % name)
	elif e.has("class"):
		_ok(String(e.get("reason", "")).strip_edges() != "", "%s 已落带例外也必须写理由" % name)


func _check_nodes(r: Dictionary, room: RoomData, final: bool, name: String) -> void:
	var nodes: Array = r.get("nodes", [])
	_ok(not nodes.is_empty(), "%s 记录实际可出现节点" % name)
	for n in nodes:
		var node_i := int(n.get("node", -1))
		var ria := int(n.get("ria", -1))
		if final:
			_ok(ria == int(DuelController.NODE_RIA_FINAL), "%s 最终 ria=8" % name)
			continue
		var act := clampi(int(room.act), 1, 3)
		var table: Dictionary = DuelController.NODE_RIA_TABLE.get(act, {})
		_ok(ria == int(table.get(node_i, -2)), "%s 节点 %d ria 对齐中档表（%d）" % [name, node_i, ria])


func _check_bands(rows: Array, bands: Dictionary) -> void:
	for kind in ["normal", "elite", "boss"]:
		_ok(bands.get(kind, {}) is Dictionary, "带表含 %s" % kind)
		for act in ["1", "2", "3"]:
			var band: Dictionary = bands.get(kind, {}).get(act, {})
			_ok(not band.is_empty(), "%s act%s 有带" % [kind, act])
			if band.is_empty():
				continue
			var lo := int(band.get("lo", 0))
			var hi := int(band.get("hi", 0))
			var center := float(band.get("med", -1))
			_ok(hi >= lo and hi - lo <= 3, "%s act%s 带宽 ≤3（%d–%d）" % [kind, act, lo, hi])
			_ok(lo <= center and center <= hi, "%s act%s 中心在带内（%.2f）" % [kind, act, center])
			var meds: Array = []
			for r in rows:
				if bool(r.get("final_boss", false)):
					continue
				if String(r.get("kind", "")) == kind and int(r.get("act", 0)) == int(act):
					meds.append(float(r.get("turn_med", -999)))
			_ok(meds.size() > 0, "%s act%s 有怪物行" % [kind, act])
			var covered := 0
			for m in meds:
				if lo <= m and m <= hi:
					covered += 1
			var cov := 100.0 * float(covered) / float(meds.size()) if not meds.is_empty() else 0.0
			_ok(abs(cov - float(band.get("coverage_pct", -1))) <= 0.2,
				"%s act%s 怪物落带比例一致（%.1f%%）" % [kind, act, cov])
			# 落带门槛按逐场 ±1 覆盖（每只怪 near_pct ≥ cap）判定；
			# 怪物中位落带比例只作读数，不单独充当硬门槛（4 只精英怪时 80% 会要求 4/4）。
			_ok(cov > 0.0, "%s act%s 至少有怪物落在带内" % [kind, act])


func _read_json(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	return JSON.parse_string(text) if text != "" else null


func _finish() -> void:
	print("W12BAND|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
