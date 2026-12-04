extends Node

# ============================================================================
# P1-A 冒烟基建 · L2 全流程驱动 + L3 BOSS 相位探针（场景入口，正常游戏启动路径）
# 运行：Godot --headless --fixed-fps 60 --path <项目> res://tests/smoke_root.tscn
# （必须以「运行场景」而非 --script 启动：--script 模式不注册 SaveSystem autoload，
#   meta_store.gd 编译即失败；本场景方式下 autoload 完整、controller 依赖链可编译。）
#
# L2 固定种子三局：
#   Run A「生存局」（完全原生数值）——朴素策略的自然天花板基线；终局分支合法即可。
#   Run B「通关局」（神装 HP + 伤害 ×40）——必须打穿 24+1 房至元进度三选一（流程正确性）。
#   Run C「公平通关局」（仅神装 HP，伤害原生）——证明真实战斗链路能清空全部房型与常规 BOSS；
#       真·最终 P3 血锁走和解通道（探针策略：末房低血线时主动用腰带消耗品触发非暴力和解）。
# L3 十三个 gimmick 定向探针——压血跨相位阈值调 on_damaged，断言 _phase* 置位/保持 + 全钩子无崩溃。
#
# 断言三类：① 状态不变式（仅在 PLAYING 回合严格判定；WON/LOST 过渡回合允许击杀溢出负血）
# ② gimmick 相位单调翻转 ③ 经济收支非负与清房入账。汇总行前缀 SMOKE|。
# ============================================================================

const DEADLINE_MS := 300000
const TURN_BUDGET_NORMAL := 400
const TURN_BUDGET_ASSIST := 150
const GOD_HP := 1000000
# BOSS HP 相位免检清单（唯一豁免来源；清单与设计说明见 tests/boss_phase_exempt.gd）。
const BossPhaseExempt := preload("res://tests/boss_phase_exempt.gd")
# 特殊房（宝箱/事件）内容必须与战斗随机流一样可复现：
# DuelController._reset_run_state 用 Time.get_ticks_msec() 播 shop_run_seed，
# 每次进程都会冻结出不同内容，进而改变金币/物品与后续回合数（checks 漂移的根因）。
# 测试驱动在 build 之后按 run_seed 重钉特殊房；房位/房数/战斗房池顺序不动。
const SPECIAL_PIN_XOR := 0x5A17
# 覆盖收敛：固定 seed + 重钉特殊房/Draft 后，checks 与合法跳过数必须每次一致。
# 修改任何会影响逐回合断言上限的逻辑时，必须同步更新这两个常量（这是闸门，不是报告值）。
# 2026-12-03：稀有度互换（plague_reaper→rare / glacier_greatsword→common）改变 Draft 抽取与
# 解锁序列，空档案下的 checks 3385→3476（打印 3478）。闸门内 APPDATA 隔离且每轮清空，
# 所以该值是「空档案 + 固定种子」的常量，与玩家档案无关；单独跑本场景（不隔离档案）会因
# meta.owned_weapons 不同而漂移（实测 3023），不是同一口径，不能用它更新本常量。
const EXPECTED_CHECKS := 3476
const EXPECTED_SKIPS := 14

var _fails := 0
var _checks := 0
var _skipped := 0
var _t0 := 0
var _report: Array[String] = []
# Step 8：全流程战利品三选一统计（每次普通/精英胜利都检查一次，汇总后统一断言）。
var _loot_offers := 0
var _loot_bad_ok := 0
var _loot_bad_count := 0
var _loot_bad_mixed := 0
var _loot_bad_text := 0
var _loot_bad_dup := 0
var _loot_double_settle := 0
var _loot_settle_missing := 0
var _growth_offered := 0
var _growth_flow_broken := 0
var _loot_check_pending := false
var _loot_quality := {}


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	_run()


