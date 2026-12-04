extends "res://tests/smoke_root.gd"

# ============================================================================
# H5 六改造技能数值采集（2026-11-30；2026-12-03 扩样本；只记录，不调平衡）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/h5_control_skills_probe_test.tscn
#
# 固定场景（D1）：房间 a2_brute_dark、构筑 iron_sword + battle_axe、
# 每次只装备一个被测技能、入口 HP=100、停轮与消耗策略沿用 smoke_root。
# 记录（D2）：直接伤害、技能自身伤害、状态命中次数、DoT 兑现、减攻兑现、
# 击杀回合、承伤、死亡点。只打印数据表；不修改任何数值。
# 同稀有度对照（D3）只给同种子配对差值（中位 + 极值），不取平均掩盖分布。
# 2026-12-03 扩样本：对照集 4 → 全部 13 条攻击类技能（symbol.kind=damage/special）；
# ember/ignite 及其 4 条配对对照扩到 12 种子，其余保持 6；配对行追加方向计数
# neg/zero/pos 与样本数 n（方向一致性判据）。
# ============================================================================

const IRON_SWORD := "res://resources/weapon_templates/iron_sword.tres"
const BATTLE_AXE := "res://resources/weapon_templates/battle_axe.tres"
const ROOM := "res://resources/rooms/a2_brute_dark.tres"
const ENTRY_HP := 100
const TURN_CAP := 80
const BATTLE_DEADLINE_MS := 90000
const SEEDS := [20261211, 20261212, 20261213, 20261214, 20261215, 20261216]
# 扩样本复测（2026-12-03）：ember/ignite 及其配对对照扩到 12 种子，其余保持 6。
const EXTRA_SEEDS := [20261217, 20261218, 20261219, 20261220, 20261221, 20261222]
const SEED12 := ["ember", "ignite", "venom_bolt", "radiant_lance", "magic_bolt", "flame_mark"]

const SKILL_DIR := "res://resources/skills/"
const CONTROLS := ["chill", "ignite", "blight", "ember", "holy_sear", "shadow_curse"]
# 对照集扩到全部攻击类技能（symbol.kind = damage / special，共 13 条）；
# 有状态的对照同样按其自身资源结算，不做特殊处理。
const COMPARATORS := [
	"abyssal_nova", "ember_spark", "flame_mark", "frost_shard", "glacier_spear",
	"holy_verdict", "magic_bolt", "meteor_judgment", "plague_orb", "radiant_lance",
	"shadow_bolt", "stone_shot", "venom_bolt",
]
const PAIRS := [
	["chill", "venom_bolt"], ["chill", "radiant_lance"],
	["ignite", "venom_bolt"], ["ignite", "radiant_lance"],
	["blight", "magic_bolt"], ["blight", "flame_mark"],
	["ember", "magic_bolt"], ["ember", "flame_mark"],
	["holy_sear", "magic_bolt"], ["holy_sear", "flame_mark"],
	["shadow_curse", "magic_bolt"], ["shadow_curse", "flame_mark"],
]

var _battle_t0 := 0
var _data := {}   # skill -> {seed -> metrics}


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var duel: DuelController = await _boot()
	if duel == null:
		print("H5|RESULT FAIL (boot)")
		get_tree().quit(2)
		return
	duel.demo_config.enabled = false

	var skills: Array = []
	skills.append_array(CONTROLS)
	skills.append_array(COMPARATORS)
	for sid in skills:
		_data[sid] = {}
		for s in _seeds_for(String(sid)):
			await _fight(duel, String(sid), int(s))
		_print_skill_summary(String(sid))
	_print_pairs()

	print("H5|RESULT %s (skills=%d battles=%d checks=%d fails=%d)" % [
		"PASS" if _fails == 0 else "FAIL", skills.size(),
		_battle_count(), _checks, _fails])
	SaveSystem.reset_lobby_data()
	get_tree().quit(1 if _fails > 0 else 0)


