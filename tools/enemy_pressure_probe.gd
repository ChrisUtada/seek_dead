extends Node

# ============================================================================
# W5（2026-12-06）敌人压力探针（headless）
# 运行：Godot --headless --fixed-fps 60 --path . res://tools/enemy_pressure_probe.tscn -- --seeds=1000 --rooms=all --build=s3
#
# 目的：把策划文档 §12.5 的十项指标与 #10/#11/#12 验收变成可取证读数。
# 数据源：run_telemetry 的按房累计（W5 §3.1 字段），不改战斗语义、不新增随机消耗。
#
# 参数（都可省略）：
#   --seeds=1000,1007  逗号分隔种子；默认 1000
#   --rooms=all|N      all=整局；N=只跑到第 N 间战斗房（快速烟测/复现性检查）
#   --build=s3|s4|min  构筑口径：s3=完整成长异元素双武器（W0 §10 ①，默认）；
#                      s4=完整成长同元素双武器；min=2 武器+1 技能+1 护符+2 消耗品的最小代表构筑
#
# 输出：docs/baseline/enemy_pressure_<date>/seed_<n>.csv（每个种子一份，列严格按 §3.1）
# 判定：所有行齐列且至少 1 行 → PRESSURE|RESULT PASS；否则 FAIL。
# 复现：同种子两次运行的 CSV 逐字节一致（不写时间/路径/帧计数）。
# ============================================================================

const SCENE := "res://scenes/duel/duel.tscn"
const CSV_DIR_ROOT := "res://docs/baseline"
const TELEMETRY_SCRIPT := preload("res://scripts/systems/run_telemetry.gd")
const HEAL_THRESHOLD := 0.4
const TURN_BUDGET := 400
const RUN_DEADLINE_MS := 1800000   # 整局（rooms=all）单种子实测约 8–12 分钟；600s 会在慢机上误杀

var auto_run := true
var _seeds: Array[int] = [1000]
var _max_rooms := 0
var _build := "s3"
var _fails := 0
var _all_rows_by_room := {}
var _csv_paths: Array[String] = []


func _ready() -> void:
	if not auto_run:
		return
	var opts := _parse_args()
	_seeds = opts["seeds"]
	_max_rooms = int(opts["rooms"])
	_build = String(opts["build"])
	await _run_all()
	get_tree().quit(1 if _fails > 0 else 0)


func _parse_args() -> Dictionary:
	var def_seeds: Array[int] = [1000]
	var out := {"seeds": def_seeds, "rooms": 0, "build": "s3"}
	var args: Array = OS.get_cmdline_args()
	for a in OS.get_cmdline_user_args():
		args.append(a)
	for raw in args:
		var a := String(raw)
		if a.begins_with("--seeds="):
			var arr: Array[int] = []
			for s in a.substr(8).split(",", false):
				if s.is_valid_int():
					arr.append(int(s))
			if not arr.is_empty():
				out["seeds"] = arr
		elif a.begins_with("--rooms="):
			var r := a.substr(8)
			out["rooms"] = 0 if r == "all" else maxi(0, int(r))
		elif a.begins_with("--build="):
			var b := a.substr(8)
			out["build"] = b if b in ["s3", "s4", "min"] else "s3"
	return out


func _run_all() -> void:
	var t_all := Time.get_ticks_msec()
	var total_rows := 0
	for seed_v in _seeds:
		var rows := await _run_one_seed(seed_v)
		total_rows += rows.size()
		if rows.is_empty():
			_fails += 1
			print("PRESSURE|FAIL|seed=%d|no room rows" % seed_v)
			continue
		var path := _write_csv(seed_v, rows)
		_csv_paths.append(path)
		print("PRESSURE|CSV|%s|rows=%d|build=%s|max_rooms=%s" % [path, rows.size(), _build,
			"all" if _max_rooms <= 0 else str(_max_rooms)])
		for r in rows:
			var nm := String(r["room_name"])
			if not _all_rows_by_room.has(nm):
				_all_rows_by_room[nm] = []
			_all_rows_by_room[nm].append(r)
	_print_room_summary()
	var ok := _fails == 0 and total_rows > 0
	print("PRESSURE|RESULT %s (rooms=%d seeds=%d)" % ["PASS" if ok else "FAIL", total_rows, _seeds.size()])
	if not ok:
		print("PRESSURE|elapsed_ms=%d" % (Time.get_ticks_msec() - t_all))


func _run_one_seed(seed_v: int) -> Array:
	seed(seed_v)
	var duel: DuelController = await _boot()
	if duel == null:
		return []
	# 与 smoke_root 同口径：整局布局/特殊房/Draft 由 forced_run_seed 派生出确定性内容。
	duel.forced_run_seed = seed_v
	_setup_loadout(duel, _build)
	await _drive(duel, _max_rooms, seed_v)
	var rows: Array = duel._telemetry.room_rows.duplicate(true)
	duel.queue_free()
	await get_tree().process_frame
	return rows


