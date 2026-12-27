extends Node

const EventChoice = preload("res://tools/event_choice.gd")

# ============================================================================
# W15 · A2 含成长存活探针（只测不改值）
# 运行：
#   Godot --headless --fixed-fps 60 --path <项目> res://tools/w15_survival_probe.tscn -- \
#       --out=res://docs/_evidence/w15_2026-12-08 [--seeds=2001,...] [--act=1|2|3] [--speed=20]
#
# 与 W13 的差异（W15 §1）：
#   · 宝箱一律开启、事件按可支付交易、营地休整、战后 Draft 确定性选择、商店按策略买治疗。
#   · 真实 100 HP 起幕；尺子 B 初始构筑与 W13 相同；真实 ROOMS 房序。
#   · 每房战斗前与奖励/商店阶段用派生种子重钉随机流，同种子跨进程可复现。
#   · bot 与 W13 相同：完美停轮 + HP<40% 喝治疗 + 干扰净化 + HP<35% 抢防御符号。
#
# 策略在 docs/_evidence/w15_2026-12-08/w15_strategy.md 跑前冻结，不因读数改策略。
#
# 输出：<out>/survival_results.json
#   rows[] 每房一行；acts[] 每幕每种子一行。
# ============================================================================

const SEEDS_DEFAULT := [2001, 2002, 2003, 2004, 2005, 2006, 2007, 2008, 2009, 2010,
	2011, 2012, 2013, 2014, 2015, 2016, 2017, 2018, 2019, 2020]
const OUT_DEFAULT := "res://docs/_evidence/w15_2026-12-08"
const TURN_CAP := 120
const HEAL_PCT := 0.4
const LOW_HP_PCT := 0.6
const DEF_PCT := 0.35
const TIME_SCALE_DEFAULT := 20.0

var TURN_CAP_LOCAL := TURN_CAP

const RULER_B := {
	"1": {"id": "B1", "weapons": ["iron_sword", "fire_sword"], "skills": ["guard"],
		"charms": [], "consumables": ["heal_potion", "purify_potion"]},
	"2": {"id": "B2", "weapons": ["iron_sword", "fire_sword"], "skills": ["guard"],
		"charms": ["guard_charm"], "consumables": ["heal_potion", "purify_potion"]},
	"3": {"id": "B3", "weapons": ["fire_sword", "holy_sword"], "skills": ["holy_verdict", "aegis"],
		"charms": ["sharp_charm"], "consumables": ["heal_potion", "purify_potion"]},
}

const RIA_NORMAL := {"base": 0, "build": 1, "operation": 3}
const RIA_ELITE := {"output": 2, "operation": 4}
const RIA_BOSS := 5

const DAMAGE_EFFECTS := [
	"run_power_bonus", "run_symbol_bonus", "symbol_effect_bonus",
	"pick_perk", "flame_affinity", "learn_signature",
]
const RARITY_RANK := {"common": 0, "uncommon": 1, "rare": 2, "epic": 3}

var OUT := OUT_DEFAULT
var SEEDS: Array = SEEDS_DEFAULT
var ONLY_ACT := 0
var TIME_SCALE := TIME_SCALE_DEFAULT
var CARRY := false
var HP_OVERRIDE := 0   # W17-D4：只读扫描用——覆盖玩家起幕 HP（0 = 用 BALANCE.player_hp_base）
# 体验单（2026-12-10）：幕间锻魂路线。power=两次全选淬锋（A2 正式口径）；
# hp=两次全选磐岩（E2 生存参考，只记录不设红绿）。
var BOON_KIND := "power"
# 2026-12-12 九节点骨架复测：--node=1 时按 run_nodes 预生成 9 节点房序逐房驱动，
# ria 走 duel.node_ria_for（2026-12-13 起按幕×节点表）；默认仍为旧线性 ROOMS 口径。
var NODE_MODE := false

var duel: DuelController
var rows: Array = []
var acts: Array = []
var _t0 := 0

# 本幕计数器（_run_act 内重置）
var _reward_picks: Array = []
var _shop_spend := 0
var _shop_buys := 0
var _consumable_uses := 0

# —— W17-A1（2026-12-09）：策略质量只读账本（不改策略；供 A/B 判定与 ACT3 致死账本）——
# 逐拍一行：意图/预测伤害/实际承伤/实际回复/目标类别/药水。策略函数只多做记录，不改选择。
var _turn_log: Array = []
var _heal_events: Array = []
var _last_target_path := ""
var _last_target_kind := ""
var _cur_seed := 0
var _cur_act := 0
var _cur_idx := -1


func _ready() -> void:
	_t0 = Time.get_ticks_msec()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			OUT = arg.substr(6)
		elif arg.begins_with("--seeds="):
			SEEDS = _parse_ints(arg.substr(8))
		elif arg.begins_with("--act="):
			ONLY_ACT = int(arg.substr(6))
		elif arg.begins_with("--turncap="):
			TURN_CAP_LOCAL = int(arg.substr(10))
		elif arg.begins_with("--speed="):
			TIME_SCALE = float(arg.substr(8))
		elif arg.begins_with("--carry="):
			CARRY = int(arg.substr(8)) != 0
		elif arg.begins_with("--hp="):
			HP_OVERRIDE = int(arg.substr(5))
		elif arg.begins_with("--boon="):
			BOON_KIND = String(arg.substr(7))
		elif arg.begins_with("--node="):
			NODE_MODE = int(arg.substr(7)) != 0
	Engine.time_scale = TIME_SCALE
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	SaveSystem.reset_lobby_data()
	duel = load("res://scenes/duel/duel.tscn").instantiate() as DuelController
	duel.demo_config.enabled = false
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	duel.hud.relic_ceremony_enabled = false   # 探针不驱动佩戴仪式；BOSS 奖励直接进奖励屏
	await _run_all()
	_write_outputs()
	_print_summary()
	print("W15SURV|DONE|rows=%d|acts=%d|elapsed=%dms" % [
		rows.size(), acts.size(), Time.get_ticks_msec() - _t0])
	SaveSystem.reset_lobby_data()
	get_tree().quit(0)


