extends RefCounted

# M1-06 局内遥测（真人评测指标）：只在内存累计，不落盘、不消耗随机数、不影响任何结算。
# 指标：旋转耗时、三连率、意图出手/格挡、TTK、承伤、武器替换率、奖励选择率。
# 入口：controller._telemetry（每局 _reset_run_state 时清零）；局末/战败打印一行 summary。

var spins := 0                  # 完成旋转次数
var spin_seconds := 0.0         # 累计旋转耗时（秒）
var turns := 0                  # 已结算回合（一次 evaluate = 一回）
var triples := 0                # 三连回合数
var enemy_attacks := 0          # 敌人出手次数（意图落地次数）
var damage_taken := 0           # 实际承伤
var damage_blocked := 0         # 护盾格挡量
var weapon_swaps := 0           # 武器替换次数（奖励/BOSS/商店）
var weapon_acquires := 0        # G2-2：新武器获取次数（weapon_acquire，写入本局仓库）
var weapon_swaps_draft := 0     # G2-2：本局仓库换装次数（weapon_swap，不改局外收藏）
var rewards_shown := 0          # 展示过的奖励卡总数（算「奖励选择率」分母）
var reward_picks: Dictionary = {}   # reward id -> 选择次数
var room_times: Array = []      # 每房通关耗时（秒）= TTK 观测
# P1 目押：目标停中率与输入缓冲（只读统计，不参与结算）
var target_symbol := ""         # 本局声明的目标符号 resource_path
var stop_total := 0             # 玩家主动按停列数（不含敌人夺轮）
var target_hits := 0            # 其中落在目标符号的列数
var forced_stops := 0           # 敌人夺轮/机制替玩家停的列数
var buffer_queues := 0          # 进入一拍输入缓冲的次数
var stop_outcomes: Dictionary = {}   # target/normal/miss/jam/lock/forced -> 次数
var stop_kinds: Dictionary = {}      # G7-D：玩家主动停中的符号类别 damage/shield/heal/special/status/buff/trash -> 次数
var consumable_uses: Dictionary = {} # G7-D：消耗品 effect -> 使用次数（多对策模式记录真实选择）
# G7-5 §11.3：辅助选项来源快照（assist 辅助 / reward 奖励卡 / default），与奖励遥测分开
var assist_snapshot: Dictionary = {}
# 2026-11-11 Step 1：三连收益校准专用（只统计，不参与结算）
var counter_triples := 0        # 克制元素三连触发的核爆次数
var counter_burst_damage := 0   # 核爆穿透伤害合计
var heal_total := 0             # 实际回复 HP 合计（不含溢出）
var heal_overflow_shield := 0   # 治疗三连溢出转护盾合计
# T1.8 观测：分来源治疗量（HP 实际增量），key = consumable/camp/shrine/regen/reward/symbol。
# 只读统计，不参与任何结算；heal_total 仍是全量合计。
var heal_by_source: Dictionary = {}

var _spin_started := -1
var _room_started := -1

# ---------------------------------------------------------------------------
# W5（2026-12-06）：按房压力读数（字段名即 CSV 列名，见 W5 工单 §3.1）
# 只读累计，不参与结算、不消耗 RNG；每房在 on_room_start 开行，on_room_clear /
# on_room_lost 落一行。probe（tools/enemy_pressure_probe.gd）直接读 room_rows。
# ---------------------------------------------------------------------------
const DIRECT_TYPES := ["attack", "heavy", "double"]
const ROOM_CSV_COLUMNS := [
	"room_name", "act", "kind", "turns",
	"actions_attack", "actions_heavy", "actions_double",
	"actions_jam", "actions_lock", "actions_scramble", "actions_steal",
	"actions_attune", "actions_confuse", "actions_rule", "actions_none",
	"non_attack_ratio", "max_non_attack_streak",
	"forced_attack_streak", "forced_attack_mult",
	"interf_cast", "interf_purified", "interf_applied",
	"attune_declared", "attune_success", "attune_fail",
	"confuse_marks", "confuse_self_damage",
	"enemy_self_damage_total", "enemy_self_damage_count",
	"player_damage_taken", "player_min_hp_ratio", "killed_turn",
]
var room_rows: Array[Dictionary] = []
var _row: Dictionary = {}
var _action_seq: Array[String] = []
var _room_turns := 0
var _room_flushed := false


