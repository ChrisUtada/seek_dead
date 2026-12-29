extends BossGimmick

const ICON := "⚖"   # 下一房预告横幅的机制图标（battle_hud 经 get_script_constant_map 读取）
# 两形态立绘（纯展示层）：P1 律法宣告 = 房间默认 art（idle_01_hd）；P2 严刑惩戒（<50%）= seal_hd。
const ART_SEAL = preload("res://assets/characters/scale_inquisitor/seal_hd.png")
const ART_SCALE := 2.5
const RULE_NAMES := {"same_element": "纯律", "all_distinct": "清规", "all_damage": "杀律"}
# W4（2026-12-06）：三连/组合判定单一真源（无 class_name，preload 取用）
const TripleRule = preload("res://scripts/battle/triple_rule.gd")

# 幕二 BOSS·天平审判官「律法强迫」（compulsion_rule，W10 2026-12-07 循环化）：
# 固定循环 R A H：
#   R = 律法宣告拍——**不再是零行动拍**：同时以 0.5× 攻击（类型 rule，执行走 _do_rule）。
#       宣告前先校验「当前真实转轮带」能否满足律法，不能则按固定顺序换一条（零 RNG）。
#       达成 → 下一拍攻击 ×rule_reward_atk_mult（0.5，真实落地）；违逆 → 下一拍替换为重击 ×rule_punish_mult。
#   A = 普通攻击（奖励/惩罚在此拍落地）；H = 重击。
# P2<50%：护甲 p2_armor + 攻击 ×p2_atk_mult + 违逆时额外锁 1 个消耗品槽（确定性取第一个非空格）。
# 惩罚倍率**只乘一次**（W1/C10）：heavy 的 value 直接写 atk×mult，boss_atk_mult 保持 1.0，闸口不再二次乘算。
# 无循环房间（勇者的阴影投影）回退到「每 rule_every 拍宣告」的旧节奏，保持复刻行为。

var _rule_pool: Array = ["same_element", "all_distinct", "all_damage"]
var _rule_every := 2
var _rule_reward_atk_mult := 0.5
var _rule_punish_mult := 2.0
var _phase2_hp_ratio := 0.5
var _p2_atk_mult := 0.9
var _p2_armor := 35
var _p2_lock_consumable := true
var _phase2 := false
var _turns := 0
var _pending_rule := ""
var _rule_rot := 0
var _reward_pending := false
var _punish_pending := false
var _recovering := false
var _recovery_pending := false

func on_room_start(ctrl) -> void:
	var p: Dictionary = ctrl.ROOMS[ctrl.room_index].gimmick_params if (ctrl.room_index >= 0 and ctrl.room_index < ctrl.ROOMS.size()) else {}
	var pool: Array = p.get("rule_pool", ["same_element", "all_distinct", "all_damage"])
	_rule_pool = []
	for r in pool:
		if RULE_NAMES.has(str(r)):
			_rule_pool.append(str(r))
	# rule_every = 0 表示「只由循环的 R 拍宣告」（W10 循环房）；>0 用于无循环投影的旧节奏。
	_rule_every = int(p.get("rule_every", 2))
	_rule_reward_atk_mult = float(p.get("rule_reward_atk_mult", 0.5))
	_rule_punish_mult = float(p.get("rule_punish_mult", 2.0))
	_phase2_hp_ratio = float(p.get("phase2_hp_ratio", 0.5))
	_p2_atk_mult = float(p.get("p2_atk_mult", 0.9))
	_p2_armor = int(p.get("p2_armor", 35))
	_p2_lock_consumable = bool(p.get("p2_lock_consumable", true))
	_phase2 = false
	_turns = 0
	_pending_rule = ""
	_rule_rot = 0
	_reward_pending = false
	_punish_pending = false
	_recovering = false
	_recovery_pending = false
	ctrl.hud._log("⚖ 天平审判官：律法宣告——宣告拍同时 0.5× 攻击；达成 → 下次攻击 ×%s；违逆 → 重击 ×%s（只乘一次）；HP<%d%% 严刑惩戒（护甲 %d + 锁消耗品槽）" % [
		_rule_reward_atk_mult, _rule_punish_mult, int(_phase2_hp_ratio * 100), _p2_armor])