func _run_all() -> void:
	if CARRY:
		for seed_v in SEEDS:
			var res: Dictionary = await _run_run(int(seed_v))
			rows.append_array(res["rooms"])
			acts.append_array(res["acts"])
			for sm in res["acts"]:
				print("W15SURV|CARRY|seed=%d|act=%d|reached=%s|end_hp=%d/%d|ratio=%.3f|dead=%s|heal=%d|rooms=%d|gold=%d" % [
					int(seed_v), int(sm["act"]), str(bool(sm.get("reached", true))),
					int(sm["end_hp"]), int(sm["hp_max"]), float(sm["end_ratio"]),
					str(bool(sm["dead"])), int(sm["heal_total"]), int(sm["rooms"]),
					int(sm["gold_end"])])
		return
	var act_list: Array[int] = [1, 2, 3]
	if ONLY_ACT > 0:
		act_list = [ONLY_ACT]
	for seed_v in SEEDS:
		for a in act_list:
			var res: Dictionary = await _run_act(int(seed_v), int(a))
			rows.append_array(res["rooms"])
			acts.append(res["summary"])
			var sm: Dictionary = res["summary"]
			print("W15SURV|ACT|seed=%d|act=%d|end_hp=%d/%d|ratio=%.3f|dead=%s|heal=%d|rooms=%d|gold=%d|spend=%d" % [
				int(seed_v), int(a), int(sm["end_hp"]), int(sm["hp_max"]),
				float(sm["end_ratio"]), str(bool(sm["dead"])), int(sm["heal_total"]),
				int(sm["rooms"]), int(sm["gold_end"]), int(sm["shop_spend"])])


func _run_act(seed_v: int, act: int) -> Dictionary:
	if NODE_MODE:
		return await _run_act_node(seed_v, act)
	var ruler: Dictionary = RULER_B.get(str(clampi(act, 1, 3)), RULER_B["1"])
	_apply_ruler(ruler)
	seed(seed_v)
	duel.forced_run_seed = seed_v
	# 与 W12/W13 同一初始化入口：full_reset 建 ROOMS / 重置局内状态 / 真实 HP=base。
	duel._confirm_loadout()
	await get_tree().process_frame
	_prepare_act_hp()

	var entries: Array = []
	for i in duel.ROOMS.size():
		var r: RoomData = duel.ROOMS[i]
		if int(r.act) == act:
			entries.append({"idx": i, "room": r})
	return await _drive_rooms(seed_v, act, entries)


# 2026-12-12 九节点复测：按 run_nodes 预生成本幕 9 节点房序（固定节点 + 幕间选中内容），
# 再沿用同一逐房驱动。幕间内容按「宝箱 > 事件 > 商店」取第一合法项（跑前冻结）。
func _run_act_node(seed_v: int, act: int) -> Dictionary:
	var ruler: Dictionary = RULER_B.get(str(clampi(act, 1, 3)), RULER_B["1"])
	_apply_ruler(ruler)
	seed(seed_v)
	duel.forced_run_seed = seed_v
	duel.node_mode_override = true
	duel._confirm_loadout()
	await get_tree().process_frame
	_prepare_act_hp()
	# 探针不驱动章节头，也不让战后自动推进节点：锁定 pending 哨兵，由探针按预生成房序逐房驱动。
	if duel._chapter_intro != null:
		duel._chapter_intro.hide()
	duel._chapter_pending_next_idx = 0
	duel.in_interroom = false

	var rn = duel.run_nodes
	if rn == null:
		return {"rooms": [], "summary": {}}
	rn.reset_run()
	rn.begin_act(act)
	var entries: Array = []
	duel.ROOMS.clear()
	while not rn.act_done():
		if rn.is_choice_node():
			rn.prepare_current()
			if rn.route_reel == null or rn.route_reel.cells.is_empty():
				rn.advance()
				continue
			if rn.reel_requires_spin():
				rn.route_reel.spin()
				rn.route_reel.advance(0.5 + 0.1 * float(rn.index % 4))
				rn.route_reel.stop()
				rn.route_reel.advance(0.2)
				rn.commit_reel_result()
			else:
				rn.choose(0)
		var r: RoomData = rn.materialize_node()
		if r == null:
			rn.advance()
			continue
		var idx := entries.size()
		entries.append({"idx": idx, "room": r})
		duel.ROOMS.append(r)
		rn.advance()
	duel.current_act = act
	return await _drive_rooms(seed_v, act, entries)


func _prepare_act_hp() -> void:
	var base_hp: int = HP_OVERRIDE if HP_OVERRIDE > 0 else int(duel.BALANCE.player_hp_base)
	duel.player_hp_max = base_hp
	duel.player_hp = duel.player_hp_max
	duel.readability.apply_preset("readable")
	_reward_picks = []
	_shop_spend = 0
	_shop_buys = 0
	_consumable_uses = 0


func _interlude_pick(cands: Array) -> int:
	for want in ["chest", "event", "shop"]:
		for i in cands.size():
			if String((cands[i] as Dictionary).get("kind", "")) == want:
				return i
	return 0