func _canon_action(t: String) -> String:
	match t:
		"chaos": return "scramble"
		"auto_stop": return "steal"
	return t


func _empty_room_row(room_name: String, act: int, kind: String) -> Dictionary:
	return {
		"room_name": room_name, "act": act, "kind": kind, "turns": 0,
		"actions_attack": 0, "actions_heavy": 0, "actions_double": 0,
		"actions_jam": 0, "actions_lock": 0, "actions_scramble": 0, "actions_steal": 0,
		"actions_attune": 0, "actions_confuse": 0, "actions_rule": 0, "actions_none": 0,
		"non_attack_ratio": 0.0, "max_non_attack_streak": 0,
		"forced_attack_streak": 0, "forced_attack_mult": 0,
		"interf_cast": 0, "interf_purified": 0, "interf_applied": 0,
		"attune_declared": 0, "attune_success": 0, "attune_fail": 0,
		"confuse_marks": 0, "confuse_self_damage": 0,
		"enemy_self_damage_total": 0, "enemy_self_damage_count": 0,
		"player_damage_taken": 0, "player_min_hp_ratio": 1.0, "killed_turn": 0,
	}



func reset() -> void:
	spins = 0
	spin_seconds = 0.0
	turns = 0
	triples = 0
	enemy_attacks = 0
	damage_taken = 0
	damage_blocked = 0
	weapon_swaps = 0
	weapon_acquires = 0
	weapon_swaps_draft = 0
	rewards_shown = 0
	reward_picks = {}
	room_times = []
	target_symbol = ""
	stop_total = 0
	target_hits = 0
	forced_stops = 0
	buffer_queues = 0
	stop_outcomes = {}
	stop_kinds = {}
	consumable_uses = {}
	counter_triples = 0
	counter_burst_damage = 0
	heal_total = 0
	heal_overflow_shield = 0
	heal_by_source = {}
	draft_shown = 0
	draft_selected = 0
	draft_cards_shown = 0
	draft_rerolled = 0
	draft_free_rerolls = 0
	draft_reroll_same_group = 0   # G1-D：重抽后返回完全相同三张的次数（§6.5 相同组率）
	draft_skipped = 0
	draft_waiting_replace = 0
	draft_already_settled = 0
	draft_events = []
	draft_events_all = []
	room_rows = []
	_row = {}
	_action_seq = []
	_room_turns = 0
	_room_flushed = false
	_spin_started = -1
	_room_started = -1


func spin_start() -> void:
	_spin_started = Time.get_ticks_msec()


func spin_end() -> void:
	if _spin_started >= 0:
		spin_seconds += float(Time.get_ticks_msec() - _spin_started) / 1000.0
		spins += 1
		_spin_started = -1


func on_turn(triple: bool) -> void:
	turns += 1
	if triple:
		triples += 1
	_room_turns += 1
	if not _row.is_empty():
		_row["turns"] = _room_turns


# P1：一次落子（玩家/机制）。forced=true 仅用于敌人夺轮等非玩家目押。
# kind = 符号类别（G7-D 多对策模式记录玩家实际选择）。
func on_stop(path: String, target: String, outcome: String, forced: bool, kind: String = "") -> void:
	stop_outcomes[outcome] = int(stop_outcomes.get(outcome, 0)) + 1
	if forced:
		forced_stops += 1
		return
	stop_total += 1
	if kind != "":
		stop_kinds[kind] = int(stop_kinds.get(kind, 0)) + 1
	if target != "" and path == target:
		target_hits += 1