func on_turn_begin(ctrl) -> void:
	_turns += 1
	_recovering = _recovery_pending
	_recovery_pending = false
	ctrl.boss_atk_mult = _p2_atk_mult if _phase2 else 1.0
	var t := String(ctrl.enemy_intent.get("type", ""))
	# ① 违逆惩罚：在宣告后的下一拍落地（重击 value 已含 ×2，倍率复位，闸口不再乘）。
	if _punish_pending:
		_punish_pending = false
		_pending_rule = ""
		ctrl.boss_atk_mult = 1.0
		var hv: int = int(round(float(ctrl.enemy_atk) * _rule_punish_mult))
		var hd: IntentData = ctrl.status_system.intent_def("heavy")
		ctrl.enemy_intent = {"data": hd, "type": "heavy", "value": hv}
		ctrl.hud._log("⚖ 律法违逆：重击惩戒 %d！（只乘一次）" % hv)
		if _phase2 and _p2_lock_consumable and not ctrl.consumable_slots.is_empty():
			ctrl.locked_consumable_slot = _first_usable_slot(ctrl)
			ctrl.hud._log("⚖ 严刑封印：腰带第 %d 格被律法锁定（本回合不可用）" % (ctrl.locked_consumable_slot + 1))
			ctrl.hud._refresh_consumable_panel()
		return
	# ② 遵从奖励：下一拍攻击 ×0.5（真实落地到 A 拍）。
	if _reward_pending:
		_reward_pending = false
		ctrl.boss_atk_mult *= _rule_reward_atk_mult
		ctrl.hud._log("⚖ 律法遵从：本拍攻击 ×%s（安全窗口）" % _rule_reward_atk_mult)
	# ③ 宣告拍：循环 R 拍（或回退路径的周期拍）。
	var room: RoomData = ctrl.current_room
	var cycle := room != null and room.intent_cycle.size() > 0
	var rule_turn: bool = t == "rule" or (not cycle and _rule_every > 0 and _turns % _rule_every == 0)
	if rule_turn and _rule_pool.size() > 0:
		_pending_rule = _pick_rule(ctrl)
		var hv2: int = maxi(1, int(round(float(ctrl.enemy_atk) * 0.5)))
		ctrl.enemy_intent = {"data": _rule_intent_data(_pending_rule), "type": "rule", "value": hv2}
		ctrl.hud._log("⚖ 律法宣告：「%s」——本拍同时以 0.5× 攻击（%d），按律法停轮；违逆将遭重击惩戒" % [
			RULE_NAMES.get(_pending_rule, _pending_rule), hv2])
	else:
		_pending_rule = ""
	if _recovering:
		ctrl.hud._log("⚖ 律法间隙：本拍不宣告新律法，可整理消耗品/净化/集中输出")

func on_turn_resolved(ctrl) -> void:
	if _pending_rule == "":
		return
	var rule := _pending_rule
	_pending_rule = ""
	if _rule_met(ctrl, rule):
		_reward_pending = true
		_recovery_pending = true
		ctrl.hud._log("⚖ 律法遵从：「%s」达成——下一拍攻击 ×%s，且下一拍为律法间隙" % [
			RULE_NAMES.get(rule, rule), _rule_reward_atk_mult])
		return
	_punish_pending = true
	ctrl.hud._log("⚖ 律法违逆：「%s」未达成——下一拍重击 ×%s" % [RULE_NAMES.get(rule, rule), _rule_punish_mult])

func _rule_intent_data(rule: String) -> IntentData:
	var rd: IntentData = IntentData.new()
	rd.id = "rule"
	rd.display_name = "律法·%s" % RULE_NAMES.get(rule, rule)
	rd.icon = "⚖"
	rd.weight = 1.0
	rd.purifiable = false
	rd.value_mult = 0.0
	return rd

# 确定性轮转 + 可行性校验：宣告前先看当前真实转轮带能否满足，不能则换下一条（零 RNG）。
func _pick_rule(ctrl) -> String:
	var n: int = _rule_pool.size()
	if n == 0:
		return ""
	for i in n:
		var r := String(_rule_pool[(_rule_rot + i) % n])
		if _rule_possible(ctrl, r):
			_rule_rot = (_rule_rot + i + 1) % n
			return r
	_rule_rot = (_rule_rot + 1) % n
	return String(_rule_pool[0])