func _drive_rooms(seed_v: int, act: int, entries: Array) -> Dictionary:
	var out_rooms: Array = []
	var dead := false
	var heal_total := 0
	var killed_at := -1
	for pos in entries.size():
		var idx: int = int(entries[pos]["idx"])
		var room: RoomData = entries[pos]["room"]
		var kind := String(room.kind)
		if kind == "chest":
			out_rooms.append(await _run_chest(seed_v, act, idx, room))
			continue
		if kind == "event":
			out_rooms.append(await _run_event(seed_v, act, idx, room))
			continue
		if kind == "camp":
			var camp_row: Dictionary = await _run_camp(seed_v, act, idx, room)
			heal_total += int(camp_row["heal_total"])
			out_rooms.append(camp_row)
			continue
		if kind == "shop":
			continue   # 商店候选不做房内驱动（shop 策略在战后/歇期统一执行）
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue

		var hp0: int = int(duel.player_hp)
		var max0: int = int(duel.player_hp_max)
		var d0: int = int(duel._telemetry.damage_taken)
		var h0: int = int(duel._telemetry.heal_total)
		var gold0: int = int(duel.gold)
		var uses0: int = _consumable_uses
		# 每房重钉随机流；连续性由 HP/消耗品/金币/成长状态承担。
		seed(int((seed_v * 131 + idx * 977 + act * 7919) & 0x7fffffff))
		duel.in_interroom = false
		var ria := _ria_for(room)
		duel.start_room_data(room, idx, ria, false)
		duel.game_state = DuelController.FlowState.PLAYING
		duel._busy = false
		duel.readability.apply_preset("readable")
		await get_tree().process_frame

		var loop := 0
		while loop < TURN_CAP_LOCAL:
			loop += 1
			if duel.game_state != DuelController.FlowState.PLAYING:
				break
			# W17-A1：逐拍只读摄影（意图在上一拍末已宣告；此刻就是玩家看到的下一拍）。
			var intent_snap: Dictionary = _intent_snapshot()
			var pred: int = _predicted_damage()
			var hp_pre: int = int(duel.player_hp)
			var t0d: int = int(duel._telemetry.damage_taken)
			var t0h: int = int(duel._telemetry.heal_total)
			var t0b: int = int(duel._telemetry.damage_blocked)
			var e0: int = int(duel.enemy_hp)
			var heal_used: bool = _auto_consume(seed_v, act, idx)
			var hp_post: int = int(duel.player_hp)
			var err: String = await _play_turn()
			_record_turn(seed_v, act, idx, hp_pre, hp_post, pred, intent_snap, heal_used, t0d, t0h, t0b, e0)
			if err != "OK":
				break

		var terminal := "CAP"
		if duel.peaceful_win:
			terminal = "WON_PEACE"
		elif duel.game_state == DuelController.FlowState.WON or int(duel.enemy_hp) <= 0:
			terminal = "WON"
		elif duel.game_state == DuelController.FlowState.LOST:
			terminal = "LOST"

		var reward_txt := ""
		if terminal == "WON" or terminal == "WON_PEACE":
			if kind == "boss":
				await _settle_boss_reward(seed_v, act, idx)
				reward_txt = "BOSS_SKIP"
			else:
				reward_txt = await _settle_post_battle(seed_v, act, idx)
			await _shop_strategy(seed_v, act, idx)
		elif terminal == "CAP":
			# 未决出胜负：本房不计奖励，继续下一房。
			pass

		var dmg: int = int(duel._telemetry.damage_taken) - d0
		var heal: int = int(duel._telemetry.heal_total) - h0
		heal_total += heal
		var hp_end: int = maxi(0, int(duel.player_hp))
		var row_dead := terminal == "LOST"
		if row_dead:
			hp_end = 0
		out_rooms.append({
			"name": String(room.name), "act": act, "kind": kind,
			"duty": String(room.duty), "ria": ria, "idx": idx, "seed": seed_v,
			"turns": int(duel.turn_count), "terminal": terminal,
			"hp_start": hp0, "hp_end": hp_end, "hp_max": max0,
			"damage_taken": dmg, "heal_total": heal, "dead": row_dead,
			"reward": reward_txt,
			"gold_start": gold0, "gold_end": int(duel.gold),
			"consumable_uses": _consumable_uses - uses0,
		})
		if row_dead:
			dead = true
			killed_at = idx
			for rest in range(pos + 1, entries.size()):
				var rr: RoomData = entries[rest]["room"]
				var rk := String(rr.kind)
				if rk != "normal" and rk != "elite" and rk != "boss":
					continue
				out_rooms.append({
					"name": String(rr.name), "act": act, "kind": rk,
					"duty": String(rr.duty), "ria": _ria_for(rr), "idx": int(entries[rest]["idx"]), "seed": seed_v,
					"turns": 0, "terminal": "SKIP_DEAD",
					"hp_start": 0, "hp_end": 0, "hp_max": max0,
					"damage_taken": 0, "heal_total": 0, "dead": true,
					"reward": "", "gold_start": int(duel.gold), "gold_end": int(duel.gold),
					"consumable_uses": 0,
				})
			break

	var end_hp := 0 if dead else int(duel.player_hp)
	var hp_max := int(duel.player_hp_max)
	var summary := {
		"act": act, "seed": seed_v, "dead": dead, "killed_at_idx": killed_at,
		"end_hp": end_hp, "hp_max": hp_max,
		"end_ratio": (float(end_hp) / float(hp_max)) if hp_max > 0 else 0.0,
		"heal_total": heal_total, "rooms": out_rooms.size(),
		"gold_end": int(duel.gold), "shop_spend": _shop_spend, "shop_buys": _shop_buys,
		"consumable_uses": _consumable_uses, "reward_picks": _reward_picks.duplicate(),
	}
	return {"rooms": out_rooms, "summary": summary}


