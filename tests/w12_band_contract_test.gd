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
const STAGE9_POLICY := "res://tests/data/stage9_b_policy.json"
const STAGE9_SCOPE := "res://tests/data/stage9_scope_baseline.json"
const STAGE9_ARCHIVE := "res://docs/_evidence/monster_stage9_2026-12-23/archive_stage7_active.json"
const STAGE5_POLICY := "res://tests/data/act1_2_3_boss_stage5_policy.json"
const STAGE4_POLICY := "res://tests/data/act2_3_elite_stage4_policy.json"
const STAGE6_POLICY := "res://tests/data/final_boss_stage6_policy.json"
const TARGET_IDS := [
	"whispering_cultist", "manic_elementalist", "nameless_void", "scale_inquisitor",
	"a3_elite_trickster_dark", "a3_elite_warden_light", "annihilation_lord", "final_watcher",
	"grand_inquisitor", "shattered_king", "abyss_watcher", "hero_shadow",
]
const EXPECTED_SCOPE := {
	"act2_boss": ["whispering_cultist", "manic_elementalist", "nameless_void", "scale_inquisitor"],
	"act3_elite": ["a3_elite_trickster_dark", "a3_elite_warden_light", "annihilation_lord", "final_watcher"],
	"act3_boss": ["grand_inquisitor", "shattered_king", "abyss_watcher"],
	"final_boss": ["hero_shadow"],
}
const ShadowG = preload("res://scripts/battle/gimmicks/shadow_projection_gimmick.gd")

class LockHud extends RefCounted:
	func _log(_s: String) -> void:
		pass
	func _popup(_s: String, _c, _p) -> void:
		pass
	func _refresh_meta() -> void:
		pass
	func _enemy_sprite_anchor() -> Vector2:
		return Vector2.ZERO
	func set_enemy_art(_t, _s) -> void:
		pass

class LockCtrl extends RefCounted:
	var hud := LockHud.new()
	var grid: Array = []
	var grid_elem: Array = []
	var peaceful_win := false
	var resolve_calls := 0
	var enemy_hp := 100
	var enemy_hp_max := 500
	var enemy_intent: Dictionary = {}
	var boss_atk_mult := 1.0
	var enemy_extra_attacks: Array = []
	var enemy_attack_poison := 0
	var enemy_attack_pierce_pct := 0.0
	var enemy_self_damage_after := 0
	var pending_jam_reel := -1
	var pending_lock_reel := -1
	var pending_steal_reel := -1
	var pending_chaos := false
	var pending_auto_stop := false
	var pending_confuse_reel := -1
	var pending_attune := false
	var confused_cols: Array = []
	var pending_interf_types: Array = []
	var frozen_cols: Array = []
	var player_frost := 0
	var debuffs := {}
	func resolve_peaceful_win() -> void:
		resolve_calls += 1
		peaceful_win = true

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
	_ok(String(data.get("stage", "")) == "stage9_b_closeout",
		"唯一活跃数据为阶段 9B 收口（%s）" % String(data.get("stage", "")))
	_ok(String(data.get("active_raw", "")) == "docs/_evidence/monster_stage9_2026-12-23/raw",
		"活跃数据指向唯一阶段 9 raw（%s）" % String(data.get("active_raw", "")))
	_ok(String(data.get("stage9_evidence", "")) == "docs/_evidence/monster_stage9_2026-12-23/",
		"活跃数据记录阶段 9 证据目录（%s）" % String(data.get("stage9_evidence", "")))
	_ok(String(data.get("stage7_evidence", "")) == "docs/_evidence/monster_stage7_2026-12-20/",
		"活跃数据保留历史阶段 7 证据记录")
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
	_check_stage9_policy(data, rows)
	_check_scope(data, rows)
	_check_hp_limits(rows)
	_check_locked_final_boss(rows)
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
	_ok(src == "stage9 god+real s3 seeds 2001-2020",
		"%s 标记阶段 9 测量来源（%s）" % [name, src])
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


