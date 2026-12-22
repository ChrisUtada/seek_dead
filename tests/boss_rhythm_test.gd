extends Node

# ============================================================================
# Step 5 · BOSS 节奏补强 · headless 回归
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/boss_rhythm_test.tscn
#
# 覆盖：
# ① 13 个 BOSS 的脚本 / 幕 / 机制摘要齐全，摘要写明真实恢复窗与应对；
# ② 每个 BOSS 至少一个「高压 → 恢复」窗口：恢复窗口为真、标题不是通用占位；
# ③ 四元组与替换：呓语锁轮由呓语教徒/迷宫低语者共享但 P2 行为不同；
# ④ 勇者的阴影：投影生效、P3 血锁不可绕过、放下武器 + 三连/治疗符号/恢复·净化消耗品三路和解；
# ⑤ 除勇者的阴影 P3 外无锁血。
# ============================================================================

const EXPECTED := {
	"冰封铁瓮": ["rust_armor_gimmick", 1, "熔铸间隙", "破甲"],
	"碎裂石像鬼": ["glass_cannon_gimmick", 1, "石翼展开", "展开"],
	"酸蚀恶鬼": ["acid_bomb_gimmick", 1, "毒囊暴露", "暴露窗爆发"],
	"茧居石雕": ["cocoon_cycle_gimmick", 1, "茧壳开合", "甲0"],
	"呓语教徒": ["whisper_lock_gimmick", 2, "锁轮间隙", "不追加"],
	"迷宫低语者": ["whisper_lock_gimmick", 2, "锁轮间隙", "乱权"],
	"躁怒元素使": ["bipolar_phase_gimmick", 2, "情绪低垂", "夺轮"],
	"天平审判官": ["compulsion_rule_gimmick", 2, "律法间隙", "只乘一次"],
	"无名虚空": ["emotional_vacuum_gimmick", 2, "麻木静默", "封锁"],
	"深渊监视者": ["abyss_erosion_gimmick", 3, "深渊喘息", "不追加注废"],
	"碎裂魔王": ["split_ego_gimmick", 3, "人格僵直", "不叠甲"],
	"耻辱审判官": ["shame_counter_gimmick", 3, "审判间隙", "不剥盾"],
	"勇者的阴影": ["shadow_projection_gimmick", 3, "", "和解"],
}

const HEAL := "res://resources/symbols/heal.tres"
const DAMAGE_A := "res://resources/symbols/fire_slash.tres"
const DAMAGE_B := "res://resources/symbols/bolt_shot.tres"
const DAMAGE_C := "res://resources/symbols/iron_slash.tres"

var _checks := 0
var _fails := 0


func _ready() -> void:
	_run()