func _run() -> void:
	await get_tree().process_frame
	var duel: DuelController = await _boot()
	if duel == null:
		print("SMOKE|RESULT FAIL (boot)")
		get_tree().quit(2)
		return

	await _run_a_survival(duel)
	await _run_b_completion(duel)
	await _run_c_fair_completion(duel)
	_probe_all_bosses(duel)
	_check_loot_summary()
	# 覆盖收敛断言：固定输入下 checks/跳过数恒定，杜绝「某些分支这次没跑到」的静默覆盖下降。
	# gate_checks 在两条 meta 断言之前捕获，是「参与收敛判定」的 checks 数（不含这两条自身）。
	var gate_checks := _checks
	_check(gate_checks == EXPECTED_CHECKS,
		"覆盖收敛：checks 恒为 %d（本次 %d）" % [EXPECTED_CHECKS, gate_checks])
	_check(_skipped == _phase_exempt_total(),
		"合法跳过 = 免检清单长度（%d，本次 %d；清单外多一条即红）" % [_phase_exempt_total(), _skipped])

	print("---")
	for line in _report:
		print(line)
	print("SMOKE|RESULT %s (checks=%d total_checks=%d fails=%d skipped=%d)" % [
		"PASS" if _fails == 0 else "FAIL", gate_checks, _checks, _fails, _skipped])
	get_tree().quit(1 if _fails > 0 else 0)


func _boot() -> DuelController:
	if get_tree().root.get_node_or_null("SaveSystem") == null:
		_fail("SaveSystem autoload 未注册（应随游戏启动存在）")
	var scene_res: PackedScene = load("res://scenes/duel/duel.tscn")
	_check(scene_res != null, "duel.tscn 可加载")
	if scene_res == null:
		return null
	var duel: DuelController = scene_res.instantiate() as DuelController
	_check(duel != null, "duel 根节点为 DuelController")
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(duel.WEAPON_POOL.size() >= 20, "武器池已扫描（%d）" % duel.WEAPON_POOL.size())
	return duel


func _pick_weapons(duel: DuelController) -> Array[String]:
	var out: Array[String] = []
	for want in ["fire_sword", "holy_sword"]:
		for p in duel.WEAPON_POOL:
			if p.ends_with(want + ".tres"):
				out.append(p)
				break
	if out.size() >= 2:
		return out
	var scored: Array = []
	for p in duel.WEAPON_POOL:
		var w: WeaponData = load(p)
		scored.append([w.base_power if w != null else 0.0, p])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	out.clear()
	for s in scored.slice(0, 2):
		out.append(s[1])
	return out