# 连续 25 房 carry 对照（W16-A2）：整局从 100 HP 起，跨幕保留 HP/金币/成长/消耗品；
# 幕间只走真实 grant_act_boon（+8 伤害，不回 HP），不重新起幕。
func _run_run(seed_v: int) -> Dictionary:
	var out_rooms: Array = []
	var out_acts: Array = []
	_apply_ruler(RULER_B["1"])
	seed(seed_v)
	duel.forced_run_seed = seed_v
	duel._confirm_loadout()
	await get_tree().process_frame
	var base_hp: int = HP_OVERRIDE if HP_OVERRIDE > 0 else int(duel.BALANCE.player_hp_base)
	duel.player_hp_max = base_hp
	duel.player_hp = duel.player_hp_max
	duel.readability.apply_preset("readable")

	_reward_picks = []
	_shop_spend = 0
	_shop_buys = 0
	_consumable_uses = 0

	var last_act := 0
	var act_end := {}
	var act_max := {}
	var act_heal := {}
	var act_room_count := {}
	var act_spend := {}
	var act_buys := {}
	var run_heal := 0
	var dead := false
	var killed_at := -1
	var killed_act := -1

	for idx in duel.ROOMS.size():
		var room: RoomData = duel.ROOMS[idx]
		var act := int(room.act)
		if last_act != 0 and act != last_act:
			act_end[last_act] = int(duel.player_hp)
			act_max[last_act] = int(duel.player_hp_max)
			act_heal[last_act] = run_heal
			act_spend[last_act] = _shop_spend
			act_buys[last_act] = _shop_buys
		if last_act == 0:
			last_act = act
		if int(duel.current_act) < act:
			duel.growth.grant_act_boon(act, BOON_KIND)   # 真实幕间锻魂：power=+8 伤害 / hp=+15 最大生命
		var kind := String(room.kind)
		if kind == "chest":
			out_rooms.append(await _run_chest(seed_v, act, idx, room))
			act_room_count[act] = int(act_room_count.get(act, 0)) + 1
			continue
		if kind == "event":
			out_rooms.append(await _run_event(seed_v, act, idx, room))
			act_room_count[act] = int(act_room_count.get(act, 0)) + 1
			continue
		if kind == "camp":
			var camp_row: Dictionary = await _run_camp(seed_v, act, idx, room)
			run_heal += int(camp_row["heal_total"])
			out_rooms.append(camp_row)
			act_room_count[act] = int(act_room_count.get(act, 0)) + 1
			continue
		if kind != "normal" and kind != "elite" and kind != "boss":
			continue

		var hp0: int = int(duel.player_hp)
		var max0: int = int(duel.player_hp_max)
		var d0: int = int(duel._telemetry.damage_taken)
		var h0: int = int(duel._telemetry.heal_total)
		var gold0: int = int(duel.gold)
		var uses0: int = _consumable_uses
		seed(int((seed_v * 131 + idx * 977 + act * 7919) & 0x7fffffff))
		duel.in_interroom = false
		var ria := _ria_for(room)
		duel.start_room_data(room, idx, ria, false)
		duel.game_state = DuelController.FlowState.PLAYING
		duel._busy = false
		duel.readability.apply_preset("readable")
		await get_tree().process_frame

		var loop := 0
		while loop < TURN_CAP_LOCAL:
			loop += 1
			if duel.game_state != DuelController.FlowState.PLAYING:
				break
			# W17-A1：逐拍只读摄影（与 _run_act 同口径）。
			var intent_snap: Dictionary = _intent_snapshot()
			var pred: int = _predicted_damage()
			var hp_pre: int = int(duel.player_hp)
			var t0d: int = int(duel._telemetry.damage_taken)
			var t0h: int = int(duel._telemetry.heal_total)
			var t0b: int = int(duel._telemetry.damage_blocked)
			var e0: int = int(duel.enemy_hp)
			var heal_used: bool = _auto_consume(seed_v, act, idx)
			var hp_post: int = int(duel.player_hp)
			var err: String = await _play_turn()
			_record_turn(seed_v, act, idx, hp_pre, hp_post, pred, intent_snap, heal_used, t0d, t0h, t0b, e0)
			if err != "OK":
				break

		var terminal := "CAP"
		if duel.peaceful_win:
			terminal = "WON_PEACE"
		elif duel.game_state == DuelController.FlowState.WON or int(duel.enemy_hp) <= 0:
			terminal = "WON"
		elif duel.game_state == DuelController.FlowState.LOST:
			terminal = "LOST"

		var reward_txt := ""
		if terminal == "WON" or terminal == "WON_PEACE":
			if kind == "boss":
				await _settle_boss_reward(seed_v, act, idx)
				reward_txt = "BOSS_SKIP"
			else:
				reward_txt = await _settle_post_battle(seed_v, act, idx)
			await _shop_strategy(seed_v, act, idx)
		elif terminal == "CAP":
			pass

		var dmg: int = int(duel._telemetry.damage_taken) - d0
		var heal: int = int(duel._telemetry.heal_total) - h0
		run_heal += heal
		var hp_end: int = maxi(0, int(duel.player_hp))
		var row_dead := terminal == "LOST"
		if row_dead:
			hp_end = 0
		out_rooms.append({
			"name": String(room.name), "act": act, "kind": kind,
			"duty": String(room.duty), "ria": ria, "idx": idx, "seed": seed_v,
			"turns": int(duel.turn_count), "terminal": terminal,
			"hp_start": hp0, "hp_end": hp_end, "hp_max": max0,
			"damage_taken": dmg, "heal_total": heal, "dead": row_dead,
			"reward": reward_txt,
			"gold_start": gold0, "gold_end": int(duel.gold),
			"consumable_uses": _consumable_uses - uses0,
		})
		act_room_count[act] = int(act_room_count.get(act, 0)) + 1
		if row_dead:
			dead = true
			killed_at = idx
			killed_act = act
			for rest in range(idx + 1, duel.ROOMS.size()):
				var rr: RoomData = duel.ROOMS[rest]
				var rk := String(rr.kind)
				if rk != "normal" and rk != "elite" and rk != "boss":
					continue
				out_rooms.append({
					"name": String(rr.name), "act": int(rr.act), "kind": rk,
					"duty": String(rr.duty), "ria": _ria_for(rr), "idx": rest, "seed": seed_v,
					"turns": 0, "terminal": "SKIP_DEAD",
					"hp_start": 0, "hp_end": 0, "hp_max": max0,
					"damage_taken": 0, "heal_total": 0, "dead": true,
					"reward": "", "gold_start": int(duel.gold), "gold_end": int(duel.gold),
					"consumable_uses": 0,
				})
			break

	if not dead:
		act_end[last_act] = int(duel.player_hp)
		act_max[last_act] = int(duel.player_hp_max)
		act_heal[last_act] = run_heal
		act_spend[last_act] = _shop_spend
		act_buys[last_act] = _shop_buys
	else:
		act_end[killed_act] = 0
		act_max[killed_act] = int(duel.player_hp_max)
		act_heal[killed_act] = run_heal
		act_spend[killed_act] = _shop_spend
		act_buys[killed_act] = _shop_buys

	for a in [1, 2, 3]:
		var reached := act_end.has(a)
		var end_hp := int(act_end.get(a, 0))
		var hp_max := int(act_max.get(a, int(duel.BALANCE.player_hp_base)))
		out_acts.append({
			"act": a, "seed": seed_v, "carry": true, "reached": reached,
			"dead": (dead and a >= killed_act),
			"killed_at_idx": (killed_at if a == killed_act else -1),
			"end_hp": end_hp, "hp_max": hp_max,
			"end_ratio": (float(end_hp) / float(hp_max)) if hp_max > 0 else 0.0,
			"heal_total": int(act_heal.get(a, run_heal)),
			"rooms": int(act_room_count.get(a, 0)),
			"gold_end": int(duel.gold), "shop_spend": int(act_spend.get(a, _shop_spend)),
			"shop_buys": int(act_buys.get(a, _shop_buys)),
			"consumable_uses": _consumable_uses, "reward_picks": _reward_picks.duplicate(),
		})
	return {"rooms": out_rooms, "acts": out_acts}