func _run() -> void:
	await get_tree().process_frame
	SaveSystem.reset_lobby_data()
	var duel: DuelController = await _boot()
	if duel == null:
		print("RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	_check(EXPECTED.size() == 13, "样本表覆盖全部 13 个 BOSS")
	for nm in EXPECTED:
		var exp: Array = EXPECTED[nm]
		var r := _room_by_name(duel, nm)
		_check(r != null, "找到 BOSS %s" % nm)
		if r == null:
			continue
		_check(String(r.kind) == "boss" and int(r.act) == int(exp[1]),
			"%s 是 ACT%d BOSS" % [nm, int(exp[1])])
		var sn: String = r.gimmick_script.resource_path.get_file().get_basename() if r.gimmick_script != null else ""
		_check(sn == String(exp[0]), "%s 使用 %s（实测 %s）" % [nm, exp[0], sn])
		_check(not r.gimmick_params.is_empty(), "%s 参数非空" % nm)
		_check(String(r.mechanic_summary) != "", "%s 有真实机制摘要" % nm)
		_check(String(r.mechanic_summary).contains(String(exp[3])),
			"%s 摘要写明关键窗口/应对「%s」" % [nm, exp[3]])
		_start_room(duel, r)
		var g = duel.current_gimmick
		_check(g != null, "%s 实例化机制" % nm)
		if g == null:
			continue
		if nm == "勇者的阴影":
			_shadow_checks(duel, g)
		else:
			_check(int(g.hp_floor(duel)) == -1, "%s 无锁血下限" % nm)
			_recovery_check(duel, g, nm, String(exp[2]))

	_test_whisper_differentiation(duel)
	_test_act_pools(duel)

	SaveSystem.reset_lobby_data()
	print("---")
	print("PASSED %d / FAILED %d" % [_checks - _fails, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------------------
# 每个 BOSS 的「高压 → 恢复」真实窗口
# ---------------------------------------------------------------------------

func _recovery_check(duel: DuelController, g, nm: String, title: String) -> void:
	# W10：start_room 已消费首拍；机制分支按自身 _turns 计数，重置到「尚未触发」起点再断言。
	g.on_room_start(duel)
	match nm:
		"冰封铁瓮":
			g.on_turn_begin(duel)
			_check(String(g.rhythm_window(duel)) == "爆发", "冰封铁瓮：第1拍加压即爆发")
			g.on_turn_begin(duel)
			_check(String(g.rhythm_window(duel)) == "恢复", "冰封铁瓮：加压后次拍恢复")
		"碎裂石像鬼":
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			g.on_damaged(duel, 20)
			var hp_after: int = int(duel.player_hp)
			_check(hp_after < 1000, "碎裂石像鬼：奇数拍受击反弹落地（-%d）" % (1000 - hp_after))
			g.on_turn_begin(duel)   # 第 1 拍：石壳闭合（反弹）
			g.on_turn_begin(duel)   # 第 2 拍：石翼展开
			_check(g.recovery_window(duel), "碎裂石像鬼：偶数拍石翼展开")
			g.on_damaged(duel, 20)
			_check(int(duel.player_hp) == hp_after, "碎裂石像鬼：展开拍不再反弹")
			_check(String(duel.enemy_intent.get("type", "")) == "double", "碎裂石像鬼：展开拍改多段攻击")
		"酸蚀恶鬼":
			duel.player_hp = 1000
			duel.player_hp_max = 1000
			duel.player_shield = 0
			duel.player_status = {"poison": 10}
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "酸蚀恶鬼：10层爆炸后毒囊暴露")
			_check(int(duel.player_status.get("poison", 0)) == 0, "酸蚀恶鬼：爆炸清零毒层")
			g.on_turn_begin(duel)
			_check(int(duel.player_status.get("poison", 0)) == 0, "酸蚀恶鬼：暴露拍停止挂毒")
			duel.enemy_intent = {"type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(int(duel.enemy_attack_poison) > 0, "酸蚀恶鬼：暴露结束恢复挂毒（本拍附毒）")
		"茧居石雕":
			for i in 4:
				g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "茧居石雕：第4拍开合窗口")
			_check(int(duel.enemy_armor) == 0, "茧居石雕：开合甲归零")
			_check(String(duel.enemy_intent.get("type", "")) == "heavy", "茧居石雕：开合强制重击")
			# 第5回合：闭合期休养（开合期为第4回合，已在上方断言）
			duel.enemy_hp_max = 100
			duel.enemy_hp = 50
			g.on_turn_begin(duel)
			_check(int(duel.enemy_hp) == 54, "茧居石雕：闭合期休养回血 +4（50→54）")
			_check(int(duel.enemy_hp) <= int(duel.enemy_hp_max), "茧居石雕：休养不超过上限")
			duel.enemy_hp = 99
			g.on_turn_begin(duel)
			_check(int(duel.enemy_hp) == 100, "茧居石雕：休养溢出按上限截断")
		"呓语教徒":
			duel.enemy_intent = {"type": "lock", "value": 0}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "lock", "呓语教徒：第1拍锁轮（循环承载）")
			duel.enemy_intent = {"type": "heavy", "value": int(duel.enemy_atk) * 2}
			g.on_turn_begin(duel)
			_check(is_equal_approx(float(duel.boss_atk_mult), 1.45), "呓语教徒：锁后强化攻击 ×1.45 必兑现")
			duel.enemy_intent = {"type": "attack", "value": int(duel.enemy_atk)}
			duel.boss_atk_mult = 1.0   # 真实流程在 on_turn_begin 前由 turn_flow 复位
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "呓语教徒：强化拍后是普通攻击间隙")
			_check(is_equal_approx(float(duel.boss_atk_mult), 1.0), "呓语教徒：间隙拍不追加强化")
		"迷宫低语者":
			duel.enemy_intent = {"type": "jam", "value": 0}
			g.on_turn_begin(duel)
			duel.enemy_intent = {"type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			duel.enemy_intent = {"type": "lock", "value": 0}
			g.on_turn_begin(duel)
			duel.enemy_intent = {"type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(is_equal_approx(float(duel.boss_atk_mult), 1.5), "迷宫低语者：锁后攻击拍强化 ×1.5")
			duel.enemy_hp = int(float(duel.enemy_hp_max) * 0.49)
			g.on_damaged(duel, 0)
			duel.enemy_intent = {"type": "jam", "value": 0}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "confuse", "迷宫低语者：P2 混乱替换注废")
		"躁怒元素使":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 490
			g.on_damaged(duel, 0)
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "躁怒元素使：P2 转换首回合恢复")
			_check(String(duel.enemy_intent.get("type", "")) != "jam", "躁怒元素使：恢复回合不注废")
		"天平审判官":
			g._rule_pool = ["all_damage"]
			g._rule_every = 0
			duel.enemy_intent = {"type": "rule", "value": 0}
			g.on_turn_begin(duel)
			_check(String(duel.enemy_intent.get("type", "")) == "rule", "天平审判官：循环 R 拍宣告律法并同时攻击")
			_check(int(duel.enemy_intent.get("value", 0)) > 0, "天平审判官：宣告拍以 0.5× 攻击（非零行动拍）")
			_fill_damage_row(duel)
			g.on_turn_resolved(duel)
			duel.enemy_intent = {"type": "attack", "value": int(duel.enemy_atk)}
			g.on_turn_begin(duel)
			_check(is_equal_approx(float(duel.boss_atk_mult), 0.5), "天平审判官：达成后下一拍攻击×0.5")
			_check(g.recovery_window(duel), "天平审判官：达成后下一拍律法间隙")
		"无名虚空":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 490
			g.on_damaged(duel, 0)
			g.on_turn_begin(duel)
			_check(not g.recovery_window(duel), "无名虚空：P2 首拍不是封锁拍")
			g.on_turn_begin(duel)
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "无名虚空：每 3 拍封锁 1 拍")
			_check(is_equal_approx(float(duel.boss_atk_mult), 0.8), "无名虚空：封锁拍攻击 ×0.8")
			_check(int(duel.deprived_level) >= 1, "无名虚空：封锁拍真的封锁")
		"深渊监视者":
			# W11a：闪回改为每 3 拍确定性预告——第 3 拍只预告不重转，第 4 拍才强制重转。
			g._phase2 = true
			g.on_turn_begin(duel)   # P2 第 1 拍
			g.on_turn_begin(duel)   # P2 第 2 拍
			g.on_turn_begin(duel)   # P2 第 3 拍：预告
			_check(not g.consume_flashback(), "深渊监视者：P2 预告当拍不重转")
			g.on_turn_begin(duel)   # P2 第 4 拍：兑现
			_check(g.consume_flashback(), "深渊监视者：P2 闪回强制重转（预告兑现）")
			var trash_before: int = int(duel.boss_trash)
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "深渊监视者：强制重转后次回合喘息")
			_check(int(duel.boss_trash) == trash_before, "深渊监视者：喘息回合不追加注废")
		"碎裂魔王":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 650
			g.on_damaged(duel, 0)
			var armor_before: int = int(duel.enemy_armor)
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "碎裂魔王：P2 转换首回合僵直")
			_check(int(duel.enemy_armor) == armor_before, "碎裂魔王：僵直回合不叠甲")
			duel.enemy_hp = 320
			g.on_damaged(duel, 0)
			duel.player_status = {}
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "碎裂魔王：P3 转换首回合僵直")
			_check(int(duel.player_status.get("poison", 0)) == 0, "碎裂魔王：僵直回合不挂新毒")
		"耻辱审判官":
			duel.enemy_hp_max = 1000
			duel.enemy_hp = 650
			g.on_damaged(duel, 0)
			duel.player_shield = 10
			g.on_turn_begin(duel)
			_check(int(duel.player_shield) == 0, "耻辱审判官：P2 剥盾")
			duel.player_shield = 10
			g.on_turn_begin(duel)
			_check(g.recovery_window(duel), "耻辱审判官：剥盾后下一回合不再剥盾")
			_check(int(duel.player_shield) == 10, "耻辱审判官：间隙回合保留护盾")
			duel.enemy_hp = 320
			g.on_damaged(duel, 0)
			_check(int(g._sins) == 0, "耻辱审判官：P3 入场罪业清算归零")
	if title != "":
		_check(String(g.recovery_title(duel)) == title,
			"%s 恢复标题真实（实测 %s）" % [nm, String(g.recovery_title(duel))])