# G7-D：记录消耗品实际使用（effect = heal/purify/cleanse/assault/armor_shred/...）。
func on_consumable(effect: String) -> void:
	if effect == "":
		return
	consumable_uses[effect] = int(consumable_uses.get(effect, 0)) + 1


func on_buffer_queued() -> void:
	buffer_queues += 1


func on_player_hit(eff: int, blocked: int, dealt: int) -> void:
	enemy_attacks += 1
	damage_blocked += blocked
	damage_taken += dealt


# Step 1：克制元素三连核爆（穿透直击）— 只统计伤害，不改结算。
func on_counter_burst(damage: int) -> void:
	counter_triples += 1
	counter_burst_damage += damage


# Step 1：治疗实际入账与三连溢出转盾— 只统计，不改结算。
func on_heal(hp_gain: int, overflow_shield: int, source: String = "symbol") -> void:
	heal_total += hp_gain
	heal_overflow_shield += overflow_shield
	# T1.8：分来源记账（只读观测，不改数值）
	if hp_gain > 0:
		var key: String = source if not source.is_empty() else "other"
		heal_by_source[key] = int(heal_by_source.get(key, 0)) + hp_gain


func on_room_start(room_name: String = "", act: int = 0, kind: String = "") -> void:
	_room_started = Time.get_ticks_msec()
	_row = _empty_room_row(room_name, act, kind)
	_action_seq = []
	_room_turns = 0
	_room_flushed = false


func on_room_clear() -> void:
	if _room_started >= 0:
		room_times.append(float(Time.get_ticks_msec() - _room_started) / 1000.0)
		_room_started = -1
	_flush_room("clear")


# W5：战败房同样落一行（否则死亡房压力数据全部丢失）。该行 outcome=lost，
# killed_turn 保持 0；CSV 列不变（outcome 不是 §3.1 列，通过行数为 probe 所用）。
func on_room_lost() -> void:
	if _room_started >= 0:
		_room_started = -1
	_flush_room("lost")


func _flush_room(outcome: String) -> void:
	if _row.is_empty() or _room_flushed:
		return
	_room_flushed = true
	var actions := 0
	var non_attack := 0
	var streak := 0
	var best := 0
	for t in _action_seq:
		actions += 1
		if String(t) in DIRECT_TYPES:
			streak = 0
		else:
			non_attack += 1
			streak += 1
			best = maxi(best, streak)
	_row["max_non_attack_streak"] = best
	_row["non_attack_ratio"] = float(non_attack) / float(actions) if actions > 0 else 0.0
	_row["outcome"] = outcome   # 仅内存/摘要用；CSV 导出不写（列集合严格按 §3.1）
	room_rows.append(_row.duplicate(true))
	_row = {}


# —— 敌人行动计数（enemy_system.take_turn 真正执行意图时调用；眩晕/DoT 击倒不记）——
func on_enemy_action(t: String) -> void:
	if _row.is_empty():
		return
	var ct := _canon_action(t)
	var key := "actions_" + ct
	if _row.has(key):
		_row[key] = int(_row[key]) + 1
	_action_seq.append(ct)


# —— 调度器强制改写（intent_director.finalize）：streak=连续非攻击上限，mult=强化拍兜底 ——
func on_forced_attack(reason: String) -> void:
	if _row.is_empty():
		return
	var key := "forced_attack_streak" if reason == "streak" else "forced_attack_mult"
	_row[key] = int(_row[key]) + 1


# —— 干扰置位/净化/生效（W3/W4 生命周期）——
func on_interf_cast(t: String) -> void:
	if _row.is_empty():
		return
	var ct := _canon_action(t)
	_row["interf_cast"] = int(_row["interf_cast"]) + 1
	if ct == "attune":
		_row["attune_declared"] = int(_row["attune_declared"]) + 1
	elif ct == "confuse":
		_row["confuse_marks"] = int(_row["confuse_marks"]) + 1


func on_interf_purified(t: String) -> void:
	if _row.is_empty():
		return
	_row["interf_purified"] = int(_row["interf_purified"]) + 1