func _setup_loadout(duel: DuelController) -> void:
	duel.selected_loadout.assign(_pick_weapons(duel))
	var consumables: Array[String] = []
	for want in ["heal_potion", "purify_potion"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				consumables.append(p)
				break
	duel.selected_consumables.assign(consumables.slice(0, 2))
	duel.selected_charms.clear()
	for want in ["guard_charm", "sharp_charm"]:
		for p in duel.ITEM_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_charms.append(p)
				break
	if duel.selected_charms.is_empty() and not duel.ITEM_POOL.is_empty():
		duel.selected_charms.append(duel.ITEM_POOL[0])
	duel.selected_skills.clear()
	for want in ["recovery", "magic_bolt"]:
		for p in duel.SKILL_POOL:
			if p.ends_with(want + ".tres"):
				duel.selected_skills.append(p)
				break
	if duel.selected_skills.is_empty() and not duel.SKILL_POOL.is_empty():
		duel.selected_skills.append(duel.SKILL_POOL[0])
	duel._confirm_loadout()
	duel.hud.relic_ceremony_enabled = false   # T4.1：自动化整跑跳过佩戴仪式确认层（纯表现）


# 特殊房内容重钉：生产路径 shop_run_seed 取 Time.get_ticks_msec()（每次进程不同），
# 会让宝箱/事件冻结出不同内容，改变金币/物品与后续回合数。测试按 run_seed 派生固定值，
# 并按 run_setup 同式（seed ^ SPECIAL_PIN_XOR）重建特殊房；只改测试驱动，不碰生产数值。
func _pin_special_rooms(duel: DuelController, run_seed: int) -> void:
	duel.shop_run_seed = maxi(1, run_seed ^ SPECIAL_PIN_XOR)
	# DraftComposer 在 RewardSystem 构造时用未播种的 randi() 建流（早于本局 seed()），
	# 会让战后三选一跨进程漂移，进而改变物品/金币与后续回合数。测试按 run_seed 重钉。
	var composer = duel._reward_system._draft_composer
	if composer != null and composer._rng != null:
		composer._rng.seed = maxi(1, run_seed ^ 0x2B7F)
	var rng := RandomNumberGenerator.new()
	rng.seed = maxi(1, int(duel.shop_run_seed) ^ SPECIAL_PIN_XOR)
	var used: Array = []
	for i in duel.ROOMS.size():
		var old: RoomData = duel.ROOMS[i]
		if old.kind != "chest" and old.kind != "event":
			continue
		duel.ROOMS[i] = duel.run_setup._make_special_room(int(old.act), rng, used)
		var eid := String(duel.ROOMS[i].gimmick_params.get("id", ""))
		if eid != "" and not used.has(eid):
			used.append(eid)


func _god_hp(duel: DuelController) -> void:
	# 生存助推：只抬玩家血量上限（不改任何伤害结构；_start_room 不重置上限故跨房有效）
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP


# ---------------------------------------------------------------- L2 驱动

func _run_a_survival(duel: DuelController) -> void:
	seed(101)
	_setup_loadout(duel)
	_pin_special_rooms(duel, 101)
	var res := await _drive_run(duel, false, false)
	var won: int = int(res["rooms_won"])
	_check(res["terminal"] in ["WON_GAME", "LOST"], "Run A 终局分支合法（%s @ 已胜%d房）" % [res["terminal"], won])
	# 2026-12-02：特殊房内容已按 run_seed 重钉，同进程/跨进程的回合数与结局不再漂移；
	# checks 恒定由结尾 EXPECTED_CHECKS 断言守住。此处仍保留 ≥3 房的下限，捕获开局崩溃级回归。
	_check(won >= 3, "Run A 朴素策略防崩溃下限 ≥3 房（实测 %d）" % won)


func _run_b_completion(duel: DuelController) -> void:
	seed(202)
	_setup_loadout(duel)
	_pin_special_rooms(duel, 202)
	_god_hp(duel)
	var orig: float = DuelController.BALANCE.player_dmg_mult
	var bal: Resource = DuelController.BALANCE   # 经变量中转赋值（const 链直接成员赋值会被解析器拒绝）
	bal.player_dmg_mult = orig * 40.0
	var res := await _drive_run(duel, true, true)
	bal.player_dmg_mult = orig
	_check(res["terminal"] == "WON_GAME",
		"Run B 打穿整局至元进度三选一（terminal=%s @ 已胜%d房）" % [res["terminal"], int(res["rooms_won"])])
	_check(int(res["rooms_total"]) >= 25, "Run B 房序列 24+真·最终（%d）" % int(res["rooms_total"]))


func _run_c_fair_completion(duel: DuelController) -> void:
	seed(303)
	_setup_loadout(duel)
	_pin_special_rooms(duel, 303)
	_god_hp(duel)
	var res := await _drive_run(duel, false, true)
	var won: int = int(res["rooms_won"])
	_check(res["terminal"] == "WON_GAME" or won >= 24,
		"Run C 公平通关（terminal=%s，已胜%d/25 房）" % [res["terminal"], won])


# 测试钩子：默认空。子类可在「奖励结算完、进下一房前」重新钉住随机流，
# 避免演出/奖励阶段的全局 RNG 消耗差异污染后续房间（只影响测试驱动）。
func _before_next_room(_duel: DuelController) -> void:
	pass


func _drive_run(duel: DuelController, assist: bool, god: bool) -> Dictionary:
	var out := {"terminal": "NONE", "rooms_won": 0, "rooms_total": duel.ROOMS.size()}
	var budget := TURN_BUDGET_ASSIST if assist else TURN_BUDGET_NORMAL
	var room_turns := 0
	var last_room := -999
	var just_won := false
	var gold_anchor := int(duel.gold)
	var anvil_anchor := int(duel.meta.get("anvil_points", 0))
	var phase_track := {}
	while not _deadline_hit():
		if duel.game_state == DuelController.FlowState.LOST:
			_log("ROOM|lost|%d|%s" % [duel.room_index + 1, duel.enemy_name])
			duel._on_overlay_button_pressed()      # 失败弹层 → 返回整备（真实路径）
			await get_tree().process_frame
			out["terminal"] = "LOST"
			break
		if duel.game_state == DuelController.FlowState.WON:
			if not just_won:
				_check(duel.enemy_hp <= 0 or duel.peaceful_win, "WON 时敌人死亡或和解（%s）" % duel.enemy_name)
				if duel._is_run_final(duel.room_index):
					_check(duel.peaceful_win, "P-审计 P1：真·最终血锁后必以非暴力和解结算（旁路击杀已封死）")
				out["rooms_won"] = duel.room_index + 1
				_log("ROOM|won|%d|%s|%dturns|gold=%d%s" % [duel.room_index + 1, duel.enemy_name, int(duel.turn_count), int(duel.gold), "|peaceful" if duel.peaceful_win else ""])
				_loot_phase_stats(duel)
				if duel.room_flow.post_battle_active and duel.room_flow.post_battle_has_growth():
					duel.room_flow.auto_pick_post_battle(["growth"])   # M1：有成长时取成长位
				else:
					duel._on_reward_skip_pressed()
				await get_tree().process_frame
				_loot_settle_stats(duel)
				if duel.in_interroom:
					just_won = true                # 清房 → 房间歇态（商店可选）
				elif duel._is_run_final(duel.room_index):
					out["terminal"] = "WON_GAME"   # 末房清完 → 元进度三选一已弹出
					break
				else:
					_fail("非末房 WON 后既无间歇态也非终局（房%d）" % (duel.room_index + 1))
					out["terminal"] = "BROKEN"
					break
			else:
				# 房间歇态：经济入账断言 + 进下一房
				var g2 := int(duel.gold)
				var a2 := int(duel.meta.get("anvil_points", 0))
				_check(g2 >= gold_anchor and a2 >= anvil_anchor,
					"清房入账非负（gold %+d, anvil %+d）" % [g2 - gold_anchor, a2 - anvil_anchor])
				gold_anchor = g2
				anvil_anchor = a2
				just_won = false
				_before_next_room(duel)   # 测试钩子：默认空；子类可在此钉住进房随机流
				duel._on_next_room_pressed()
				await get_tree().process_frame
				# M-02b：跨幕首房前章节头会拦截进房，bot 需确认继续（真人路径由玩家点击/按键）
				if duel._chapter_intro != null and duel._chapter_intro.visible:
					duel._chapter_intro.continue_btn.pressed.emit()
					await get_tree().process_frame
				room_turns = 0
				last_room = -999
				phase_track.clear()
				if god:
					_god_hp(duel)                  # 神血随局保持（防跨局重置路径漏改）
			continue
		# —— PLAYING：打一个回合 ——
		if duel.in_interroom:
			_fail("PLAYING 与房间歇态互斥被破坏（房%d）" % (duel.room_index + 1))
			out["terminal"] = "BROKEN"
			break
		if duel.room_index != last_room:
			last_room = duel.room_index
			room_turns = 0
			budget = TURN_BUDGET_ASSIST if assist else TURN_BUDGET_NORMAL
			phase_track.clear()
			_track_init(duel, phase_track)
			_log("ROOM|enter|%d/%s|%s|HP%d" % [duel.room_index + 1, duel.ROOMS[duel.room_index].kind, duel.enemy_name, duel.enemy_hp_max])
		room_turns += 1
		if room_turns > budget:
			_fail("回合超预算卡死（房%d %s，assist=%s，已%d回合）" % [duel.room_index + 1, duel.enemy_name, str(assist), room_turns])
			out["terminal"] = "STUCK"
			break
		if god and duel._is_run_final(duel.room_index):
			# 测试保障：血锁期和解依赖恢复/净化类消耗品——进末房前确保腰带有一支治疗
			var has_heal := false
			for it in duel.consumable_slots:
				var r2: Resource = load(it["path"])
				if r2 != null and r2.effect == "heal":
					has_heal = true
					break
			if not has_heal:
				for p in duel.ITEM_POOL:
					var res: Resource = load(p)
					if res != null and res.effect == "heal":
						duel._consumable_uid += 1
						duel.consumable_slots.append({"path": p, "item_id": res.item_id, "charges": res.charges, "uid": "c%d" % duel._consumable_uid})
						break
			_spam_consumables_for_peace(duel)      # 真·最终 P3 血锁 → 非暴力和解通道
		else:
			_auto_consume(duel)
		var t: String = await _play_one_turn(duel)
		if t != "OK":
			_fail("回合驱动异常 %s（房%d）" % [t, duel.room_index + 1])
			out["terminal"] = t
			break
		_check_invariants(duel, phase_track)
	if _deadline_hit():
		out["terminal"] = "DEADLINE"
		_fail("整体看门狗超时")
	return out


func _play_one_turn(duel: DuelController) -> String:
	duel._on_spin_pressed()
	var waited := 0
	while not _deadline_hit():
		if duel.reel_system.spinning:
			duel._on_spin_button_pressed()     # 每帧按一次停列（确定性节奏）
		elif not duel._busy:
			if waited > 400:
				print("PROBE|spin resolved after %d extra waits" % waited)
			return "OK"
		waited += 1
		if waited == 240:
			print("PROBE|WAIT spinning=%s busy=%s stopped=%s frozen=%s pend=%d/%d/%s/%s state=%s" % [
				str(duel.reel_system.spinning), str(duel._busy), str(duel.reel_system.reel_stopped),
				str(duel.frozen_cols), duel.pending_jam_reel, duel.pending_lock_reel,
				str(duel.pending_chaos), str(duel.pending_auto_stop), str(duel.game_state)])
		if waited == 480:
			print("PROBE|STALL confirmed — dump reel internals")
		await get_tree().process_frame
	return "DEADLINE"


func _auto_consume(duel: DuelController) -> void:
	# 最小生存策略：低血用治疗、干扰声明时用净化——走真实 consumable_system.use 链路
	if duel.player_hp < duel.player_hp_max * 4 / 10:
		if _use_first_effect(duel, "heal"):
			return
	var interfered: bool = duel.pending_jam_reel >= 0 or duel.pending_lock_reel >= 0 \
		or duel.pending_chaos or duel.pending_auto_stop
	if interfered:
		_use_first_effect(duel, "purify")


func _spam_consumables_for_peace(duel: DuelController) -> void:
	# 真·最终 P3：HP 锁 1 后普通伤害无法击杀，需以恢复/净化类消耗品达成非暴力和解——
	# 只刷「恢复/净化」两类（设计定义的和解触发物）；重转卷轴等会启动异步转轮的物品不在此列。
	# 2026-11-28：P3 之前不得使用恢复品。治疗消耗品每房限一次，若在敌人 HP 尚未锁 1 时
	# 提前用掉，血锁期就只剩「任意三连」一条路，Run B 会偶发卡到 150 回合预算。
	# 以 gimmick 的 _phase3（P3 是否已进入）为准，而不是敌人 HP 比例。
	# 2026-12-03：_phase3 同名不同义——只有「勇者的阴影」是和解，abyss_erosion 等是战斗阶段。
	# 调用点已由 duel._is_run_final() 限定在末房，今天行为不变；此处按脚本身份收口，
	# 防止未来末房机制漂移后误烧恢复/净化品（回归见 counterplay_test 的 _test_p3_gate）。
	var g = duel.current_gimmick
	if g == null:
		return
	if not String(g.get_script().resource_path).ends_with("shadow_projection_gimmick.gd"):
		return
	var p3 = g.get("_phase3")
	if p3 == null or not bool(p3):
		return
	var snapshot := duel.consumable_slots.duplicate()
	for it in snapshot:
		var res: Resource = load(it["path"])
		if res == null or not (res.effect in ["heal", "purify", "cleanse"]):
			continue
		var guard := 0
		while duel.consumable_slots.has(it):
			# 2026-09-22 修：ConsumableSystem.use() 在非 PLAYING 时直接 return（不扣次、不移除槽位）。
			# 第一支恢复品触发非暴力和解后 game_state 即离场，若腰带里还有第二支同类物品，
			# 本 while 永不退出 → CPU 100% 空转、日志停在「已用尽，移出腰带」，整套 smoke 假死。
			if duel.game_state != DuelController.FlowState.PLAYING:
				return
			duel.consumable_system.use(it["uid"])
			# T3-J4：治疗消耗品每房一次；同一房内后续治疗会被拒绝且不移除槽位，
			# 不能再用 while 等它消失（否则 guard 必然超限）。用完本房唯一一次即停。
			if String(res.effect) == "heal" and bool(duel.heal_consumable_used_this_room):
				break
			guard += 1
			if guard > 64:   # 兜底：测试绝不允许挂死
				_fail("消耗品刷取未收敛（uid=%s，仍未被移除）" % str(it.get("uid", "?")))
				return


func _use_first_effect(duel: DuelController, effect: String) -> bool:
	for it in duel.consumable_slots:
		var res: Resource = load(it["path"])
		if res != null and res.effect == effect:
			duel.consumable_system.use(it["uid"])
			return true
	return false
func _check_invariants(duel: DuelController, phase_track: Dictionary) -> void:
	# 2026-12-01：敌人血量非负改为**无条件**断言——致死伤害已在 apply_enemy_damage 钳到 0，
	# 任何超杀都不该留下负血；此前只在 PLAYING 采样，超杀若恰好落在过渡回合就漏检。
	# 上限仍只在战斗态检查（本回合内已翻 WON/LOST 的过渡回合允许溢出）。
	_check(duel.enemy_hp >= 0, "敌人血量非负（%d/%d @%s）" % [duel.enemy_hp, duel.enemy_hp_max, duel.enemy_name])
	if duel.game_state == DuelController.FlowState.PLAYING:
		_check(duel.player_hp <= duel.player_hp_max and duel.player_hp >= 0, "玩家 HP 界内")
		_check(duel.enemy_hp <= duel.enemy_hp_max,
			"敌人血量不超上限（%d/%d @%s）" % [duel.enemy_hp, duel.enemy_hp_max, duel.enemy_name])
	_check(duel.enemy_armor >= 0, "护甲非负")
	_check(duel.charge_points >= 0 and duel.charge_points <= int(DuelController.BALANCE.charge_max), "充能界内")
	_check(int(duel.gold) >= 0, "金币非负")
	_check(int(duel.meta.get("anvil_points", 0)) >= 0, "铁砧点非负")
	# 相位布尔单调：一旦翻 true 不许回 false（跨回合观察）
	if duel.current_gimmick == null:
		return
	for name in phase_track.keys():
		var now_v = duel.current_gimmick.get(name)
		if now_v == null:
			continue
		if bool(now_v) and not bool(phase_track[name]):
			phase_track[name] = true
			_log("PHASE|%s|%s→true" % [duel.current_gimmick.get_script().get_global_name(), name])
		elif not bool(now_v) and bool(phase_track[name]):
			_fail("相位回退 gimmick.%s true→false" % name)


func _track_init(duel: DuelController, track: Dictionary) -> void:
	track.clear()
	if duel.current_gimmick == null:
		return
	for p in duel.current_gimmick.get_script().get_script_property_list():
		if String(p.name).begins_with("_phase") and p.type == TYPE_BOOL:
			track[p.name] = bool(duel.current_gimmick.get(p.name))


# ---------------------------------------------------------------- L3 探针

func _probe_all_bosses(duel: DuelController) -> void:
	var bosses: Array[RoomData] = []
	for r in duel.ALL_ROOMS:
		if r.kind == "boss":
			bosses.append(r)
	_log("PROBE|count|%d" % bosses.size())
	for r in bosses:
		_probe_boss(duel, r)


func _probe_boss(duel: DuelController, r: RoomData) -> void:
	seed(7000 + int(r.act) * 100 + r.name.hash() % 97)
	duel._reset_run_state()
	var rooms: Array[RoomData] = [r]
	duel.ROOMS = rooms
	duel._build_pool(duel.selected_loadout)
	duel._start_room(0)
	duel.player_hp_max = GOD_HP
	duel.player_hp = GOD_HP
	duel.player_shield = 0
	var g = duel.current_gimmick
	_check(g != null, "%s gimmick 实例化" % r.name)
	if g == null:
		return
	var flipped := {}
	for i in 4:
		duel._begin_player_turn()
		duel.enemy_system.take_turn()
		_check(duel.player_hp >= 0, "%s 第%d轮敌攻后状态一致" % [r.name, i + 1])
		duel.player_hp = GOD_HP    # 探针专注相位机
	# 逐阈值压血：跨 _phase2/_phase3 血线后 on_damaged 应置位对应布尔。
	# 字段缺失/为零**只**在显式免检清单内才合法 SKIP；清单外一律 FAIL。
	for stage in [["2", "_phase2_hp_ratio", "_phase2"], ["3", "_phase3_hp_ratio", "_phase3"]]:
		var ratio_v = g.get(stage[1])
		var flag: String = stage[2]
		if ratio_v == null or float(ratio_v) <= 0.0:
			var why := _phase_exempt_reason(r.name, stage[1])
			if why == "":
				_fail("%s 缺 %s 且不在免检清单（新 BOSS 必须显式登记，不得默默跳过）" % [r.name, stage[1]])
			else:
				_skip("%s 设计上无 %s（免检：%s）" % [r.name, stage[1], why])
			continue
		duel.enemy_hp = maxi(1, int(float(duel.enemy_hp_max) * float(ratio_v)) - 1)
		g.on_damaged(duel, 5)
		var fv = g.get(flag)
		if fv != null:
			_check(bool(fv), "%s 跨越 %s → %s 置位" % [r.name, stage[1], flag])
			flipped[flag] = true
		else:
			_fail("%s 有 %s 但没有 %s 标志（相位实现不完整）" % [r.name, stage[1], flag])
	g.on_special_triple(duel)
	if g.has_method("on_turn_resolved"):
		g.on_turn_resolved(duel)
	for i in 2:
		duel._begin_player_turn()
		duel.enemy_system.take_turn()
		duel.player_hp = GOD_HP
	for name in flipped.keys():
		var still = g.get(name)
		_check(still != null and bool(still), "%s %s 保持置位" % [r.name, name])
	_log("PROBE|ok|%s|phases=%s" % [r.name, ",".join(flipped.keys()) if not flipped.is_empty() else "cycle-only"])

# 免检清单查询：返回 "" = 不在清单（探针应判 FAIL）。
func _phase_exempt_reason(boss_name: String, field: String) -> String:
	return BossPhaseExempt.reason(boss_name, field)


# 免检清单总长度 = 本次运行合法的 skipped 上限/定值。
func _phase_exempt_total() -> int:
	return BossPhaseExempt.total()


# ---------------------------------------------------------------- 工具

# Step 8：普通/精英胜利后的战利品三选一检查（只在 bot 结算前读，不改任何状态）。
func _loot_phase_stats(duel: DuelController) -> void:
	if not duel.room_flow.post_battle_active:
		return
	_loot_check_pending = true
	_loot_offers += 1
	var view: Dictionary = duel.room_flow.loot_view()
	if not bool(view.get("ok", false)):
		_loot_bad_ok += 1
	var opts: Array = view.get("options", [])
	if opts.size() != 3:
		_loot_bad_count += 1
	var q := String(view.get("quality", ""))
	_loot_quality[q] = int(_loot_quality.get(q, 0)) + 1
	var paths := {}
	for o in opts:
		var od: Dictionary = o
		# 2026-11-20 更新：新 Draft 系统单卡品质独立，不再要求三项同层；
		# 改统计"候选缺少合法品质名"作为异常。
		if String(od.get("quality_name", "")) == "":
			_loot_bad_mixed += 1
		if String(od.get("result", "")) == "" or String(od.get("condition", "")) == "":
			_loot_bad_text += 1
		if String(od.get("kind", "")) == "item":
			var p := String(od.get("path", ""))
			if paths.has(p):
				_loot_bad_dup += 1
			paths[p] = true
	if duel.room_flow.post_battle_has_growth():
		_growth_offered += 1


# bot 结算之后：本房战利品必须已结算且不可重复结算，成长位不能把流程卡住。
func _loot_settle_stats(duel: DuelController) -> void:
	if not _loot_check_pending:
		return
	_loot_check_pending = false
	if not duel._reward_system._loot_settled:
		_loot_settle_missing += 1
	else:
		var dup: Dictionary = duel._reward_system.settle_loot_offer(0)
		if bool(dup.get("ok", false)) or String(dup.get("reason", "")) != "already_settled":
			_loot_double_settle += 1
	if duel.room_flow.post_battle_active:
		_growth_flow_broken += 1


func _check_loot_summary() -> void:
	_check(_loot_offers > 0, "全流程出现战利品三选一（%d 次）" % _loot_offers)
	_check(_loot_bad_ok == 0, "战利品三选一全部生成成功（失败 %d）" % _loot_bad_ok)
	_check(_loot_bad_count == 0, "战利品始终恰好三项（违例 %d）" % _loot_bad_count)
	_check(_loot_bad_mixed == 0, "战利品每项都有合法品质名（缺失 %d）" % _loot_bad_mixed)
	_check(_loot_bad_text == 0, "战利品每项都有条件与结果文本（缺项 %d）" % _loot_bad_text)
	_check(_loot_bad_dup == 0, "战利品同组无重复路径（重复 %d）" % _loot_bad_dup)
	_check(_loot_settle_missing == 0, "每次战利品都已结算（漏结算 %d）" % _loot_settle_missing)
	_check(_loot_double_settle == 0, "战利品重复结算被拒（漏拒 %d）" % _loot_double_settle)
	_check(_growth_flow_broken == 0, "成长位出现后流程正常收尾（中断 %d / 触发 %d）"
		% [_growth_flow_broken, _growth_offered])
	_log("LOOT|offers=%d|%s|growth=%d" % [_loot_offers, _quality_line(), _growth_offered])


func _quality_line() -> String:
	var bits: Array[String] = []
	for q in LootSourceTable.QUALITIES:
		bits.append("%s=%d" % [q, int(_loot_quality.get(q, 0))])
	return "|".join(bits)


func _log(line: String) -> void:
	_report.append("SMOKE|" + line)


func _deadline_hit() -> bool:
	return Time.get_ticks_msec() - _t0 > DEADLINE_MS


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("PASS  ", label)
	else:
		_fails += 1
		printerr("FAIL  ", label)


func _fail(label: String) -> void:
	_checks += 1
	_fails += 1
	printerr("FAIL  ", label)


# 合法跳过（周期型相位机没有 _phase2/_phase3 字段）：只报数，不计入 checks。
func _skip(label: String) -> void:
	_skipped += 1
	print("SKIP  ", label)


# M1：战后成长由三槽屏统一处理；bot 的选择在 _drive_run 内直接走 auto_pick_post_battle。