# ---------------------------------------------------------------------------
# 勇者的阴影：投影 + 和解 + 血锁
# ---------------------------------------------------------------------------

func _shadow_checks(duel: DuelController, g) -> void:
	_check(g._instances.size() == 10, "勇者的阴影：10 个投影机制已实例化")
	# W11b F1（0-A）：抽取提前一拍——入场首拍只公开预告，下一拍才生效。
	_check(not bool(g._projected) and String(g.preview_text()).begins_with("投影预告："),
		"勇者的阴影：入场首拍只预告（T-1，未生效）")
	g.on_turn_begin(duel)
	_check(bool(g._projected), "勇者的阴影：下一拍投影生效（T）")
	duel.enemy_hp_max = 1000
	duel.enemy_hp = 650
	g.on_damaged(duel, 0)
	_check(bool(g._phase2), "勇者的阴影：HP<66% 进入深渊镜像")
	duel.enemy_hp = 190
	g.on_damaged(duel, 0)
	_check(bool(g._phase3), "勇者的阴影：HP<20% 进入终极和解")
	_check(int(g.hp_floor(duel)) == 1, "勇者的阴影：P3 血锁下限 1")
	# 阶段 6：P3 放下武器——和平 none 意图，不攻击/不施加强控制。
	_check(String(duel.enemy_intent.get("type", "")) == "none" and bool(duel.enemy_intent.get("peace", false)),
		"勇者的阴影：P3 放下武器（意图 %s peace=%s）" % [
			String(duel.enemy_intent.get("type", "")), str(bool(duel.enemy_intent.get("peace", false)))])
	duel.enemy_hp = 0
	duel.apply_enemy_hp_floor()
	_check(int(duel.enemy_hp) == 1, "勇者的阴影：旁路扣血被血锁收口")

	# 通关唯一出口（F4）= 有效三连：三列同符号
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_same_row(duel, DAMAGE_A)
	g.on_special_triple(duel)
	_check(bool(duel.peaceful_win), "勇者的阴影：有效三连达成和解")
	# 幂等：同一回合双入口（on_special_triple + on_turn_resolved）只结算一次。
	g.on_turn_resolved(duel)
	_check(bool(duel.peaceful_win) and duel.game_state == DuelController.FlowState.WON,
		"勇者的阴影：三连成功只结算一次（幂等）")
	# 阶段 6：单个治疗符号（kind=heal，不要求三连）即达成和解
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	duel.grid[0][0] = load(HEAL)
	g.on_turn_resolved(duel)
	_check(bool(duel.peaceful_win), "勇者的阴影：单个治疗符号达成和解")
	# 阶段 6：heal_potion 实际消耗即达成和解
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	g.on_consumable_used(duel, "heal", "heal_potion")
	_check(bool(duel.peaceful_win), "勇者的阴影：治疗药剂 heal_potion 达成和解")
	# 阶段 6：purify_potion 实际消耗即达成和解
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	g.on_consumable_used(duel, "purify", "purify_potion")
	_check(bool(duel.peaceful_win), "勇者的阴影：净化药剂 purify_potion 达成和解")
	# 其余消耗品（清净/大治疗/攻击）不触发
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	g.on_consumable_used(duel, "cleanse", "cleanse_potion")
	_check(not bool(duel.peaceful_win), "勇者的阴影：清净药剂不触发和解")
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	g.on_consumable_used(duel, "heal", "greater_heal_potion")
	_check(not bool(duel.peaceful_win), "勇者的阴影：大治疗药剂不触发和解")
	_start_room(duel, _room_by_name(duel, "勇者的阴影"))
	g = duel.current_gimmick
	_to_p3(duel, g)
	_fill_damage_row(duel)
	g.on_consumable_used(duel, "attack", "flame_flask")
	_check(not bool(duel.peaceful_win), "勇者的阴影：攻击消耗品不触发和解")