func _run_chest(seed_v: int, act: int, idx: int, room: RoomData) -> Dictionary:
	var hp0: int = int(duel.player_hp)
	var max0: int = int(duel.player_hp_max)
	seed(int((seed_v * 401 + idx * 1229 + act * 7919) & 0x7fffffff))
	duel.in_interroom = false
	duel._start_linear_special(idx)
	await get_tree().process_frame
	var params: Dictionary = room.gimmick_params
	var pick := "%s:%s" % [String(params.get("category", "")), String(params.get("item_path", ""))]
	duel._linear_chest_open()
	await get_tree().process_frame
	_reward_picks.append({"idx": idx, "kind": "chest", "pick": pick})
	return {
		"name": String(room.name), "act": act, "kind": "chest", "duty": "",
		"ria": -1, "idx": idx, "seed": seed_v, "turns": 0, "terminal": "CHEST",
		"hp_start": hp0, "hp_end": int(duel.player_hp), "hp_max": max0,
		"damage_taken": 0, "heal_total": 0, "dead": false,
		"reward": pick, "gold_start": int(duel.gold), "gold_end": int(duel.gold),
		"consumable_uses": 0,
	}


func _run_event(seed_v: int, act: int, idx: int, room: RoomData) -> Dictionary:
	var hp0: int = int(duel.player_hp)
	var max0: int = int(duel.player_hp_max)
	var gold0: int = int(duel.gold)
	seed(int((seed_v * 409 + idx * 1231 + act * 7919) & 0x7fffffff))
	duel.in_interroom = false
	duel._start_linear_special(idx)
	await get_tree().process_frame
	var params: Dictionary = room.gimmick_params
	var opts: Array = params.get("options", [])
	var sel: Array = params.get("selectable", [])
	var pick := "abandon"
	var chosen: int = -1
	for i in sel.size():
		if bool(sel[i]):
			chosen = i
			break
	if chosen >= 0:
		pick = String((opts[chosen] as Dictionary).get("label", "option%d" % chosen))
	EventChoice.choose(duel)
	await get_tree().process_frame
	# 事件结算后是房间歇态；补一次货架，保证后续商店策略有货。
	if duel._shop_system.shop_offers.is_empty():
		duel._roll_shop()
	await _shop_strategy(seed_v, act, idx)
	_reward_picks.append({"idx": idx, "kind": "event", "pick": pick})
	return {
		"name": String(room.name), "act": act, "kind": "event", "duty": "",
		"ria": -1, "idx": idx, "seed": seed_v, "turns": 0, "terminal": "EVENT",
		"hp_start": hp0, "hp_end": int(duel.player_hp), "hp_max": max0,
		"damage_taken": 0, "heal_total": 0, "dead": false,
		"reward": pick, "gold_start": gold0, "gold_end": int(duel.gold),
		"consumable_uses": 0,
	}


func _run_camp(seed_v: int, act: int, idx: int, room: RoomData) -> Dictionary:
	var hp0: int = int(duel.player_hp)
	var max0: int = int(duel.player_hp_max)
	var h0: int = int(duel._telemetry.heal_total)
	seed(int((seed_v * 419 + idx * 1237 + act * 7919) & 0x7fffffff))
	duel.in_interroom = false
	duel._start_linear_camp(idx)
	await get_tree().process_frame
	duel._linear_camp_rest()
	await get_tree().process_frame
	var gained: int = int(duel._telemetry.heal_total) - h0
	await _shop_strategy(seed_v, act, idx)
	return {
		"name": String(room.name), "act": act, "kind": "camp", "duty": "",
		"ria": -1, "idx": idx, "seed": seed_v, "turns": 0, "terminal": "CAMP",
		"hp_start": hp0, "hp_end": int(duel.player_hp), "hp_max": max0,
		"damage_taken": 0, "heal_total": gained, "dead": false,
		"reward": "rest", "gold_start": int(duel.gold), "gold_end": int(duel.gold),
		"consumable_uses": 0,
	}