func on_interf_applied(t: String) -> void:
	if _row.is_empty():
		return
	_row["interf_applied"] = int(_row["interf_applied"]) + 1


# —— 同调/混乱结算读数 ——
func on_attune_result(valid: bool) -> void:
	if _row.is_empty():
		return
	if valid:
		_row["attune_success"] = int(_row["attune_success"]) + 1
	else:
		_row["attune_fail"] = int(_row["attune_fail"]) + 1


func on_confuse_self_damage(dmg: int) -> void:
	if _row.is_empty() or dmg <= 0:
		return
	_row["confuse_self_damage"] = int(_row["confuse_self_damage"]) + int(dmg)


# —— 敌方自损（唯一出口 enemy_self_damage）——
func on_enemy_self_damage(lost: int) -> void:
	if _row.is_empty() or lost <= 0:
		return
	_row["enemy_self_damage_total"] = int(_row["enemy_self_damage_total"]) + int(lost)
	_row["enemy_self_damage_count"] = int(_row["enemy_self_damage_count"]) + 1


# —— 承伤 / 最低血线（enemy_deal_damage 与混乱自伤后采样）——
func on_player_damage(dealt: int) -> void:
	if _row.is_empty() or dealt <= 0:
		return
	_row["player_damage_taken"] = int(_row["player_damage_taken"]) + int(dealt)


func sample_player_hp(hp: int, hp_max: int) -> void:
	if _row.is_empty() or hp_max <= 0:
		return
	var ratio := clampf(float(hp) / float(hp_max), 0.0, 1.0)
	if ratio < float(_row["player_min_hp_ratio"]):
		_row["player_min_hp_ratio"] = ratio


func on_kill(turn: int) -> void:
	if _row.is_empty():
		return
	_row["killed_turn"] = maxi(1, turn)


# —— W5 读数导出（probe 用；纯字符串拼接，不含时间/路径，保证同种子逐字节一致）——
func room_csv_header() -> String:
	return ",".join(ROOM_CSV_COLUMNS)


func room_csv_line(r: Dictionary) -> String:
	var cells: Array[String] = []
	for c in ROOM_CSV_COLUMNS:
		var v = r.get(c, "")
		if typeof(v) == TYPE_FLOAT:
			cells.append("%.4f" % float(v))
		else:
			cells.append(str(v))
	return ",".join(cells)


func room_csv(rows: Array = []) -> String:
	var use: Array = rows if not rows.is_empty() else room_rows
	var lines: Array[String] = [room_csv_header()]
	for r in use:
		lines.append(room_csv_line(r))
	return "\n".join(lines) + "\n"


func on_weapon_swap() -> void:
	weapon_swaps += 1


func on_weapon_acquire() -> void:
	weapon_acquires += 1


func on_weapon_swap_draft() -> void:
	weapon_swaps_draft += 1


func on_reward_shown(n: int) -> void:
	rewards_shown += n


func on_reward_pick(id: String) -> void:
	reward_picks[id] = int(reward_picks.get(id, 0)) + 1


# ===== P2 新 Draft 引擎事件（复用本遥测载体，不另建 Singleton） =====
var draft_shown := 0
var draft_selected := 0            # S3-2a：Draft 选择次数（与旧 rewards_shown/reward_pick_rate 分源）
var draft_cards_shown := 0         # S3-2a：Draft 实际展示卡数累计=展示率分母；重抽新组合也计入，跳过也计展示
var draft_rerolled := 0
var draft_free_rerolls := 0
var draft_reroll_same_group := 0   # G1-D：重抽后返回完全相同三张的次数（§6.5 相同组率）
var draft_skipped := 0
var draft_waiting_replace := 0     # S3-4：needs_replace=等待玩家选旧武器，非失败（不计入 apply_failed）
var draft_already_settled := 0     # S3-4：重复点击守卫，另列不与无效奖励混算
var draft_events: Array[Dictionary] = []   # 内存调试：最近 64 条（不落盘）
var draft_events_all: Array[Dictionary] = [] # S3-2a：完整事件流，供局末 JSON 落盘（不受 64 条上限截断）
# 2026-12-12 奖励方向：tag 实际生效次数 / 类别无合法候选而失效次数。
var draft_reward_tag_applied := 0
var draft_reward_tag_unavailable := 0