func _to_p3(duel: DuelController, g) -> void:
	duel.enemy_hp_max = 100
	duel.enemy_hp = 66
	g.on_damaged(duel, 0)
	duel.enemy_hp = 19
	g.on_damaged(duel, 0)


# ---------------------------------------------------------------------------
# 共享脚本的分化与幕池
# ---------------------------------------------------------------------------

func _test_whisper_differentiation(duel: DuelController) -> void:
	var cultist := _room_by_name(duel, "呓语教徒")
	var maze := _room_by_name(duel, "迷宫低语者")
	_check(cultist.intent_cycle.size() > 0 and String(cultist.intent_cycle[0]) == "lock",
		"W10：呓语教徒循环以锁轮开场（L H A）")
	_check(maze.intent_cycle.size() == 6 and String(maze.intent_cycle[0]) == "jam",
		"W10：迷宫低语者 6 拍轮转以注废开场（J A L A C A）")
	_check(float(cultist.gimmick_params.get("phase2_hp_ratio", 1.0)) == 0.0,
		"呓语教徒：单阶段（phase2_hp_ratio=0）")
	_check(float(maze.gimmick_params.get("phase2_hp_ratio", 0.0)) > 0.0,
		"迷宫低语者：双阶段（phase2_hp_ratio>0）")
	_check(float(maze.gimmick_params.get("phase2_attack_mult", 0.0)) >= 1.0,
		"迷宫低语者：P2 锁后强化倍率可用")