func _rule_possible(ctrl, rule: String) -> bool:
	var strips: Array = ctrl.reel_system.reel_strips
	if strips.size() < DuelController.REELS:
		return true   # 无带信息时不阻拦（保守）
	var elems: Array = []
	var paths: Array = []
	var damage_ok := true
	for col in DuelController.REELS:
		var es := {}
		var ps := {}
		var has_damage := false
		var strip: Array = strips[col]
		for e in strip:
			if not (e is Array) or (e as Array).is_empty():
				continue
			var sym = (e as Array)[0]
			var el := String((e as Array)[1]) if (e as Array).size() > 1 else "none"
			es[el] = true
			if sym != null:
				ps[String(sym.resource_path)] = true
				if String(sym.kind) == "damage":
					has_damage = true
		elems.append(es)
		paths.append(ps)
		if not has_damage:
			damage_ok = false
	match rule:
		"same_element":
			for el in elems[0].keys():
				if elems[1].has(el) and elems[2].has(el):
					return true
			return false
		"all_distinct":
			for a in paths[0].keys():
				for b in paths[1].keys():
					if a == b:
						continue
					for c in paths[2].keys():
						if c != a and c != b:
							return true
			return false
		"all_damage":
			return damage_ok
	return true

# 确定性锁槽：第一个非空消耗品格（无则 0）。
func _first_usable_slot(ctrl) -> int:
	for i in ctrl.consumable_slots.size():
		var slot: Dictionary = ctrl.consumable_slots[i]
		if not slot.is_empty():
			return i
	return 0

# 判定基于停轮后三列顶格（grid[reel][0] 符号 / grid_elem[reel][0] 有效元素）
func _rule_met(ctrl, rule: String) -> bool:
	var g: Array = ctrl.grid
	var ge: Array = ctrl.grid_elem
	if g.size() < 3 or ge.size() < 3:
		return false
	match rule:
		"same_element":
			return TripleRule.same_element(ge)
		"all_distinct":
			return TripleRule.all_distinct(g)
		"all_damage":
			return TripleRule.all_damage(g)
	return false

# W11b F3：投影单拍必宣告律法——预热到周期触发位，并清空上一轮奖励/惩罚/恢复残留。
func prime_for_projection(_ctrl) -> void:
	_turns = maxi(1, _rule_every) - 1
	_pending_rule = ""
	_rule_rot = 0
	_reward_pending = false
	_punish_pending = false
	_recovering = false
	_recovery_pending = false


# W1/C7：阶段阈值可从任何扣血路径推进（DoT/爆发/道具）
func on_hp_changed(ctrl) -> void:
	on_damaged(ctrl, 0)

func on_damaged(ctrl, _dmg: int) -> void:
	if _phase2 or _phase2_hp_ratio <= 0.0:
		return
	if ctrl.enemy_hp <= int(float(ctrl.enemy_hp_max) * _phase2_hp_ratio):
		_phase2 = true
		ctrl.enemy_armor_max = _p2_armor
		ctrl.enemy_armor = _p2_armor
		ctrl.boss_atk_mult = _p2_atk_mult
		ctrl.hud._log("⚖ 严刑惩戒：律法升级——护甲 %d，攻击 ×%s，违逆者将被封印" % [_p2_armor, _p2_atk_mult])
		ctrl.hud._popup("⚖ 严刑惩戒！", Palette.POP_STATUS, ctrl.hud._enemy_sprite_anchor())
		ctrl.hud._refresh_meta()
		_show_art(ctrl, ART_SEAL)


func _show_art(ctrl, tex: Texture2D) -> void:
	if ctrl != null and ctrl.hud != null and ctrl.hud.has_method("set_enemy_art"):
		ctrl.hud.set_enemy_art(tex, ART_SCALE)


func recovery_window(_ctrl) -> bool:
	return _recovering


func rhythm_window(_ctrl) -> String:
	return "恢复" if _recovering else ""


func recovery_title(_ctrl) -> String:
	return "律法间隙"


func recovery_detail(_ctrl) -> String:
	return "本拍不宣告新律法；可整理消耗品、净化或集中输出。"


# P1-2：供 HUD 无字舞台提示读取的纯只读快照（不写任何字段、不改 RNG）。
func hud_visual_state() -> Dictionary:
	return {
		"kind": "compulsion_rule",
		"rule": _pending_rule,
		"rule_name": String(RULE_NAMES.get(_pending_rule, _pending_rule)) if _pending_rule != "" else "",
	}