func _seeds_for(sid: String) -> Array:
	var out: Array = SEEDS.duplicate()
	if SEED12.has(sid):
		out.append_array(EXTRA_SEEDS)
	return out


func _battle_count() -> int:
	var n := 0
	for sid in _data:
		n += (_data[sid] as Dictionary).size()
	return n


func _common_seeds(a: String, b: String) -> Array:
	var out: Array = []
	for s in _data[a].keys():
		if (_data[b] as Dictionary).has(s):
			out.append(s)
	out.sort()
	return out


func _deadline_hit() -> bool:
	return Time.get_ticks_msec() - _battle_t0 > BATTLE_DEADLINE_MS


func _fight(duel: DuelController, sid: String, s: int) -> void:
	var skill_path := SKILL_DIR + sid + ".tres"
	# 探针种子走产品入口：构建（含 _confirm_loadout）派生特殊房/Draft 随机流。
	duel.forced_run_seed = s
	_setup_build(duel, skill_path)
	var room: RoomData = load(ROOM)
	if room == null:
		_check(false, "场景房间可加载 %s" % ROOM)
		return
	duel.ROOMS.clear()
	duel.ROOMS.append(room)
	duel.player_hp_max = ENTRY_HP
	duel.player_hp = ENTRY_HP
	duel.player_shield = 0
	duel.gold = 0
	duel.charge_points = 0
	duel.player_status.clear()
	duel.player_buffs.clear()
	duel.damage_ledger.begin(0, 0)
	seed(s)
	duel.start_room_data(room, 0, 0, false)
	duel.combat.presentation_begin_run()
	_battle_t0 = Time.get_ticks_msec()
	var skill_src := "skill:" + sid
	var skill_res = load(skill_path)
	var applies_status: bool = skill_res != null \
		and String(skill_res.get("on_hit_status")) != "" \
		and int(skill_res.get("on_hit_status_stacks")) > 0
	var taken0 := int(duel._telemetry.damage_taken)

	var turns := 0
	var dmg_total := 0.0
	var skill_total := 0.0
	var status_hits := 0
	var dot_total := 0.0
	var atk_down_total := 0.0
	var taken_total := 0
	var stuck := ""
	var kill_turn := -1
	var death_turn := -1

	while turns < TURN_CAP:
		if duel.game_state != DuelController.FlowState.PLAYING:
			break
		_auto_consume(duel)
		var intent_type := String(duel.enemy_intent.get("type", ""))
		var intent_raw := 0
		if intent_type == "attack" or intent_type == "heavy":
			intent_raw = int(duel.enemy_intent.get("value", duel.enemy_atk))
		var hp_e0 := int(duel.enemy_hp)
		var taken_t0 := int(duel._telemetry.damage_taken)
		var blocked_t0 := int(duel._telemetry.damage_blocked)
		var attacks_t0 := int(duel._telemetry.enemy_attacks)
		var r: String = await _play_one_turn(duel)
		if r != "OK":
			stuck = r
			break
		turns += 1
		var acc: Dictionary = duel.last_settlement_acc
		var direct := float(acc.get("dmg", 0)) + float(acc.get("special", 0)) \
			+ float(acc.get("pierce", 0))
		dmg_total += direct
		var sdmg := float((acc.get("source_dmg", {}) as Dictionary).get(skill_src, 0.0))
		skill_total += sdmg
		if applies_status and sdmg > 0.0:
			status_hits += 1
		var direct_hp := int(duel.combat._turn_enemy_hp_direct)
		var hp_loss := maxi(0, hp_e0 - int(duel.enemy_hp))
		dot_total += maxf(0.0, float(hp_loss - direct_hp))
		var attacks := int(duel._telemetry.enemy_attacks) - attacks_t0
		var taken := int(duel._telemetry.damage_taken) - taken_t0
		var blocked := int(duel._telemetry.damage_blocked) - blocked_t0
		taken_total += taken
		if attacks > 0 and intent_raw > 0:
			atk_down_total += float(maxi(0, intent_raw - (taken + blocked)))

	var result := "TIMEOUT"
	if duel.game_state == DuelController.FlowState.WON:
		result = "WIN"
		kill_turn = turns
	elif duel.game_state == DuelController.FlowState.LOST:
		result = "LOSE"
		death_turn = turns

	_data[sid][s] = {
		"result": result, "turns": turns, "dmg": dmg_total, "skill": skill_total,
		"status": status_hits, "dot": dot_total, "atk_down": atk_down_total,
		"taken": taken_total, "kill_turn": kill_turn, "death_turn": death_turn,
		"taken_total_delta": int(duel._telemetry.damage_taken) - taken0,
	}
	print("H5BATTLE|%s|seed %d|%s|turns %d|dmg %.1f|skill %.1f|status_hits %d|dot %.1f|atk_down %.1f|taken %d|kill %d|death %d" % [
		sid, s, result, turns, dmg_total, skill_total, status_hits, dot_total,
		atk_down_total, taken_total, kill_turn, death_turn])
	_check(stuck == "", "%s seed %d 回合驱动正常" % [sid, s])
	_check(result != "TIMEOUT", "%s seed %d 在 %d 回合内结束（%s）" % [sid, s, TURN_CAP, result])