# 逐房重钉全局随机流：房间之间隔着奖励/商店/演出，它们对全局 RNG 的消耗会随帧时序漂移；
# 每房开局前用派生种子重钉，才能让同种子的整局 CSV 跨进程逐字节一致
# （同 tests/t3m0_fullrun_baseline_test.gd 的 _before_next_room 做法）。
func _room_seed(seed_v: int, idx: int) -> int:
	return int((seed_v * 131 + idx * 977) & 0x7fffffff)


func _boot() -> DuelController:
	var scene: PackedScene = load(SCENE)
	if scene == null:
		_fails += 1
		return null
	var duel: DuelController = scene.instantiate() as DuelController
	add_child(duel)
	await get_tree().process_frame
	await get_tree().process_frame
	return duel


# 构筑口径：s3/s4 沿用 W0 §10 ①（m2_balance_probe 的 S3/S4）；min 用启动默认+补给药。
func _setup_loadout(duel: DuelController, build: String) -> void:
	duel.growth.enabled = build != "min"
	duel.mastery.enabled = build != "min"
	duel.selected_consumables.clear()
	for p in duel.ITEM_POOL:
		if p.ends_with("heal_potion.tres"):
			duel.selected_consumables.append(p)
			duel.selected_consumables.append(p)
			break
	if build != "min":
		var want: Array = ["fire_sword", "ice_staff"] if build == "s3" else ["fire_sword", "flame_staff"]
		var out: Array[String] = []
		for w in want:
			for p in duel.WEAPON_POOL:
				if p.ends_with(w + ".tres"):
					out.append(p)
					break
		duel.selected_loadout.assign(out)
	duel._confirm_loadout()
	# 2026-12-11 夹具迁移：节点模式下确认配装只出章节头/岔路，探针需自己选一个战斗房。
	var ci = duel._chapter_intro
	if ci != null and ci.visible:
		ci.auto_continue("power")
	if duel.run_nodes != null:
		_probe_node_pick(duel)


# 节点模式：选一个战斗候选（普通优先，其次精英），没有则选第一张。
func _probe_node_pick(duel: DuelController) -> bool:
	if duel.run_nodes != null and not duel._node_entered(duel.run_nodes.current_node()):
		if duel.run_nodes.is_reel_node():
			duel.run_nodes.prepare_current()
			if duel.run_nodes.route_reel == null or duel.run_nodes.route_reel.cells.is_empty():
				return false
			if duel.run_nodes.reel_requires_spin():
				if duel.node_reel_spin():
					duel.run_nodes.route_reel.advance(0.6)
				duel.node_reel_stop()
				duel.run_nodes.route_reel.advance(0.2)
				duel._on_route_reel_settled()
				return true
			return duel.node_choose(0)
		duel._on_node_fixed_confirmed()
		return true
	var cands: Array = duel.node_pending_candidates()
	if cands.is_empty():
		return false
	var pick := 0
	for i in cands.size():
		if String((cands[i] as Dictionary).get("kind", "")) in ["normal", "elite"]:
			pick = i
			break
	return duel.node_choose(pick)


# 驱动一整局（bot 行为与 m2_balance_probe 一致：低血喝药、优先成长位、攻击/状态/回复/特殊即停）。
func _drive(duel: DuelController, max_rooms: int, seed_v: int) -> void:
	var t0 := Time.get_ticks_msec()
	var room_turns := 0
	var last_room := -999
	var just_won := false
	var cleared := 0
	while Time.get_ticks_msec() - t0 < RUN_DEADLINE_MS:
		if duel.game_state == DuelController.FlowState.LOST:
			return
		if duel.game_state == DuelController.FlowState.WON:
			if not just_won:
				# 等本房遥测行真正落地（_settle_victory 在死亡演出/战后快照期间触发）：
				# 否则「max_rooms 提前 return」可能抢在落行之前，同种子两次运行行数/内容就会漂移。
				var rows_before: int = duel._telemetry.room_rows.size()
				var guard := 0
				while duel._telemetry.room_rows.size() == rows_before and guard < 600:
					await get_tree().process_frame
					guard += 1
				cleared += 1
				if max_rooms > 0 and cleared >= max_rooms:
					return
				var idx: int = duel.room_index
				_take_reward(duel)
				await get_tree().process_frame
				if duel.run_nodes == null and idx + 1 >= duel.ROOMS.size():
					return
				if duel.in_interroom:
					just_won = true
				else:
					return
			else:
				just_won = false
				# 进下一房前重钉随机流（见 _room_seed 注释），并记录是否真的推进了。
				seed(_room_seed(seed_v, int(duel.room_index) + 1))
				var before_idx: int = int(duel.room_index)
				if duel.run_nodes != null:
					# 节点模式：reel 节点 node_pending_candidates() 恒为空，按状态机逐节点推进直到进入下一战斗房。
					for node_step in 24:
						if duel._chapter_intro != null and duel._chapter_intro.visible:
							duel._chapter_intro.auto_continue("power")
							await get_tree().process_frame
						if not duel.in_interroom and duel.current_room != null and String(duel.current_room.kind) in ["normal", "elite", "boss"]:
							break
						var nck := String(duel.current_room.kind) if duel.current_room != null else ""
						if nck == "shop" and duel.hud.shop_screen_is_open():
							duel._linear_shop_leave()
						elif nck == "chest" and not duel._linear_special_done:
							duel._linear_chest_reveal()
							duel._linear_chest_open()
						elif nck == "event" and not duel._linear_special_done:
							duel.event_abandon()
						elif nck == "camp" and not duel._linear_camp_done:
							duel._linear_camp_rest()
						elif not duel._node_entered(duel.run_nodes.current_node()):
							_probe_node_pick(duel)
						else:
							duel._on_next_room_pressed()
						await get_tree().process_frame
						if duel.game_state == DuelController.FlowState.LOST or duel.game_state == DuelController.FlowState.WON:
							break
				else:
					duel._on_next_room_pressed()
					await get_tree().process_frame
					if duel._chapter_intro != null and duel._chapter_intro.visible:
						duel._chapter_intro.auto_continue("power")
						await get_tree().process_frame
				if duel.run_nodes == null and int(duel.room_index) == before_idx and duel.in_interroom:
					return
				room_turns = 0
				last_room = -999
			continue
		if duel.in_interroom:
			return
		if duel.room_index != last_room:
			last_room = duel.room_index
			room_turns = 0
		room_turns += 1
		if room_turns > TURN_BUDGET:
			return
		_auto_heal(duel)
		await _play_one_turn(duel, t0)
	_fails += 1
	print("PRESSURE|FAIL|deadline seed-run")