func _test_act_pools(duel: DuelController) -> void:
	var by_act := {1: 0, 2: 0, 3: 0}
	for r in duel.ALL_ROOMS:
		if r.kind == "boss":
			by_act[int(r.act)] = int(by_act.get(int(r.act), 0)) + 1
	_check(int(by_act[1]) == 4 and int(by_act[2]) == 5 and int(by_act[3]) == 4,
		"BOSS 幕池 4/5/4（实测 %d/%d/%d）" % [int(by_act[1]), int(by_act[2]), int(by_act[3])])


func _fill_damage_row(duel: DuelController) -> void:
	var paths := [DAMAGE_A, DAMAGE_B, DAMAGE_C]
	for r in 3:
		duel.grid[r][0] = load(String(paths[r]))


# W11b F4：三列同符号（P3 有效三连的最小构造；TripleRule 只比 resource_path）。
func _fill_same_row(duel: DuelController, path: String) -> void:
	for r in 3:
		duel.grid[r][0] = load(path)


func _boot() -> DuelController:
	var scene: PackedScene = load("res://scenes/duel/duel.tscn")
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel._confirm_loadout()
	await get_tree().process_frame
	return duel


func _start_room(duel: DuelController, r: RoomData) -> void:
	duel.ROOMS.clear()
	duel.ROOMS.append(r)
	duel.start_room_data(r, 0, 0, false)


func _room_by_name(duel: DuelController, room_name: String) -> RoomData:
	for r in duel.ALL_ROOMS:
		if String(r.name) == room_name:
			return r
	return null


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS  " + msg)
	else:
		_fails += 1
		print("FAIL  " + msg)