func _settle_post_battle(seed_v: int, act: int, idx: int) -> String:
	# 等 HUD 把战后 Draft 打开（击杀演出结束后才 begin_post_battle）。
	var waited := 0
	while not duel.room_flow.post_battle_active and waited < 900:
		waited += 1
		await get_tree().process_frame
	if not duel.room_flow.post_battle_active:
		return "NO_REWARD"
	seed(int((seed_v * 173 + idx * 1009 + act * 7919) & 0x7fffffff))
	var view: Dictionary = duel._reward_system.loot_offer_view()
	var opts: Array = view.get("options", [])
	var pick := _choose_draft_option(opts)
	if pick.is_empty():
		duel._on_reward_skip_pressed()
		_reward_picks.append({"idx": idx, "kind": "battle", "pick": "skip"})
		return "skip"
	var label := "%s:%s" % [String(pick.get("effect_id", "")), String(pick.get("title", ""))]
	# 武器替换在 controller 层走真实替换路径；其余走 Draft 结算。
	if String(pick.get("effect_id", "")) in ["weapon_replace", "weapon_swap", "weapon_acquire"] \
			and bool(pick.get("needs_replace", false)):
		var old_path := _lowest_power_equipped()
		duel._apply_reward_weapon_replace(String(pick.get("path", "")), old_path)
	else:
		var i := int(pick.get("_index", 0))
		var res: Dictionary = duel._reward_system.settle_loot_offer(i)
		if not bool(res.get("ok", false)):
			duel._reward_system.settle_loot_skip()
		duel.room_flow.after_loot_settled()
	await get_tree().process_frame
	_reward_picks.append({"idx": idx, "kind": "battle", "pick": label})
	return label


func _choose_draft_option(opts: Array) -> Dictionary:
	var hp_ratio := float(duel.player_hp) / float(maxi(1, duel.player_hp_max))
	# 1) 低血：治疗/护盾/最大生命类。
	if hp_ratio < LOW_HP_PCT:
		for i in opts.size():
			var o: Dictionary = opts[i]
			if String(o.get("effect_id", "")) in ["heal", "shield_next_battle", "max_hp", "maxhp"]:
				o = o.duplicate()
				o["_index"] = i
				return o
	# 2) 最高稀有度伤害/技能（同级按展示顺序；> 保持首个）。
	var best: Dictionary = {}
	var best_rank := -1
	for i in opts.size():
		var o: Dictionary = opts[i]
		if not (String(o.get("effect_id", "")) in DAMAGE_EFFECTS):
			continue
		var r := int(RARITY_RANK.get(String(o.get("rarity", "common")), 0))
		if r > best_rank:
			best_rank = r
			best = o.duplicate()
			best["_index"] = i
	if not best.is_empty():
		return best
	# 3) 武器：只接受严格高于当前最低 base_power 的来武器。
	var lowest := _lowest_power_equipped_value()
	for i in opts.size():
		var o: Dictionary = opts[i]
		if not (String(o.get("effect_id", "")) in ["weapon_replace", "weapon_swap", "weapon_acquire"]):
			continue
		var path := String(o.get("path", ""))
		var wd = load(path)
		if wd == null:
			continue
		if float(wd.base_power) > lowest:
			o = o.duplicate()
			o["_index"] = i
			return o
	return {}


func _lowest_power_equipped_value() -> float:
	var lo := INF
	for p in duel.selected_loadout:
		var wd = load(String(p))
		if wd != null:
			lo = minf(lo, float(wd.base_power))
	return lo if lo != INF else 0.0


func _lowest_power_equipped() -> String:
	var lo := INF
	var path := ""
	for p in duel.selected_loadout:
		var wd = load(String(p))
		if wd != null and float(wd.base_power) < lo:
			lo = float(wd.base_power)
			path = String(p)
	return path


func _settle_boss_reward(_seed_v: int, _act: int, _idx: int) -> void:
	var waited := 0
	while (duel.hud.reward_screen == null or not duel.hud.reward_screen.visible) and waited < 900:
		waited += 1
		await get_tree().process_frame
	# BOSS 奖励发生在幕终，不进入后续战斗；按冻结策略跳过。
	duel._on_reward_skip_pressed()
	await get_tree().process_frame


func _shop_strategy(seed_v: int, act: int, idx: int) -> void:
	if not duel.in_interroom:
		return
	if int(duel.player_hp) >= int(float(duel.player_hp_max) * LOW_HP_PCT):
		return
	if duel._shop_system.shop_offers.is_empty():
		seed(int((seed_v * 211 + idx * 1117 + act * 7919) & 0x7fffffff))
		duel._roll_shop()
	for offer in duel._shop_system.shop_offers:
		if bool(offer.get("sold", false)):
			continue
		if String(offer.get("kind", "")) != "active":
			continue
		var data = load(String(offer.get("path", "")))
		if data == null or String(data.effect) != "heal":
			continue
		if int(offer.get("price", 9999)) > int(duel.gold):
			continue
		if duel.consumable_slots.size() >= duel.CONSUMABLE_CAP:
			continue
		seed(int((seed_v * 223 + idx * 1123 + act * 7919) & 0x7fffffff))
		var g0 := int(duel.gold)
		duel._on_shop_buy_pressed(offer)
		var spent := g0 - int(duel.gold)
		if spent > 0:
			_shop_spend += spent
			_shop_buys += 1
		return