func on_reward_draft_shown(draft_id: String, ids: Array, hp_ratio: float, tags: Array = [],
		room: int = -1, act: int = -1, source: String = "normal", candidates: Array = [],
		reward_tag: String = "") -> void:
	draft_shown += 1
	# S3-2a：展示率分母=每次展示的实际候选数；重抽新组合/跳过都计入展示。
	draft_cards_shown += int(ids.size())
	_draft_event({
		"event": "reward_draft_generated", "draft_id": draft_id,
		"reward_ids": ids, "hp_ratio": hp_ratio, "build_tags": tags,
		"room": room, "act": act, "source": source, "candidates": candidates,
		"reward_tag": reward_tag,
	})

func on_reward_tag(reward_tag: String, applied: bool) -> void:
	if applied:
		draft_reward_tag_applied += 1
		_draft_event({"event": "reward_tag_applied", "reward_tag": reward_tag})
	else:
		draft_reward_tag_unavailable += 1
		_draft_event({"event": "reward_tag_unavailable", "reward_tag": reward_tag})

func on_reward_selected(draft_id: String, reward_id: String, effect_id: String, hp_ratio: float,
		snapshot: Dictionary = {}) -> void:
	draft_selected += 1
	_draft_event({
		"event": "reward_selected", "draft_id": draft_id,
		"reward_id": reward_id, "effect_id": effect_id, "hp_ratio": hp_ratio,
		"snapshot": snapshot,
	})

func on_reward_rerolled(draft_id: String, free: bool, cost: int, same_group: bool = false) -> void:
	draft_rerolled += 1
	if free:
		draft_free_rerolls += 1
	if same_group:
		draft_reroll_same_group += 1
	_draft_event({
		"event": "reward_rerolled", "draft_id": draft_id,
		"free": free, "cost": cost, "same_group": same_group,
	})

func on_reward_skipped(draft_id: String, ids: Array) -> void:
	draft_skipped += 1
	_draft_event({"event": "reward_skipped", "draft_id": draft_id, "reward_ids": ids})

# S3-4：needs_replace 是等待玩家在替换弹层选旧武器，不是结算失败。
func on_reward_waiting_replace(draft_id: String, reward_id: String) -> void:
	draft_waiting_replace += 1
	_draft_event({
		"event": "reward_waiting_replace", "draft_id": draft_id,
		"reward_id": reward_id,
	})

# S3-4：重复点击守卫另列，不与无效奖励混算。
func on_reward_already_settled(reward_id: String = "") -> void:
	draft_already_settled += 1
	_draft_event({"event": "reward_already_settled", "reward_id": reward_id})

func on_reward_apply_failed(reward_id: String, effect_id: String, reason: String) -> void:
	_draft_event({
		"event": "reward_apply_failed", "reward_id": reward_id,
		"effect_id": effect_id, "reason": reason,
	})

func on_reward_applied(reward_id: String, effect_id: String, summary: String) -> void:
	_draft_event({
		"event": "reward_applied", "reward_id": reward_id,
		"effect_id": effect_id, "summary": summary,
	})

# 局末结果：供"构筑路径 vs 通关"相关性分析（只记摘要，不做因果断言）
func on_run_outcome(win: bool, death_room: int, build_tags: Array) -> void:
	_draft_event({
		"event": "run_outcome", "win": win,
		"death_room": death_room, "build_tags": build_tags,
	})

func _draft_event(e: Dictionary) -> void:
	# 内存调试保留最近 64 条；完整事件流另有 draft_events_all 供局末 JSON 落盘。
	if draft_events.size() >= 64:
		draft_events.pop_front()
	draft_events.append(e)
	draft_events_all.append(e.duplicate(true))