func _auto_heal(duel: DuelController) -> void:
	if float(duel.player_hp) >= HEAL_THRESHOLD * float(duel.player_hp_max):
		return
	for it in duel.consumable_slots:
		var item: Resource = load(it["path"])
		if item != null and item.effect == "heal":
			duel.consumable_system.use(it["uid"])
			return


func _play_one_turn(duel: DuelController, t0: int) -> void:
	duel._on_spin_pressed()
	# 只在「转轮节拍变化」时做停列决策：同一 tick 上看到的格位固定，
	# 避免帧循环与节拍器的相位差让同种子运行落到不同列（W5C F 组逐字节复现的前提）。
	var last_tick := -1
	while Time.get_ticks_msec() - t0 < RUN_DEADLINE_MS:
		if duel.reel_system.spinning:
			var tick: int = int(duel.reel_system._spin_ticks)
			if tick != last_tick:
				last_tick = tick
				if _should_stop(duel):
					duel._on_spin_button_pressed()
		elif not duel._busy:
			return
		await get_tree().process_frame


func _should_stop(duel: DuelController) -> bool:
	var rs = duel.reel_system
	if rs._spin_ticks >= 40:
		return true
	for r in range(DuelController.REELS):
		if not rs.reel_stopped[r]:
			var sym = duel.grid[r][0]
			return sym.kind in ["damage", "status", "heal", "special"]
	return true


func _take_reward(duel: DuelController) -> void:
	if duel.reward_is_boss:
		for c in duel.reward_choices:
			if String(c.get("kind", "")) != "boss_weapon":
				duel._on_boss_reward_chosen(c)
				return
	elif duel.room_flow.post_battle_active:
		duel.room_flow.auto_pick_post_battle(["growth", "supply", "build"])
		return
	duel._on_reward_skip_pressed()


# —— CSV ——
func _write_csv(seed_v: int, rows: Array) -> String:
	var dir := "%s/enemy_pressure_%s" % [CSV_DIR_ROOT, Time.get_date_string_from_system()]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var path := "%s/seed_%d.csv" % [dir, seed_v]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_fails += 1
		print("PRESSURE|FAIL|cannot write %s" % path)
		return ""
	f.store_string(csv_for(rows))
	f.close()
	return path


# 纯函数：给定行集返回固定格式 CSV（不含时间/路径），供 CLI 与复现性断言共用。
func csv_for(rows: Array) -> String:
	var t = TELEMETRY_SCRIPT.new()
	return t.room_csv(rows)


func _print_room_summary() -> void:
	var names: Array = _all_rows_by_room.keys()
	names.sort()
	for nm in names:
		var rows: Array = _all_rows_by_room[nm]
		var turns: Array = []
		var ratios: Array = []
		var streaks: Array = []
		for r in rows:
			turns.append(float(r["turns"]))
			ratios.append(float(r["non_attack_ratio"]))
			streaks.append(float(r["max_non_attack_streak"]))
		var r0: Dictionary = rows[0]
		print("PRESSURE|ROOM|%s|act=%d|kind=%s|n=%d|turns_median=%.1f|non_attack_mean=%.3f|streak_max=%d" % [
			nm, int(r0["act"]), String(r0["kind"]), rows.size(), _median(turns),
			_mean(ratios), int(_maxv(streaks))])


func _median(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	var n := b.size()
	if n % 2 == 1:
		return float(b[n / 2])
	return (float(b[n / 2 - 1]) + float(b[n / 2])) / 2.0


func _mean(a: Array) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += float(v)
	return s / float(a.size())


func _maxv(a: Array) -> float:
	var m := 0.0
	for v in a:
		m = maxf(m, float(v))
	return m