func _sorted_strings(a: Array) -> Array:
	var out: Array = []
	for v in a:
		out.append(String(v))
	out.sort()
	return out


func _deep_eq(x, y) -> bool:
	if x is Dictionary and y is Dictionary:
		if x.size() != y.size():
			return false
		for k in x.keys():
			if not y.has(k) or not _deep_eq(x[k], y[k]):
				return false
		return true
	if x is Array and y is Array:
		if x.size() != y.size():
			return false
		for i in x.size():
			if not _deep_eq(x[i], y[i]):
				return false
		return true
	if (x is int or x is float) and (y is int or y is float):
		return abs(float(x) - float(y)) <= 0.000001
	return x == y


func _same_except(a: Dictionary, b: Dictionary, skip: Array) -> bool:
	var ka: Array = []
	var kb: Array = []
	for k in a.keys():
		if not skip.has(k):
			ka.append(k)
	for k in b.keys():
		if not skip.has(k):
			kb.append(k)
	if ka.size() != kb.size():
		return false
	for k in ka:
		if not b.has(k) or not _deep_eq(a[k], b[k]):
			return false
	return true


func _sha_text(s: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(s.to_utf8_buffer())
	return ctx.finish().hex_encode()


func _file_text_lf(res_path: String) -> String:
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt.replace("\r\n", "\n")


func _strip_allowed_lines(txt: String) -> String:
	var keep := PackedStringArray()
	for line in txt.split("\n"):
		if line.begins_with("gimmick_params = ") or line.begins_with("mechanic_summary = "):
			continue
		keep.append(line)
	return "\n".join(keep)


func _walk_res_files(res_dir: String, out: Array) -> void:
	var d := DirAccess.open(res_dir)
	if d == null:
		return
	d.list_dir_begin()
	var n := d.get_next()
	while n != "":
		if n != "." and n != "..":
			var full := res_dir.path_join(n)
			if d.current_is_dir():
				_walk_res_files(full, out)
			else:
				out.append(full)
		n = d.get_next()
	d.list_dir_end()


func _check_stage9_policy(data: Dictionary, rows: Array) -> void:
	var policy = _read_json(STAGE9_POLICY)
	_ok(policy is Dictionary, "9B 政策可解析：%s" % STAGE9_POLICY)
	if not (policy is Dictionary):
		return
	_ok(String(policy.get("stage", "")) == "stage9_b_policy", "9B 政策 stage=stage9_b_policy")
	var ud: Dictionary = policy.get("user_decision", {})
	_ok(String(policy.get("selected_option", "")) == "B", "9B 用户裁决 B")
	_ok(ud.get("target_option") == "B" and policy.get("selected_option") == "B", "9B 目标选项 B 锁定")
	_ok(ud.get("a2_target") == false and policy.get("a2_target") == false, "9B A2 不设目标（只记录）")
	_ok(policy.get("measurement", {}).get("a2_record_only") == true and not (policy.get("target_lower_bounds", {}) as Dictionary).has("a2"), "9B A2 仅记录、无 A2 目标门槛")
	_ok(ud.get("keep_final_boss_0_21") == true and policy.get("keep_final_boss_0_21") == true, "9B 最终 BOSS 0.21 保持")
	var want_bounds := {
		"act1_normal": 100.0, "act1_elite": 100.0, "act1_boss": 100.0,
		"act2_normal": 100.0, "act2_elite": 90.0, "act2_boss": 45.0,
		"act3_normal": 100.0, "act3_elite": 30.0, "act3_boss": 35.0,
		"final_boss": 50.0,
	}
	_ok(_deep_eq(policy.get("target_lower_bounds", {}), want_bounds), "9B 目标下限表完整且为 B 验收线")
	_ok(int(policy.get("scope_config_count", 0)) == 12, "9B 受调范围恰好 12 只")
	_ok(_deep_eq(policy.get("scope", {}), EXPECTED_SCOPE), "9B 受调范围精确为 12 只目标")
	var locked: Dictionary = policy.get("locked", {})
	var locked_all := locked.size() >= 7
	for k in locked.keys():
		if not bool(locked[k]):
			locked_all = false
	_ok(locked_all, "9B 锁定项全部为 true（玩家/ria/商店遗物奖励装备房间Draft治疗护盾/0.21/P3放下武器/三路和解/1HP钳制）")
	var meas: Dictionary = policy.get("measurement", {})
	_ok(String(meas.get("build", "")) == "s3" and String(meas.get("caliber", "")) == "real"
		and int(meas.get("player_hp_base", 0)) == 110, "9B 量测口径 S3 real 110 HP")
	var want_seeds: Array = []
	for i in range(2001, 2021):
		want_seeds.append(i)
	_ok(_deep_eq(meas.get("seeds", []), want_seeds), "9B 量测种子 2001–2020")
	_ok(_deep_eq(meas.get("clear_terminals", []), ["WON", "WON_PEACE"]), "9B 通关口径 WON+WON_PEACE")

	var raw_path := "res://%s/s3_real_actall.json" % String(data.get("active_raw", ""))
	var raw = _read_json(raw_path)
	_ok(raw is Dictionary, "9B 政策读取阶段 9 唯一 s3_real raw：%s" % raw_path)
	if not (raw is Dictionary):
		return
	var raw_rows: Array = raw.get("rows", [])
	_ok(raw_rows.size() == 1460, "9B s3_real raw 行数 1460（实测 %d）" % raw_rows.size())
	_ok(String(raw.get("build", "")) == "s3" and String(raw.get("caliber", "")) == "real", "9B raw build/caliber 对齐")
	var seed_ok := true
	var groups := {}
	for r in raw_rows:
		var sd := int(r.get("seed", -1))
		if sd < 2001 or sd > 2020:
			seed_ok = false
		var seg := "final_boss" if bool(r.get("final_boss", false)) else "act%d_%s" % [int(r.get("act", 0)), String(r.get("kind", ""))]
		if not groups.has(seg):
			groups[seg] = {"n": 0, "clear": 0}
		groups[seg]["n"] = int(groups[seg]["n"]) + 1
		if String(r.get("terminal", "")) in ["WON", "WON_PEACE"]:
			groups[seg]["clear"] = int(groups[seg]["clear"]) + 1
	_ok(seed_ok, "9B raw 所有样本种子均在 2001–2020（不换种子/不删样本）")
	var bounds: Dictionary = policy.get("target_lower_bounds", {})
	for seg in want_bounds.keys():
		if not groups.has(seg) or int(groups[seg]["n"]) <= 0:
			_ok(false, "9B 政策段位 %s 缺样本" % seg)
			continue
		var n := int(groups[seg]["n"])
		var clear := int(groups[seg]["clear"])
		var rate := 100.0 * float(clear) / float(n)
		var bound := float(bounds.get(seg, 999.0))
		_ok(rate + 0.0001 >= bound,
			"9B 政策段位 %s 通关率 %.2f%%（%d/%d）>= 下限 %.1f%%" % [seg, rate, clear, n, bound])
	# 目标配置须存在且每只 ≥20 场
	var by_cfg := {}
	for r in raw_rows:
		var cid := String(r.get("config_id", ""))
		by_cfg[cid] = int(by_cfg.get(cid, 0)) + 1
	for cid in TARGET_IDS:
		_ok(int(by_cfg.get(cid, 0)) >= 20, "9B 目标 %s S3 真实样本 ≥20（%d）" % [cid, int(by_cfg.get(cid, 0))])


func _check_scope(data: Dictionary, rows: Array) -> void:
	var scope = _read_json(STAGE9_SCOPE)
	_ok(scope is Dictionary, "9B scope 基线可解析：%s" % STAGE9_SCOPE)
	if not (scope is Dictionary):
		return
	_ok(String(scope.get("base_commit", "")) == "129f28f5", "scope 基线源自阶段 9A 收口提交 129f28f5")
	_ok(int(scope.get("immutable_count", 0)) == 769 and int(scope.get("target_room_count", 0)) == 12,
		"scope 基线 769 不可变 + 12 目标房间")
	var imm: Dictionary = scope.get("immutable_files", {})
	var target_rooms: Dictionary = scope.get("target_rooms", {})
	var mismatches := {}
	for p in imm.keys():
		var cur := _sha_text(_file_text_lf("res://" + String(p)))
		if cur != String(imm[p]):
			var g := String(p).split("/")[0]
			if not mismatches.has(g):
				mismatches[g] = []
			mismatches[g].append(String(p))
			push_error("W12BAND SCOPE FAIL: immutable gameplay file changed: " + String(p))
	for g in ["autoload", "scripts", "resources", "scenes", "project.godot"]:
		var bad: Array = mismatches.get(g, [])
		_ok(bad.is_empty(), "scope 不可变 %s 与基线逐字节一致（mismatch=%d %s）" % [g, bad.size(), str(bad.slice(0, 4))])
	# 目录文件集合不得增删（捕获新增玩家侧/非目标脚本资源）
	for dname in ["autoload", "scripts", "resources", "scenes"]:
		var disk: Array = []
		_walk_res_files("res://" + dname, disk)
		var disk_rel := {}
		for p in disk:
			disk_rel[String(p).trim_prefix("res://")] = true
		var expected := {}
		# 基线：不可变文件 + 12 目标房间都位于这些目录
		for p in imm.keys():
			if String(p).begins_with(dname + "/"):
				expected[String(p)] = true
		for p in target_rooms.keys():
			if String(p).begins_with(dname + "/"):
				expected[String(p)] = true
		var extra: Array = []
		var missing: Array = []
		for p in disk_rel.keys():
			if not expected.has(p):
				extra.append(p)
		for p in expected.keys():
			if not disk_rel.has(p):
				missing.append(p)
		extra.sort()
		missing.sort()
		_ok(extra.is_empty() and missing.is_empty(),
			"scope 深度目录 %s 无新增/缺失文件（extra=%s missing=%s）" % [dname, str(extra.slice(0, 4)), str(missing.slice(0, 4))])
	# 12 目标房间只允许 gimmick_params / mechanic_summary 两行变化
	var bad_rooms: Array = []
	for p in target_rooms.keys():
		var cur_txt := _file_text_lf("res://" + String(p))
		var stripped_hash := _sha_text(_strip_allowed_lines(cur_txt))
		if stripped_hash != String(target_rooms[p].get("stripped_sha256", "")):
			bad_rooms.append(String(p))
			push_error("W12BAND SCOPE FAIL: target room changed outside allowed lines: " + String(p))
	_ok(bad_rooms.is_empty(), "scope 12 目标房间仅 gimmick_params/mechanic_summary 可变（违规=%s）" % str(bad_rooms))

	# 活跃数据与阶段 7 归档对比
	var arch = _read_json(STAGE9_ARCHIVE)
	_ok(arch is Dictionary, "scope 阶段 7 活跃归档可解析：%s" % STAGE9_ARCHIVE)
	if not (arch is Dictionary):
		return
	var arch_rows_arr: Array = arch.get("data", {}).get("rows", [])
	var arch_by := {}
	for r in arch_rows_arr:
		arch_by[String(r.get("config_id", ""))] = r
	var cur_by := {}
	for r in rows:
		cur_by[String(r.get("config_id", ""))] = r
	_ok(arch_by.size() == 61, "scope 阶段 7 归档 61 行")
	var non_target_bad: Array = []
	for cid in cur_by.keys():
		if TARGET_IDS.has(cid):
			continue
		if not arch_by.has(cid):
			non_target_bad.append(cid)
		elif not _same_except(cur_by[cid], arch_by[cid], ["measure_source"]):
			non_target_bad.append(cid)
			push_error("W12BAND SCOPE FAIL: non-target active row changed: " + cid)
	_ok(non_target_bad.is_empty(), "scope 非目标 49 行活跃数据与阶段 7 归档一致（除 measure_source；违规=%s）" % str(non_target_bad))
	# 基础 HP/ATK/甲不得变化（目标也不允许用基础血量/护甲调值）
	var base_bad: Array = []
	for cid in TARGET_IDS:
		if not cur_by.has(cid) or not arch_by.has(cid):
			base_bad.append(cid)
			continue
		for k in ["hp_base", "atk_base", "armor"]:
			if int(cur_by[cid].get(k, -999)) != int(arch_by[cid].get(k, -998)):
				base_bad.append("%s.%s" % [cid, k])
				push_error("W12BAND SCOPE FAIL: target base stat changed: %s.%s" % [cid, k])
	_ok(base_bad.is_empty(), "scope/HP 12 目标基础 HP/ATK/甲与阶段 7 归档一致（违规=%s）" % str(base_bad))


func _check_hp_limits(rows: Array) -> void:
	var p5 = _read_json(STAGE5_POLICY)
	var p4 = _read_json(STAGE4_POLICY)
	var p6 = _read_json(STAGE6_POLICY)
	_ok(p5 is Dictionary and p4 is Dictionary and p6 is Dictionary, "HP 过线策略文件可解析（stage4/5/6）")
	if not (p5 is Dictionary and p4 is Dictionary and p6 is Dictionary):
		return
	var limits := {}
	for id in p5.get("hp_limits", {}).keys():
		limits[String(id)] = int(p5["hp_limits"][id])
	for id in p4.get("hp_limits", {}).keys():
		limits[String(id)] = int(p4["hp_limits"][id])
	limits["hero_shadow"] = int(p6.get("final_boss", {}).get("hp_new", -1))
	_ok(int(limits.get("hero_shadow", -1)) == 535, "HP 过线 最终 BOSS 上限固定 535")
	var row_by := {}
	for r in rows:
		row_by[String(r.get("config_id", ""))] = r
	for cid in TARGET_IDS:
		var limit := int(limits.get(cid, -1))
		var row: Dictionary = row_by.get(cid, {})
		var row_hp := int(row.get("hp_base", -1))
		var room_path := String(row.get("room_path", ""))
		var room: RoomData = load(room_path) if room_path != "" else null
		var room_hp := int(room.hp) if room != null else -1
		_ok(limit > 0 and row_hp > 0 and room_hp > 0,
			"HP 过线 %s 策略上限/基础 HP 可读（limit=%d row=%d room=%d）" % [cid, limit, row_hp, room_hp])
		_ok(limit > 0 and row_hp <= limit and room_hp <= limit,
			"HP 过线 %s 基础 HP row=%d room=%d <= 上限 %d（不得用加 HP 拖长中位）" % [cid, row_hp, room_hp, limit])


func _new_p3_gimmick():
	var g = ShadowG.new()
	g._phase2 = true
	g._phase3 = true
	return g


func _check_locked_final_boss(rows: Array) -> void:
	var policy = _read_json(STAGE6_POLICY)
	_ok(policy is Dictionary, "最终 BOSS 阶段 6 策略可解析")
	if not (policy is Dictionary):
		return
	var fb: Dictionary = policy.get("final_boss", {})
	_ok(int(fb.get("hp_new", 0)) == 535 and int(fb.get("atk", 0)) == 30 and int(fb.get("armor", 0)) == 40,
		"锁定 最终 BOSS 基础值 hp535/atk30/armor40")
	_ok(abs(float(fb.get("p1_p2_damage_mult", 0.0)) - 0.21) <= 0.000001, "锁定 最终 BOSS P1/P2 系数 0.21（策略）")
	_ok(abs(float(ShadowG.P1_P2_DAMAGE_MULT) - 0.21) <= 0.000001,
		"锁定 最终 BOSS P1_P2_DAMAGE_MULT == 0.21（实测 %s）" % str(ShadowG.P1_P2_DAMAGE_MULT))
	var room: RoomData = load("res://resources/rooms/hero_shadow.tres")
	_ok(room != null, "锁定 最终 BOSS 房间可加载")
	if room != null:
		_ok(int(room.hp) == 535 and int(room.atk) == 30 and int(room.armor) == 40, "锁定 最终 BOSS 房间 535/30/40")
		var gp: Dictionary = room.gimmick_params
		_ok(abs(float(gp.get("phase2_hp_ratio", 0.0)) - 0.66) <= 0.000001 and abs(float(gp.get("phase3_hp_ratio", 0.0)) - 0.2) <= 0.000001,
			"锁定 最终 BOSS 阈值 66%/20%")
		_ok(int(gp.get("projection_every", 0)) == 2, "锁定 最终 BOSS 投影节律 2")
		_ok(abs(float(gp.get("mirror_base_per", 0.0)) - 0.008) <= 0.000001, "9B 最终 BOSS 镜像加成 0.8%（允许的怪物侧调值）")
		_ok(String(room.gimmick_script.resource_path).ends_with("shadow_projection_gimmick.gd"), "锁定 最终 BOSS gimmick 脚本")
	# P3 放下武器 + 1 HP 血锁
	var ctrl := LockCtrl.new()
	var g = _new_p3_gimmick()
	ctrl.enemy_hp = 100
	ctrl.enemy_hp_max = 500
	ctrl.boss_atk_mult = 1.5
	ctrl.enemy_extra_attacks = ["extra"]
	ctrl.enemy_attack_poison = 9
	ctrl.enemy_attack_pierce_pct = 0.5
	ctrl.enemy_self_damage_after = 9
	g.on_turn_begin(ctrl)
	var it: Dictionary = ctrl.enemy_intent
	_ok(String(it.get("type", "")) == "none" and bool(it.get("peace", false)) and int(it.get("value", -1)) == 0,
		"锁定 P3 放下武器：和平 none 意图（%s）" % str(it))
	_ok(abs(float(ctrl.boss_atk_mult) - 1.0) <= 0.000001 and ctrl.enemy_extra_attacks.is_empty()
		and int(ctrl.enemy_attack_poison) == 0 and abs(float(ctrl.enemy_attack_pierce_pct)) <= 0.000001
		and int(ctrl.enemy_self_damage_after) == 0,
		"锁定 P3 无追加攻击/毒针/穿透/自损、伤害倍率归 1")
	# 跨阈值致死：先进入 P3 再钳 1，不能直接击杀绕过和解
	var ctrl2 := LockCtrl.new()
	ctrl2.enemy_hp_max = 200
	ctrl2.enemy_hp = 0
	ctrl2.enemy_extra_attacks = ["extra"]
	ctrl2.pending_jam_reel = 1
	var g2 = ShadowG.new()
	g2._phase2 = true
	g2._phase3 = false
	g2.sync_phase_before_clamp(ctrl2)
	_ok(bool(g2._phase3) and int(ctrl2.enemy_hp) == 1, "锁定 跨阈值进 P3 并钳 1 HP（phase3=%s hp=%d）" % [str(g2._phase3), int(ctrl2.enemy_hp)])
	ctrl2.enemy_hp = 0
	g2.on_damaged(ctrl2, 9999)
	_ok(int(ctrl2.enemy_hp) == 1 and int(g2.hp_floor(ctrl2)) == 1,
		"锁定 P3 1 HP 钳制（实测 hp=%d floor=%d）" % [int(ctrl2.enemy_hp), int(g2.hp_floor(ctrl2))])
	var g3 = ShadowG.new()
	var ctrl3 := LockCtrl.new()
	ctrl3.enemy_hp_max = 200
	ctrl3.enemy_hp = 150
	_ok(int(g3.hp_floor(ctrl3)) == -1, "锁定 最终 BOSS 非 P3 无血锁（hp_floor=-1）")
	# 三路和解：有效三连 / 任意治疗符号 / heal_potion·purify_potion 实际消耗
	var fire = load("res://resources/symbols/fire_slash.tres")
	var ice = load("res://resources/symbols/ice_shot.tres")
	var heal = load("res://resources/symbols/heal.tres")
	# 无效格：不同符号且非治疗
	var c_bad := LockCtrl.new()
	c_bad.grid = [[fire], [fire], [ice]]
	c_bad.grid_elem = [["fire"], ["fire"], ["ice"]]
	var g_bad = _new_p3_gimmick()
	g_bad.on_turn_resolved(c_bad)
	_ok(not c_bad.peaceful_win and int(c_bad.resolve_calls) == 0, "锁定 和解：非三连/非治疗/未用消耗品不结算")
	# 路 1 有效三连
	var c_tri := LockCtrl.new()
	c_tri.grid = [[fire], [fire], [fire]]
	c_tri.grid_elem = [["fire"], ["fire"], ["fire"]]
	var g_tri = _new_p3_gimmick()
	g_tri.on_turn_resolved(c_tri)
	_ok(c_tri.peaceful_win and int(c_tri.resolve_calls) == 1, "锁定 和解路 1：有效三连结算")
	g_tri.on_turn_resolved(c_tri)
	_ok(int(c_tri.resolve_calls) == 1, "锁定 和解幂等：有效三连重复入口只结算 1 次")
	# 路 2 任意治疗符号
	var c_heal := LockCtrl.new()
	c_heal.grid = [[heal], [fire], [ice]]
	c_heal.grid_elem = [["holy"], ["fire"], ["ice"]]
	var g_heal = _new_p3_gimmick()
	g_heal.on_turn_resolved(c_heal)
	_ok(c_heal.peaceful_win and int(c_heal.resolve_calls) == 1, "锁定 和解路 2：任意治疗符号结算")
	# 路 3a heal_potion（仅实际消耗回调，且非道具不触发）
	var c_hp := LockCtrl.new()
	c_hp.grid = [[fire], [fire], [ice]]
	var g_hp = _new_p3_gimmick()
	g_hp.on_consumable_used(c_hp, "heal", "greater_heal_potion")
	_ok(not c_hp.peaceful_win and int(c_hp.resolve_calls) == 0, "锁定 和解路 3：非 heal_potion/purify_potion 不触发")
	g_hp.on_consumable_used(c_hp, "heal", "heal_potion")
	_ok(c_hp.peaceful_win and int(c_hp.resolve_calls) == 1, "锁定 和解路 3a：heal_potion 实际消耗结算")
	# 路 3b purify_potion
	var c_pp := LockCtrl.new()
	c_pp.grid = [[fire], [fire], [ice]]
	var g_pp = _new_p3_gimmick()
	g_pp.on_consumable_used(c_pp, "purify", "purify_potion")
	_ok(c_pp.peaceful_win and int(c_pp.resolve_calls) == 1, "锁定 和解路 3b：purify_potion 实际消耗结算")
	# 非 P3 不和解
	var c_np := LockCtrl.new()
	c_np.grid = [[fire], [fire], [fire]]
	var g_np = ShadowG.new()
	g_np._phase2 = false
	g_np._phase3 = false
	g_np.on_consumable_used(c_np, "heal", "heal_potion")
	g_np.on_turn_resolved(c_np)
	_ok(not c_np.peaceful_win and int(c_np.resolve_calls) == 0, "锁定 非 P3 不触发和解/血锁")

func _read_json(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	return JSON.parse_string(text) if text != "" else null


func _finish() -> void:
	print("W12BAND|RESULT %s (checks=%d fails=%d)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