func triple_rate() -> float:
	return float(triples) / float(turns) if turns > 0 else 0.0


func avg_spin_seconds() -> float:
	return spin_seconds / float(spins) if spins > 0 else 0.0


func avg_ttk() -> float:
	var t := 0.0
	for v in room_times:
		t += float(v)
	return t / float(room_times.size()) if room_times.size() > 0 else 0.0


func reward_pick_rate() -> float:
	var picked := 0
	for k in reward_picks:
		picked += int(reward_picks[k])
	return float(picked) / float(rewards_shown) if rewards_shown > 0 else 0.0


func target_hit_rate() -> float:
	return float(target_hits) / float(stop_total) if stop_total > 0 else 0.0


func summary() -> Dictionary:
	return {
		"turns": turns, "triples": triples, "triple_rate": triple_rate(),
		"spins": spins, "spin_seconds": spin_seconds, "avg_spin": avg_spin_seconds(),
		"enemy_attacks": enemy_attacks, "damage_taken": damage_taken, "damage_blocked": damage_blocked,
		"rooms_cleared": room_times.size(), "avg_ttk": avg_ttk(),
		"weapon_swaps": weapon_swaps, "rewards_shown": rewards_shown,
		"reward_pick_rate": reward_pick_rate(), "reward_picks": reward_picks.duplicate(),
		# S3-2a：Draft 事件与旧奖励路径分源；详细事件由 run_journal 的 reward_drafts 落盘。
		"draft_shown": draft_shown, "draft_selected": draft_selected,
		"draft_cards_shown": draft_cards_shown, "draft_skipped": draft_skipped,
		"draft_rerolled": draft_rerolled, "draft_free_rerolls": draft_free_rerolls,
		"draft_reroll_same_group": draft_reroll_same_group,
		"draft_waiting_replace": draft_waiting_replace,
		"draft_already_settled": draft_already_settled,
		"target_symbol": target_symbol, "stop_total": stop_total, "target_hits": target_hits,
		"target_hit_rate": target_hit_rate(), "forced_stops": forced_stops,
		"buffer_queues": buffer_queues, "stop_outcomes": stop_outcomes.duplicate(),
		"stop_kinds": stop_kinds.duplicate(), "consumable_uses": consumable_uses.duplicate(),
		"counter_triples": counter_triples, "counter_burst_damage": counter_burst_damage,
		"heal_total": heal_total, "heal_overflow_shield": heal_overflow_shield,
		"heal_by_source": heal_by_source.duplicate(),
		# G7-5 §11.3：辅助选项来源与奖励遥测分开记录
		"assist": assist_snapshot.duplicate(),
	}


func summary_text() -> String:
	var picks := []
	for k in reward_picks:
		picks.append("%s×%d" % [k, int(reward_picks[k])])
	var extra := ""
	if not stop_kinds.is_empty():
		var ks := []
		for k in stop_kinds:
			ks.append("%s×%d" % [k, int(stop_kinds[k])])
		extra += " · 停轮类别[%s]" % ",".join(ks)
	if not consumable_uses.is_empty():
		var cs := []
		for k in consumable_uses:
			cs.append("%s×%d" % [k, int(consumable_uses[k])])
		extra += " · 消耗品[%s]" % ",".join(cs)
	return "回合%d · 三连%d(%.0f%%) · 旋转%d次均%.2fs · 敌攻%d 承伤%d 格挡%d · 清房%d 均TTK%.1fs · 换武器%d · 奖励卡%d 选择率%.0f%% · 目标停中%d/%d(%.0f%%) 缓冲%d [%s]%s" % [
		turns, triples, triple_rate() * 100.0, spins, avg_spin_seconds(),
		enemy_attacks, damage_taken, damage_blocked,
		room_times.size(), avg_ttk(), weapon_swaps, rewards_shown, reward_pick_rate() * 100.0,
		target_hits, stop_total, target_hit_rate() * 100.0, buffer_queues,
		",".join(picks), extra]