func _ria_for(room: RoomData) -> int:
	if NODE_MODE:
		# 2026-12-13 中档爬坡：ria 按幕×节点表（普通 2/3/4 起 … 精英 4/5/6、幕底 5/6/7、最终 8）；
		# 营地与特殊房仍为 -1。取值真源在 DuelController.node_ria_for。
		return int(duel.node_ria_for(room))
	var kind := String(room.kind)
	var duty := String(room.duty)
	if kind == "normal":
		return int(RIA_NORMAL.get(duty, 0))
	if kind == "elite":
		return int(RIA_ELITE.get(duty, 2))
	if kind == "boss":
		return RIA_BOSS
	return 0


func _apply_ruler(ruler: Dictionary) -> void:
	var weapons: Array[String] = []
	for stem in ruler["weapons"]:
		weapons.append(_find_weapon(stem))
	duel.selected_loadout.assign(weapons)
	var skills: Array[String] = []
	for stem in ruler["skills"]:
		skills.append("res://resources/skills/%s.tres" % String(stem))
	duel.selected_skills.assign(skills)
	var consumables: Array[String] = []
	for stem in ruler["consumables"]:
		consumables.append("res://resources/consumables/%s.tres" % String(stem))
	duel.selected_consumables.assign(consumables)
	var charms: Array[String] = []
	for stem in ruler["charms"]:
		charms.append(_find_charm(stem))
	duel.selected_charms.assign(charms)
	duel.skill_max = maxi(1, ruler["skills"].size())
	duel.charm_max = maxi(1, ruler["charms"].size())


func _find_weapon(stem: String) -> String:
	for p in duel.WEAPON_POOL:
		if p.ends_with("/" + stem + ".tres"):
			return p
	return duel.WEAPON_POOL[0]


func _find_charm(stem: String) -> String:
	for p in duel.ITEM_POOL:
		if p.ends_with("/" + stem + ".tres"):
			return p
	return ""


func _auto_consume(seed_v: int, act: int, idx: int) -> bool:
	# W17-A1：只记录「何时喝药」，不改触发条件（策略修正留到 B 组）。
	var used := false
	if duel.player_hp < int(duel.player_hp_max * HEAL_PCT):
		var hp_before := int(duel.player_hp)
		var mx := int(duel.player_hp_max)
		var pred := _predicted_damage()
		if _use_effect("heal"):
			used = true
			_heal_events.append({
				"seed": seed_v, "act": act, "idx": idx, "turn": int(duel.turn_count),
				"hp": hp_before, "max": mx,
				"ratio": float(hp_before) / float(maxi(1, mx)),
				"lethal_pred": pred > 0 and pred >= hp_before,
			})
	if duel.pending_jam_reel >= 0 or duel.pending_lock_reel >= 0 or duel.pending_chaos or duel.pending_auto_stop:
		_use_effect("purify")
	return used


func _use_effect(effect: String) -> bool:
	for item in duel.consumable_slots:
		var data: Resource = load(String(item["path"]))
		if data != null and String(data.effect) == effect:
			var uid := String(item["uid"])
			var before := _charges_of(uid)
			duel.consumable_system.use(uid)
			if _charges_of(uid) < before:
				_consumable_uses += 1
			return true
	return false


func _charges_of(uid: String) -> int:
	for item in duel.consumable_slots:
		if String(item.get("uid", "")) == uid:
			return int(item.get("charges", 0))
	return 0


func _play_turn() -> String:
	_last_target_path = ""
	_last_target_kind = ""
	duel._on_spin_pressed()
	var frames := 0
	var target := ""
	while frames < 900:
		frames += 1
		if duel.reel_system.spinning:
			if target == "":
				target = _turn_target()
				_last_target_path = target
				_last_target_kind = _kind_of_path(target)
			var r: int = -1
			if duel.debuffs != null and duel.debuffs.entangle_active():
				r = duel.debuffs.entangle_next(duel.reel_system)
			else:
				r = _next_reel()
			if r >= 0 and not duel.reel_system.reel_stopped[r] and not duel.reel_system.is_absorbing(r):
				var strip: Array = duel.reel_system.reel_strips[r]
				if not strip.is_empty():
					var idx := -1
					for i in strip.size():
						var sym = strip[i][0]
						if sym != null and String(sym.resource_path) == target:
							idx = i
							break
					duel.reel_system.reel_cursor[r] = (idx if idx >= 0 else 0)
					duel.reel_system.lock_reel(r, false, "player")
		elif not duel._busy:
			return "OK"
		await get_tree().process_frame
	return "TIMEOUT"


# —— W17-A1：策略质量只读账本（不改任何选择路径）——

func _intent_snapshot() -> Dictionary:
	var it: Dictionary = duel.enemy_intent
	return {
		"type": String(it.get("type", "")),
		"value": int(it.get("value", 0)),
		"element": String(it.get("attack_element", "none")),
	}


func _predicted_damage() -> int:
	# 与 HUD 预告同源：enemy_attack_effective（含 boss/易伤/狂暴乘区），不含护盾与守护。
	var it: Dictionary = duel.enemy_intent
	if it.is_empty():
		return 0
	var t := String(it.get("type", ""))
	var raw := int(it.get("value", duel.enemy_atk))
	if t == "attack" or t == "heavy" or t == "rule":
		return int(duel.combat.enemy_attack_effective(raw))
	if t == "double":
		if raw <= 0:
			raw = maxi(1, int(round(float(duel.enemy_atk) * 0.6)))
		return 2 * int(duel.combat.enemy_attack_effective(raw))
	return 0


func _kind_of_path(path: String) -> String:
	if path == "":
		return ""
	for r in range(duel.reel_system.reel_strips.size()):
		var strip: Array = duel.reel_system.reel_strips[r]
		for cell in strip:
			if cell.is_empty():
				continue
			var sym = cell[0]
			if sym != null and String(sym.resource_path) == path:
				return String(sym.kind)
	return ""