func _setup_build(duel: DuelController, skill_path: String) -> void:
	duel.selected_loadout.clear()
	duel.selected_loadout.append(IRON_SWORD)
	duel.selected_loadout.append(BATTLE_AXE)
	var consumables: Array[String] = []
	for want in ["heal_potion", "purify_potion"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				consumables.append(p)
				break
	duel.selected_consumables.assign(consumables.slice(0, 2))
	duel.selected_charms.clear()
	duel.selected_skills.clear()
	duel.selected_skills.append(skill_path)
	duel._confirm_loadout()


func _print_skill_summary(sid: String) -> void:
	var rows: Array = []
	for s in _data[sid].keys():
		rows.append(_data[sid][s])
	var wins := 0
	for r in rows:
		if String(r["result"]) == "WIN":
			wins += 1
	print("H5SKILL|%s|battles %d|win %d|dmg_med %.1f|skill_med %.1f|status_med %.1f|dot_med %.1f|atk_down_med %.1f|turns_med %.1f|taken_med %.1f|kill_med %.1f|death_med %.1f" % [
		sid, rows.size(), wins,
		_median(_collect(rows, "dmg")), _median(_collect(rows, "skill")),
		_median(_collect(rows, "status")), _median(_collect(rows, "dot")),
		_median(_collect(rows, "atk_down")), _median(_collect(rows, "turns")),
		_median(_collect(rows, "taken")), _median(_collect(rows, "kill_turn")),
		_median(_collect(rows, "death_turn"))])


func _print_pairs() -> void:
	for p in PAIRS:
		var c := String(p[0])
		var k := String(p[1])
		for metric in ["dmg", "taken", "turns"]:
			var diffs: Array = []
			for s in _common_seeds(c, k):
				diffs.append(float(_data[c][s][metric]) - float(_data[k][s][metric]))
			diffs.sort()
			var med := _median(diffs)
			var neg := 0
			var zero := 0
			var pos := 0
			for d in diffs:
				if float(d) < 0.0:
					neg += 1
				elif float(d) > 0.0:
					pos += 1
				else:
					zero += 1
			print("H5PAIR|%s vs %s|%s|median %.1f|min %.1f|max %.1f|neg %d|zero %d|pos %d|n %d" % [
				c, k, metric, med, float(diffs[0]), float(diffs[diffs.size() - 1]),
				neg, zero, pos, diffs.size()])


func _collect(rows: Array, key: String) -> Array:
	var out: Array = []
	for r in rows:
		out.append(float(r[key]))
	return out


func _median(arr: Array) -> float:
	if arr.is_empty():
		return 0.0
	var a := arr.duplicate()
	a.sort()
	var n := a.size()
	if n % 2 == 1:
		return float(a[n / 2])
	return (float(a[n / 2 - 1]) + float(a[n / 2])) / 2.0