func _record_turn(seed_v: int, act: int, idx: int, hp_pre: int, hp_post: int, pred: int,
		intent_snap: Dictionary, heal_used: bool, t0d: int, t0h: int, t0b: int, e0: int) -> void:
	var dmg_taken: int = int(duel._telemetry.damage_taken) - t0d
	var heal_gain: int = int(duel._telemetry.heal_total) - t0h
	var blocked: int = int(duel._telemetry.damage_blocked) - t0b
	var enemy_dmg: int = e0 - int(duel.enemy_hp)
	var kind := _last_target_kind
	var defended := kind == "shield" or kind == "heal"
	var lethal := pred > 0 and pred >= hp_post
	var empty_turn := enemy_dmg <= 0 and heal_gain <= 0 and blocked <= 0
	_turn_log.append({
		"seed": seed_v, "act": act, "idx": idx, "turn": int(duel.turn_count),
		"hp_pre": hp_pre, "hp_post": hp_post, "hp_end": int(duel.player_hp),
		"max": int(duel.player_hp_max),
		"intent": String(intent_snap.get("type", "")),
		"intent_value": int(intent_snap.get("value", 0)),
		"pred": pred, "dmg_taken": dmg_taken, "heal": heal_gain, "blocked": blocked,
		"enemy_dmg": enemy_dmg, "target_kind": kind, "defended": defended,
		"lethal_pred": lethal, "heal_potion_used": heal_used, "empty": empty_turn,
		"state": str(duel.game_state),
	})


func _turn_target() -> String:
	if duel.player_hp < int(duel.player_hp_max * DEF_PCT):
		var def_path := _find_def_symbol()
		if def_path != "":
			return def_path
	return String(duel.readability.target_symbol_path)


func _find_def_symbol() -> String:
	for r in range(duel.reel_system.reel_strips.size()):
		var strip: Array = duel.reel_system.reel_strips[r]
		for cell in strip:
			if cell.is_empty():
				continue
			var sym = cell[0]
			if sym == null:
				continue
			var k := String(sym.kind)
			if k == "shield" or k == "heal":
				return String(sym.resource_path)
	return ""


func _next_reel() -> int:
	for r in range(duel.reel_system.reel_stopped.size()):
		if not duel.reel_system.reel_stopped[r] and not duel.reel_system.has_pending_stop(r):
			return r
	return -1


func _write_outputs() -> void:
	var meta := {
		"generated_by": "tools/w15_survival_probe.gd",
		"seeds": SEEDS,
		"only_act": ONLY_ACT,
		"carry": CARRY,
		"node_mode": NODE_MODE,
		"hp_override": HP_OVERRIDE,
		"boon_kind": BOON_KIND,
		"time_scale": TIME_SCALE,
		"turn_cap": TURN_CAP_LOCAL,
		"ruler_b": RULER_B,
		"strategy": "docs/_evidence/w15_2026-12-08/w15_strategy.md",
		"rows": rows,
		"acts": acts,
		"turn_log": _turn_log,
		"heal_events": _heal_events,
	}
	var f := FileAccess.open(OUT + "/survival_results.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(meta, "  "))


func _print_summary() -> void:
	for a in [1, 2, 3]:
		var ss: Array = []
		for s in acts:
			if int(s["act"]) == a:
				ss.append(s)
		if ss.is_empty():
			continue
		var dead := 0
		var end_ok := 0
		var ratios: Array = []
		for s in ss:
			if bool(s["dead"]):
				dead += 1
			else:
				ratios.append(float(s["end_ratio"]))
				if float(s["end_ratio"]) >= 0.6:
					end_ok += 1
		var med := _median(ratios)
		print("W15SURV|SUM|act=%d|n=%d|dead=%d|end_ge60=%d|end_ratio_med=%.3f" % [
			a, ss.size(), dead, end_ok, med])
	_print_strategy_summary()


func _print_strategy_summary() -> void:
	var n := _turn_log.size()
	if n == 0:
		return
	var lethal := 0
	var lethal_def := 0
	var def_no_threat := 0
	var empty := 0
	var def_total := 0
	var invalid := 0
	for t in _turn_log:
		var dp := bool(t.get("defended", false))
		var l := bool(t.get("lethal_pred", false))
		if l:
			lethal += 1
			if dp:
				lethal_def += 1
		if dp:
			def_total += 1
			if int(t.get("pred", 0)) <= 0:
				def_no_threat += 1
		if bool(t.get("empty", false)):
			empty += 1
		var full_heal: bool = bool(t.get("heal_potion_used", false)) \
			and int(t.get("hp_post", 0)) >= int(t.get("max", 1))
		if bool(t.get("empty", false)) or (dp and int(t.get("pred", 0)) <= 0) or full_heal:
			invalid += 1
	var hu := _heal_events.size()
	var hu_le50 := 0
	var hu_gt50 := 0
	var hu_full := 0
	for h in _heal_events:
		var r := float(h.get("ratio", 0.0))
		if r <= 0.5:
			hu_le50 += 1
		else:
			hu_gt50 += 1
		if int(h.get("hp", 0)) >= int(h.get("max", 1)):
			hu_full += 1
	print("W17STRAT|turns=%d|lethal=%d|lethal_def=%d|def=%d|def_no_threat=%d|empty=%d|invalid=%d|heal_uses=%d|heal_le50=%d|heal_gt50=%d|heal_full=%d" % [
		n, lethal, lethal_def, def_total, def_no_threat, empty, invalid, hu, hu_le50, hu_gt50, hu_full])


func _median(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	var n := b.size()
	if n % 2 == 1:
		return float(b[n / 2])
	return (float(b[n / 2 - 1]) + float(b[n / 2])) / 2.0


func _parse_ints(text: String) -> Array:
	var out: Array = []
	for part in text.split(",", false):
		out.append(int(part.strip_edges()))
	return out
