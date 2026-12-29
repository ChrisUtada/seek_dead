extends RefCounted

# CharmEffectSystem — 护符 / Boss 遗物事件钩子框架（Sprint 1A，2026-12-29）
# 运行时经 DuelController preload 实例化（不注册全局 class_name——headless 测试不刷新类缓存）。
#
# 铁律：
# 1) 本系统严禁调用全局 randf()/randi()/randf_range()/randi_range()（18 件全部为确定性机制）。
# 2) 来源同时读取 _ctrl.selected_charms 与 _ctrl.run_relics 中所有 trigger_id != "" 的条目。
# 3) 无名虚空封锁门控：deprived_level >= 1 默认跳过所有钩子；唯一显式豁免为 void_echo_relic 的
#    「敌人发动干扰/封锁时反补护盾」（含 deprived_level 封锁本身）在 deprived_level >= 1 下仍触发。
# 4) 每次钩子真实触发都写 last_events 并经 HUD 弹简短飘字 + 日志，严禁静默触发。

var _ctrl

# 只读诊断 / 契约断言记录：每次钩子触发追加一条简短文案（cap 200）
var last_events: Array[String] = []

# —— 房间级状态（reset_room 清零，严禁跨房残留）——
var room_innocence: int = 0               # 无罪之印当前层数（0..5）
var maze_echo_used: bool = false          # 迷宫回声每房 1 次改判已用
var hero_emblem_used: bool = false        # 勇者之证每房 1 次锁血已用
var crown_fired_this_turn: bool = false   # 碎片王冠本回合首击分裂已触发
var _crown_rot_idx: int = 0               # 碎片王冠无弱点时火/冰/光确定性轮转游标

# —— 跨回合 / 本回合状态 ——
var turn_no: int = 0
var silence_atk_mult_turn: float = 1.0        # 本回合敌攻倍率（静默之印 -35%）
var _silence_atk_consumed: bool = false       # 本拍减攻是否已被敌方直接攻击消耗
var _silence_atk_carried: bool = false        # 纯干扰拍未消耗时顺延至下回合的标记
var silence_next_first_hit: bool = false      # 下回合首击 +30% 待生效标记
var silence_first_hit_ready: bool = false     # 本回合首击 +30% 生效中（首个攻击符号消耗）
var hero_next_all_crit: bool = false          # 下回合全攻必暴待生效标记
var hero_crit_turn: bool = false              # 本回合全攻必暴生效中
var crush_vuln_turns: int = 0                 # 碎甲之印破甲易伤剩余回合（+35%）
var crush_armor_cancel_armed: bool = false    # 碎甲之印抵消下一次叠甲标记
var _crush_watch_floor: int = 0               # 抵消叠甲监控基线（低于此值后更新基线）
var _crush_vuln_set_turn: int = -1            # 破甲易伤施加时的回合号（避免当回合 start 立即扣减）
var frost_boost_turn: bool = false            # 霜核之心本回合剩余伤害 +30%
var _void_echo_last_deprived_lv: int = 0      # 上一拍 deprived_level（用于封锁上升沿返盾一次）
var _void_echo_deprived_turn: int = -1        # 本回合是否已因 deprived_level 返过盾

# —— 单次 SPIN 暂存（on_pre_resolve_spin 计算 → 主结算消费）——
var _spin_attack_elems: Array[String] = []    # 本次 SPIN 非失效列攻击符号出现的元素（供 dual_core）
var _mirror_ref_dmg: float = 0.0              # 碎镜废铁折射累计伤害
var _mirror_ref_shield: float = 0.0           # 碎镜废铁折射累计护盾
var _mirror_ref_heal: float = 0.0             # 碎镜废铁折射累计治疗
var _max_cell_base_dmg: float = 0.0           # 本回合最高单格基础攻击值
var _armor_broken_fired_this_spin: bool = false
var _frost_triple_done_this_spin: bool = false


func _init(ctrl) -> void:
	_ctrl = ctrl
	reset_run()


# ---------------------------------------------------------------------------
# 来源与门控
# ---------------------------------------------------------------------------

# 读取全部已装备来源（selected_charms + run_relics 全部条目）中的 ItemData
func _source_items() -> Array:
	var out: Array = []
	if _ctrl == null:
		return out
	var paths: Array = []
	for p in _ctrl.selected_charms:
		paths.append(String(p))
	for p in _ctrl.run_relics:
		paths.append(String(p))
	for p in paths:
		var r: Resource = load(String(p)) if String(p) != "" else null
		if r != null and r.get("trigger_id") != null and String(r.trigger_id) != "":
			out.append(r)
	return out


# 查指定 trigger_id 是否已装备（实时读 selected_charms / run_relics，不缓存）
func has_trigger(tid: String) -> bool:
	if tid == "" or _ctrl == null:
		return false
	for src in [_ctrl.selected_charms, _ctrl.run_relics]:
		for p in src:
			var s := String(p)
			if s == "":
				continue
			var r: Resource = load(s)
			if r != null and String(r.trigger_id) == tid:
				return true
	return false


func _find_item(tid: String) -> Resource:
	if tid == "" or _ctrl == null:
		return null
	for src in [_ctrl.selected_charms, _ctrl.run_relics]:
		for p in src:
			var s := String(p)
			if s == "":
				continue
			var r: Resource = load(s)
			if r != null and String(r.trigger_id) == tid:
				return r
	return null


func trigger_param(tid: String, key: String, fallback):
	var it: Resource = _find_item(tid)
	if it == null:
		return fallback
	var params: Dictionary = it.trigger_params
	return params.get(key, fallback)


func _deprived() -> bool:
	return _ctrl != null and int(_ctrl.deprived_level) >= 1


func _cur_turn() -> int:
	if turn_no > 0:
		return turn_no
	return int(_ctrl.turn_count) if _ctrl != null else 1


# 统一触发反馈：写诊断记录 + HUD 日志 + 简短飘字
func _notify(text: String, color: Color = Color(1.0, 0.86, 0.36), on_enemy: bool = true) -> void:
	last_events.append(text)
	if last_events.size() > 200:
		last_events.remove_at(0)
	if _ctrl == null or _ctrl.hud == null:
		return
	_ctrl.hud._log(text)
	if _ctrl.hud.has_method("_popup"):
		var anchor: Control = _ctrl.hud._enemy_sprite_anchor() if on_enemy else _ctrl.hud._player_sprite_anchor()
		_ctrl.hud._popup(text, color, anchor)


# ---------------------------------------------------------------------------
# 生命周期清零
# ---------------------------------------------------------------------------

func reset_run() -> void:
	_crown_rot_idx = 0
	_void_echo_last_deprived_lv = 0
	_void_echo_deprived_turn = -1
	last_events.clear()
	reset_room()


func reset_room() -> void:
	room_innocence = 0
	maze_echo_used = false
	hero_emblem_used = false
	crown_fired_this_turn = false
	turn_no = 0
	silence_atk_mult_turn = 1.0
	_silence_atk_consumed = false
	_silence_atk_carried = false
	silence_next_first_hit = false
	silence_first_hit_ready = false
	hero_next_all_crit = false
	hero_crit_turn = false
	crush_vuln_turns = 0
	crush_armor_cancel_armed = false
	_crush_watch_floor = 0
	_crush_vuln_set_turn = -1
	frost_boost_turn = false
	_void_echo_last_deprived_lv = 0
	_void_echo_deprived_turn = -1
	_reset_spin_scratch()


func _reset_spin_scratch() -> void:
	_spin_attack_elems.clear()
	_mirror_ref_dmg = 0.0
	_mirror_ref_shield = 0.0
	_mirror_ref_heal = 0.0
	_max_cell_base_dmg = 0.0
	_armor_broken_fired_this_spin = false
	_frost_triple_done_this_spin = false


# ---------------------------------------------------------------------------
# 1. 房间开始 / 2. 回合开始
# ---------------------------------------------------------------------------

func on_room_start() -> void:
	reset_room()


func on_turn_start(p_turn_no: int) -> void:
	if _ctrl == null:
		return
	turn_no = p_turn_no
	# 非克制易伤/本回合剩余增伤在跨回合时按规则递减或到期
	if crush_vuln_turns > 0 and p_turn_no > _crush_vuln_set_turn:
		crush_vuln_turns -= 1
	# 跨回合前先结算上一敌方阶段可能产生的叠甲抵消（非豁免机制，封锁期不触发）
	if not _deprived():
		check_crush_armor_gain()
	# 回合级状态轮转：每回合开始复位本回合标记并提升下回合待生效 buff
	crown_fired_this_turn = false
	frost_boost_turn = false
	# 静默之印减攻：复合干扰拍当拍已消耗或已顺延过一拍则复位；纯干扰拍（如 lock→heavy）未消耗则顺延保活至下一回合
	if silence_atk_mult_turn < 1.0 and not _silence_atk_consumed and not _silence_atk_carried:
		_silence_atk_carried = true
	else:
		silence_atk_mult_turn = 1.0
		_silence_atk_consumed = false
		_silence_atk_carried = false
	silence_first_hit_ready = silence_next_first_hit
	silence_next_first_hit = false
	hero_crit_turn = hero_next_all_crit
	hero_next_all_crit = false

	# 唯一豁免：void_echo 对 deprived_level 封锁本身的返盾（deprived_level >= 1 下也执行）
	if has_trigger("void_echo") and int(_ctrl.deprived_level) >= 1:
		if _void_echo_last_deprived_lv < 1 and _void_echo_deprived_turn != p_turn_no:
			_void_echo_deprived_turn = p_turn_no
			_void_give_shield(float(trigger_param("void_echo", "interf_shield", 10.0)), "封锁返盾")
		_void_echo_last_deprived_lv = int(_ctrl.deprived_level)

	if _deprived():
		_void_echo_last_deprived_lv = int(_ctrl.deprived_level)
		return

	# 节律之壳：奇数回合回合初 +8 护盾
	if has_trigger("rhythm_shell") and p_turn_no % 2 == 1:
		var sh: int = int(trigger_param("rhythm_shell", "odd_shield", 8))
		_ctrl.player_shield += sh
		_notify("✦ 节律之壳 +%d盾" % sh, Color(0.62, 0.86, 1.0), false)
	if hero_crit_turn:
		_notify("✦ 勇者之证 必暴回合", Color(1.0, 0.84, 0.3), false)
	if silence_first_hit_ready:
		_ctrl.hud._log("✦ 静默之印：下首击 +30% 已就绪")


# ---------------------------------------------------------------------------
# 3. 转轮停定后、主结算前：maze_echo 改判 / shattered_mirror 折射预计算
# ---------------------------------------------------------------------------

func on_pre_resolve_spin(cells: Array) -> void:
	_reset_spin_scratch()
	if _ctrl == null:
		return
	var grid: Array = cells if cells.size() > 0 else _ctrl.grid
	# 预统计本次 SPIN 各非失效列攻击元素（供 dual_core 判定 ≥2 元素）
	for c in _spin_active_cols():
		if c < 0 or c >= grid.size() or (grid[c] as Array).is_empty():
			continue
		var s: SymbolData = grid[c][0]
		if s != null and String(s.kind) in ["damage", "special"]:
			var e := _cell_elem(c)
			if e != "none" and not _spin_attack_elems.has(e):
				_spin_attack_elems.append(e)

	if _deprived():
		return

	# 迷宫回声：每房 1 次，首次落入废铁/MISS 自动改判为当前武器最高权有效符号
	if has_trigger("maze_echo") and not maze_echo_used:
		_apply_maze_echo(grid)

	# 碎镜：每落入 1 格废铁/MISS，折射复制相邻首个有效列（左优先）的 60% 效果
	if has_trigger("shattered_mirror"):
		_prepare_mirror_refraction(grid)

	# 记录最高单格基础攻击（供 scales_of_judgment / law_brand / crown_fragment）
	_max_cell_base_dmg = _compute_max_cell_base()


func _spin_active_cols() -> Array[int]:
	var cols: Array[int] = []
	if _ctrl == null:
		return cols
	for c in int(_ctrl.REELS):
		if _ctrl.frozen_cols.has(c) or _ctrl.lock_cols.has(c) or _ctrl.confused_cols.has(c):
			continue
		cols.append(c)
	return cols


func _cell_elem(c: int) -> String:
	if _ctrl.grid_elem.size() > c and _ctrl.grid_elem[c] is Array and not _ctrl.grid_elem[c].is_empty():
		return String(_ctrl.grid_elem[c][0])
	return "none"


func _cell_src(c: int) -> String:
	if _ctrl.grid_src.size() > c and _ctrl.grid_src[c] is Array and not _ctrl.grid_src[c].is_empty():
		return String(_ctrl.grid_src[c][0])
	return ""


# 当前装备武器的最高权有效非废铁符号：[sym, elem, source_id]
func _best_weapon_symbol() -> Array:
	if _ctrl == null:
		return []
	var best: Array = []
	var best_w := -1.0
	for p in _ctrl.selected_loadout:
		var wd: Resource = load(String(p))
		if wd == null or not (wd is WeaponData):
			continue
		for s in ReelSystem.weapon_syms(wd, {}):
			var sym: SymbolData = s[0]
			if sym == null or String(sym.kind) == "trash":
				continue
			var w := float(s[1])
			if w > best_w:
				best_w = w
				best = [sym, String(s[2]), String(s[3])]
	return best


func _apply_maze_echo(grid: Array) -> void:
	if _ctrl.grid.size() < 3:
		return
	for c in _ctrl.REELS:
		if c >= grid.size() or (grid[c] as Array).is_empty():
			continue
		var sym: SymbolData = grid[c][0]
		if sym == null or String(sym.kind) != "trash":
			continue
		var pick: Array = _best_weapon_symbol()
		if pick.is_empty():
			return
		var ns: SymbolData = pick[0]
		if c < _ctrl.grid.size() and not _ctrl.grid[c].is_empty():
			_ctrl.grid[c][0] = ns
			if c < _ctrl.grid_elem.size() and not _ctrl.grid_elem[c].is_empty():
				_ctrl.grid_elem[c][0] = String(pick[1])
			if _ctrl.reel_system != null and _ctrl.reel_system.has_method("_set_grid_src"):
				_ctrl.reel_system._set_grid_src(c, 0, String(pick[2]))
			if _ctrl.hud != null:
				_ctrl.hud._refresh_cell(c, 0)
		# 若调用方传入了外部 cells 数组也同步改写（单元测试直传夹具）
		if grid is Array and c < grid.size() and not (grid[c] as Array).is_empty():
			grid[c][0] = ns
		maze_echo_used = true
		_notify("✦ 迷宫回声 改判", Color(0.65, 0.92, 1.0), false)
		_ctrl.hud._log("✦ 迷宫回声：第 %d 列废铁/MISS 改判为 %s（本房 1 次已用）" % [c + 1, String(ns.name)])
		return


func _prepare_mirror_refraction(grid: Array) -> void:
	var ratio := float(trigger_param("shattered_mirror", "refraction_ratio", 0.6))
	if _ctrl.grid.size() < 3:
		return
	for c in _ctrl.REELS:
		if c >= grid.size() or (grid[c] as Array).is_empty():
			continue
		if _ctrl.frozen_cols.has(c):
			continue
		var s: SymbolData = grid[c][0]
		if s == null or String(s.kind) != "trash":
			continue
		# 相邻首个有效列：左优先，其次右
		for n in [c - 1, c + 1]:
			if n < 0 or n >= _ctrl.REELS or _ctrl.frozen_cols.has(n):
				continue
			var ns: SymbolData = _ctrl.grid[n][0]
			if ns == null:
				continue
			var nk := String(ns.kind)
			if not ["damage", "special", "shield", "heal"].has(nk):
				continue
			if nk in ["damage", "special"]:
				_mirror_ref_dmg += _cell_base_flat(n) * float(ElementCounter.multiplier(_cell_elem(n), String(_ctrl.enemy_element))) * ratio
			elif nk == "shield":
				_mirror_ref_shield += float(ns.base) * float(_ctrl.combat._intent_defense_mult) * ratio
			elif nk == "heal":
				var mults: Array = DuelController.BALANCE.heal_line_mults
				_mirror_ref_heal += float(ns.base) * float(mults[0]) * ratio
			break
	_mirror_ref_dmg = maxf(0.0, _mirror_ref_dmg)


func _cell_base_flat(c: int) -> float:
	if _ctrl == null or c < 0 or c >= _ctrl.grid.size() or _ctrl.grid[c].is_empty():
		return 0.0
	var s: SymbolData = _ctrl.grid[c][0]
	if s == null:
		return 0.0
	var src := _cell_src(c)
	var sk: String = ReelSystem.source_key(s.resource_path, src)
	var ip: float = float(_ctrl._weapon_power_map.get(sk, _ctrl._weapon_power_map.get(s.resource_path, 0.0)))
	return ip if ip > 0.0 else float(s.base) + float(_ctrl.combat.agg_power_flat())


func _compute_max_cell_base() -> float:
	var m := 0.0
	if _ctrl == null:
		return m
	for c in _spin_active_cols():
		if c >= _ctrl.grid.size() or _ctrl.grid[c].is_empty():
			continue
		var s: SymbolData = _ctrl.grid[c][0]
		if s != null and String(s.kind) in ["damage", "special"]:
			m = maxf(m, _cell_base_flat(c))
	return m


# 在 _phase_symbols 之后、_phase_defense 之前由 CombatSystem 调用，把折射收益并入 acc
func apply_mirror_refraction(acc: Dictionary) -> void:
	if _mirror_ref_dmg <= 0.0 and _mirror_ref_shield <= 0.0 and _mirror_ref_heal <= 0.0:
		return
	if _deprived() or not has_trigger("shattered_mirror"):
		return
	if _mirror_ref_dmg > 0.0:
		acc["dmg"] = float(acc.get("dmg", 0.0)) + _mirror_ref_dmg
	if _mirror_ref_shield > 0.0:
		acc["shield"] = float(acc.get("shield", 0.0)) + _mirror_ref_shield
	if _mirror_ref_heal > 0.0:
		acc["heal"] = float(acc.get("heal", 0.0)) + _mirror_ref_heal
	_notify("✦ 碎镜 折射", Color(0.78, 0.86, 1.0), false)
	_ctrl.hud._log("✦ 碎镜折射：废铁折射复制相邻列 60%%（伤害+%d 护盾+%d 治疗+%d）" % [
		int(round(_mirror_ref_dmg)), int(round(_mirror_ref_shield)), int(round(_mirror_ref_heal))])
	_mirror_ref_dmg = 0.0
	_mirror_ref_shield = 0.0
	_mirror_ref_heal = 0.0


# ---------------------------------------------------------------------------
# 4. 逐符号伤害计算修正
# ---------------------------------------------------------------------------

# 统计本次 contribute 对应符号实际落入的非失效列（支持 ROWS=1 精确按列加权）
func _matching_cols_for(sym: SymbolData, elem: String, source_id: String) -> Array:
	var out: Array = []
	if _ctrl == null or sym == null:
		return out
	for c in _spin_active_cols():
		if c >= _ctrl.grid.size() or _ctrl.grid[c].is_empty():
			continue
		var cs: SymbolData = _ctrl.grid[c][0]
		if cs != sym or _cell_elem(c) != elem:
			continue
		# 同符号同元素多来源时优先精确匹配来源；无匹配再退回同符号格
		out.append(c)
	if source_id != "" and out.size() > 1:
		var exact: Array = []
		for c in out:
			if _cell_src(c) == source_id:
				exact.append(c)
		if not exact.is_empty() and exact.size() == out.size():
			return exact
	return out


func modify_symbol_attack(ctx: Dictionary) -> Dictionary:
	var kind := String(ctx.get("kind", "damage"))
	var elem := String(ctx.get("elem", "none"))
	if not ctx.has("dmg_mult"):
		ctx["dmg_mult"] = 1.0
	if not ctx.has("pierce_ratio"):
		ctx["pierce_ratio"] = 0.0
	if not ctx.has("status_mult"):
		ctx["status_mult"] = 1.0
	if not ctx.has("crit_mult"):
		ctx["crit_mult"] = 1.0
	if not ctx.has("em"):
		ctx["em"] = 1.0
	if _ctrl == null or _deprived():
		return ctx

	var cols: Array = []
	if ctx.has("cols"):
		cols = ctx["cols"]
	elif int(ctx.get("col", -1)) >= 0:
		cols = [int(ctx["col"])]
	elif ctx.has("sym"):
		cols = _matching_cols_for(ctx.get("sym"), elem, String(ctx.get("source_id", "")))
	if cols.is_empty():
		cols = [-1]   # 锁轮等无列上下文兜底：中立倍率 1.0

	# 碎镜：克制额外 +0.3，抵抗反转为正常 ×1.0
	if has_trigger("shattered_mirror") and (kind in ["damage", "special"]):
		var base_rel := ElementCounter.multiplier(elem, String(_ctrl.enemy_element))
		if base_rel > 1.0:
			ctx["em"] = float(ctx["em"]) + float(trigger_param("shattered_mirror", "adv_bonus", 0.3))
			ctx["mirror_adv"] = true
		elif base_rel < 1.0:
			ctx["em"] = float(trigger_param("shattered_mirror", "resist_mult", 1.0))
			ctx["mirror_resist_flip"] = true

	# 二元之核：同一回合/本次 SPIN 打出 ≥2 种不同元素攻击 → 所有元素攻击至少按弱点 ×1.5 结算
	if has_trigger("dual_core") and kind in ["damage", "special"] and elem != "none":
		var cur_elems: Array = []
		for e in _spin_attack_elems:
			cur_elems.append(String(e))
		if not cur_elems.has(elem):
			cur_elems.append(elem)
		for e2 in ctx.get("attack_elems", []):
			if not cur_elems.has(String(e2)):
				cur_elems.append(String(e2))
		var wk_mult := float(trigger_param("dual_core", "weak_mult", 1.5))
		if cur_elems.size() >= 2 and float(ctx["em"]) < wk_mult:
			ctx["em"] = wk_mult
			ctx["dual_core_weak"] = true

	if kind in ["damage", "special"]:
		# 焚印：第 1 列攻击 ×2.0、第 3 列攻击 ×0.5（多列聚合按列数精确加权）
		if has_trigger("pyre_sigil"):
			var left_m := float(trigger_param("pyre_sigil", "left_mult", 2.0))
			var right_m := float(trigger_param("pyre_sigil", "right_mult", 0.5))
			var sum_w := 0.0
			for c in cols:
				var ci := int(c)
				if ci == 0:
					sum_w += left_m
				elif ci == 2:
					sum_w += right_m
				else:
					sum_w += 1.0
			ctx["dmg_mult"] = float(ctx["dmg_mult"]) * (sum_w / maxf(1.0, float(cols.size())))

		# 节律之壳：偶数回合所有攻击 +40%
		if has_trigger("rhythm_shell") and _cur_turn() % 2 == 0:
			ctx["dmg_mult"] = float(ctx["dmg_mult"]) * (1.0 + float(trigger_param("rhythm_shell", "even_atk_bonus", 0.4)))
			ctx["rhythm_even_bonus"] = true

		# 无罪之印：每层无罪增伤 +8%
		if has_trigger("innocence_seal") and room_innocence > 0:
			var inc := float(trigger_param("innocence_seal", "dmg_per_stack", 0.08)) * float(room_innocence)
			ctx["dmg_mult"] = float(ctx["dmg_mult"]) * (1.0 + inc)

		# 审判天平：双武器两种不同元素 → 攻击获 30% 穿透
		if has_trigger("scales_of_judgment"):
			var welems: Array = ctx.get("weapon_elements", _equipped_weapon_elements())
			if welems.size() >= 2:
				ctx["pierce_ratio"] = float(ctx["pierce_ratio"]) + float(trigger_param("scales_of_judgment", "pierce_ratio", 0.30))
				ctx["scales_pierce"] = true

		# 碎甲之印：所有攻击固定无视 50% 护甲（50% 份额确定性穿透，取代旧 40% 随机）
		if has_trigger("crush_seal"):
			ctx["pierce_ratio"] = float(ctx["pierce_ratio"]) + float(trigger_param("crush_seal", "pierce_ratio", 0.50))
			ctx["crush_pierce"] = true

		# 静默之印：被强化回合首个攻击符号 +30%
		if silence_first_hit_ready and has_trigger("silence_seal"):
			silence_first_hit_ready = false
			ctx["dmg_mult"] = float(ctx["dmg_mult"]) * float(trigger_param("silence_seal", "first_hit_mult", 1.30))
			ctx["silence_first_hit_used"] = true
			_notify("✦ 静默首击 +30%", Color(0.75, 0.95, 1.0), true)

		# 勇者之证：复活后下一回合全攻必暴
		if hero_crit_turn and has_trigger("hero_emblem"):
			var cm := maxf(float(ctx["crit_mult"]), 1.5)
			ctx["crit_mult"] = cm
			ctx["hero_crit"] = true

	ctx["pierce_ratio"] = clampf(float(ctx["pierce_ratio"]), 0.0, 1.0)

	# 焚印：第 1 列状态符号施加层数翻倍（纯状态列加权，不含右列伤害减半）
	if kind == "status" and has_trigger("pyre_sigil"):
		var st_w := 0.0
		var st_col_m := float(trigger_param("pyre_sigil", "status_col_mult", 2.0))
		for c in cols:
			st_w += st_col_m if int(c) == 0 else 1.0
		ctx["status_mult"] = float(ctx["status_mult"]) * (st_w / maxf(1.0, float(cols.size())))
		ctx["pyre_status_mult"] = float(ctx["status_mult"])

	return ctx


# 已装备双武器的元素集合（去重、非 none）
func _equipped_weapon_elements() -> Array:
	var out: Array = []
	if _ctrl == null:
		return out
	for p in _ctrl.selected_loadout:
		var wd: Resource = load(String(p))
		if wd is WeaponData and String(wd.element) != "none" and not out.has(String(wd.element)):
			out.append(String(wd.element))
	return out


# ---------------------------------------------------------------------------
# 5. 单次转轮结算后
# ---------------------------------------------------------------------------

func on_after_spin_damage(summary: Dictionary) -> void:
	if _ctrl == null:
		return
	if _deprived() or bool(summary.get("detuned", false)) or bool(summary.get("p3_failed", false)):
		_reset_spin_flags_after_call()
		return

	var tcount := int(summary.get("trash_count", _live_trash_count()))
	var total_dmg := float(summary.get("total_damage", 0.0))
	var cell_raw := _max_cell_base_dmg if _max_cell_base_dmg > 0.0 else _compute_max_cell_base()
	var cell_base := cell_raw if cell_raw > 0.0 else total_dmg

	# 审判天平：同回合同时产生伤害与护盾/治疗 → 追加无视护甲真伤（最高单格基础伤 50%，保底 10）
	if has_trigger("scales_of_judgment"):
		var has_shield_or_heal: bool = float(summary.get("shield", 0.0)) > 0.0 \
			or float(summary.get("heal", 0.0)) > 0.0 \
			or int(summary.get("shield_gain", 0)) > 0 \
			or int(summary.get("heal_gain", 0)) > 0
		if total_dmg > 0.0 and has_shield_or_heal:
			var ratio := float(trigger_param("scales_of_judgment", "true_dmg_ratio", 0.5))
			var floor_v := int(trigger_param("scales_of_judgment", "true_dmg_min", 10))
			var tdmg := maxi(floor_v, int(round(cell_base * ratio)))
			_deal_pierce(tdmg, "✦ 等衡裁决 -%d" % tdmg, "审判天平")

	# 律法烙印：三列无 MISS/废铁（守律）→ 追加最高单格 60% 真伤（保底 10）
	if has_trigger("law_brand") and tcount == 0:
		var l_ratio := float(trigger_param("law_brand", "true_dmg_ratio", 0.6))
		var l_floor := int(trigger_param("law_brand", "true_dmg_min", 10))
		var ldmg := maxi(l_floor, int(round(cell_base * l_ratio)))
		_deal_pierce(ldmg, "✦ 律法烙印 裁决 -%d" % ldmg, "律法烙印")

	# 深渊凝视：每落 1 格废铁/MISS 削 15 甲 + 25 穿透深渊打击
	if has_trigger("abyss_gaze") and tcount > 0:
		var shred_each := int(trigger_param("abyss_gaze", "shred_armor", 15))
		var hit_each := int(trigger_param("abyss_gaze", "pierce_dmg", 25))
		var before_armor := int(_ctrl.enemy_armor)
		var shred := mini(before_armor, shred_each * tcount)
		_ctrl.enemy_armor = maxi(0, before_armor - shred)
		var admg := hit_each * tcount
		_deal_pierce(admg, "✦ 深渊凝视 -%d" % admg, "深渊凝视")
		_ctrl.hud._log("✦ 深渊凝视：%d 格废铁/MISS → 削甲 %d、深渊打击 %d 穿透" % [tcount, shred, admg])

	# 霜核之心（三连挂 2 霜；正常路径在 notify_triple 已执行并用标记去重）
	if has_trigger("frost_core") and bool(summary.get("triple", false)) and not _frost_triple_done_this_spin:
		_apply_frost_core_trigger("三连")

	# 碎片王冠：每回合首次攻击命中后分裂 1 次 50% 跨元素追击
	if has_trigger("crown_fragment") and not crown_fired_this_turn and total_dmg > 0.0:
		crown_fired_this_turn = true
		var ratio_c := float(trigger_param("crown_fragment", "pursuit_ratio", 0.5))
		var cdmg := maxi(1, int(round(cell_base * ratio_c)))
		var celems: Array = trigger_param("crown_fragment", "fallback_elements", ["fire", "ice", "light"])
		var pick_elem := _crown_element(celems)
		_deal_pierce(cdmg, "✦ 王冠分裂 -%d" % cdmg, "碎片王冠")
		_ctrl.hud._log("✦ 碎片王冠：首击分裂 50%% 跨元素追击（%s 元素，穿透 %d）" % [ElementCounter.label(pick_elem), cdmg])

	# 无罪之印：无空转且无废铁叠 1 层（上限 5）并回合末按层回血 +3
	if has_trigger("innocence_seal"):
		var max_st := int(trigger_param("innocence_seal", "max_stacks", 5))
		var empty_spin := bool(summary.get("empty_spin", total_dmg <= 0.0 and int(summary.get("shield_gain", 0)) <= 0 and int(summary.get("heal_gain", 0)) <= 0))
		if tcount == 0 and not empty_spin and room_innocence < max_st:
			room_innocence += 1
			_notify("✦ 无罪之印 +1层", Color(0.95, 0.95, 0.78), false)
		var per_heal := int(trigger_param("innocence_seal", "heal_per_stack", 3))
		var heal_total := room_innocence * per_heal
		if heal_total > 0:
			_heal_player_with_overflow(heal_total)

	_ctrl.apply_enemy_hp_floor()
	_reset_spin_flags_after_call()


func _reset_spin_flags_after_call() -> void:
	_armor_broken_fired_this_spin = false
	_frost_triple_done_this_spin = false


func _live_trash_count() -> int:
	var n := 0
	if _ctrl == null:
		return n
	for c in _ctrl.REELS:
		if c < _ctrl.grid.size() and not _ctrl.grid[c].is_empty():
			var s: SymbolData = _ctrl.grid[c][0]
			if s == null or String(s.kind) == "trash":
				n += 1
	return n


func _crown_element(fallbacks: Array) -> String:
	var def_elem := String(_ctrl.enemy_element)
	for e in ElementCounter.ELEMENTS:
		if ElementCounter.multiplier(e, def_elem) > 1.0:
			return e
	if fallbacks.is_empty():
		return "fire"
	var pick := String(fallbacks[_crown_rot_idx % fallbacks.size()])
	_crown_rot_idx = (_crown_rot_idx + 1) % maxi(1, fallbacks.size())
	return pick


func _deal_pierce(dmg: int, text: String, tag_name: String) -> void:
	if dmg <= 0 or _ctrl.enemy_hp <= 0:
		return
	_ctrl.combat.apply_enemy_damage(float(dmg), true)
	_notify(text, Color(1.0, 0.78, 0.30), true)
	_ctrl.hud._log("✦ %s：无视护甲真伤/穿透 %d" % [tag_name, dmg])


func _heal_player_with_overflow(amount: int) -> void:
	if amount <= 0 or _ctrl == null:
		return
	var missing: int = maxi(0, int(_ctrl.player_hp_max) - int(_ctrl.player_hp))
	var hp_gain: int = mini(amount, missing)
	_ctrl.player_hp += hp_gain
	if hp_gain > 0:
		_notify("✦ 无罪回春 +%d" % hp_gain, Color(0.55, 1.0, 0.65), false)
	var overflow: int = amount - hp_gain
	if overflow > 0:
		on_heal_overflow(overflow)


# ---------------------------------------------------------------------------
# 6. 击破敌人护甲 / 三连感知
# ---------------------------------------------------------------------------

# 供 CombatSystem 在 _phase_counter 判出三连时提前通知（保证同 SPIN 攻击段吃到霜核 +30%）
func notify_triple() -> void:
	if _ctrl == null or _deprived() or _frost_triple_done_this_spin:
		return
	if has_trigger("frost_core"):
		_frost_triple_done_this_spin = true
		_apply_frost_core_trigger("三连")


func _apply_frost_core_trigger(from_what: String) -> void:
	var stacks := int(trigger_param("frost_core", "frost_stacks", 2))
	_ctrl.add_enemy_status("frost", stacks)
	frost_boost_turn = true
	_notify("✦ 霜核 2霜 +30%", Color(0.60, 0.88, 1.0), true)
	_ctrl.hud._log("✦ 霜核之心（%s）：挂 %d 层霜冻，本回合剩余伤害 +30%%" % [from_what, stacks])


# 回合剩余伤害乘区（在 CombatSystem.apply_enemy_damage 统一乘算）
func damage_taken_mult() -> float:
	if _ctrl == null or _deprived():
		return 1.0
	var m := 1.0
	if crush_vuln_turns > 0 and has_trigger("crush_seal"):
		m *= float(trigger_param("crush_seal", "vuln_mult", 1.35))
	if frost_boost_turn and has_trigger("frost_core"):
		m *= 1.0 + float(trigger_param("frost_core", "dmg_bonus_ratio", 0.30))
	return m


# 战斗链专用：单次 SPIN 内去重（on_counter 清甲与后段 HP/护甲差值检测不重复触发同一击破）
func notify_armor_broken_once() -> void:
	if _armor_broken_fired_this_spin:
		return
	on_armor_broken()
	_armor_broken_fired_this_spin = true


# 公开事件钩子：每次显式调用即触发一次（内部不做去重，去重由战斗链 notify_armor_broken_once 负责）
func on_armor_broken() -> void:
	if _ctrl == null or _deprived():
		return
	if has_trigger("crush_seal"):
		crush_vuln_turns = int(trigger_param("crush_seal", "vuln_turns", 2))
		_crush_vuln_set_turn = _cur_turn()
		crush_armor_cancel_armed = true
		_crush_watch_floor = int(_ctrl.enemy_armor)
		_notify("✦ 碎甲之印 易伤", Color(1.0, 0.70, 0.32), true)
		_ctrl.hud._log("✦ 碎甲之印：破甲易伤 2 回合（承伤 +35%）并抵消下一次叠甲")
	if has_trigger("frost_core"):
		_apply_frost_core_trigger("破甲")


# 敌人叠甲抵消：公开给测试与结算点（返回实际入账的叠甲量）
func apply_crush_armor_gain(amount: int) -> int:
	if amount <= 0:
		return 0
	if _ctrl != null and not _deprived() and crush_armor_cancel_armed and has_trigger("crush_seal"):
		crush_armor_cancel_armed = false
		_notify("✦ 绝对粉碎 抵甲", Color(1.0, 0.72, 0.34), true)
		_ctrl.hud._log("✦ 碎甲之印：抵消敌人下一次叠甲 +%d" % amount)
		return 0
	return amount


# 在回合开始/敌方行动后对直接 enemy_armor += 的叠甲来源做确定性拦截
func check_crush_armor_gain() -> void:
	if _ctrl == null:
		return
	if _deprived() or not crush_armor_cancel_armed or not has_trigger("crush_seal"):
		_crush_watch_floor = int(_ctrl.enemy_armor)
		return
	var cur := int(_ctrl.enemy_armor)
	if cur > _crush_watch_floor:
		apply_crush_armor_gain(cur - _crush_watch_floor)
		_ctrl.enemy_armor = _crush_watch_floor
	else:
		_crush_watch_floor = cur


# ---------------------------------------------------------------------------
# 7. 治疗溢出
# ---------------------------------------------------------------------------

func on_heal_overflow(overflow: int) -> void:
	if overflow <= 0 or _ctrl == null or _deprived():
		return
	if not has_trigger("redemption_heart"):
		return
	var sh := int(round(float(overflow) * float(trigger_param("redemption_heart", "shield_ratio", 1.0))))
	var ldmg := int(round(float(overflow) * float(trigger_param("redemption_heart", "light_pierce_ratio", 1.5))))
	_ctrl.player_shield += sh
	if ldmg > 0 and _ctrl.enemy_hp > 0:
		_ctrl.combat.apply_enemy_damage(float(ldmg), true)
	_notify("✦ 溢愈圣光 +%d盾 -%d" % [sh, ldmg], Color(1.0, 0.95, 0.55), false)
	_ctrl.hud._log("✦ 溢愈圣光：治疗溢出 %d → 护盾 +%d（100%%）并造成 %d 光属性穿透伤（150%%）" % [overflow, sh, ldmg])


# ---------------------------------------------------------------------------
# 8. 挂状态 / DoT 结算
# ---------------------------------------------------------------------------

func on_status_applied(status_type: String, stacks: int) -> void:
	if _ctrl == null or stacks <= 0 or _deprived():
		return
	if not has_trigger("venom_gland"):
		return
	# 挂毒/灼烧额外 +1 层（与静态 dot_amp 叠加规则独立走钩子，data trigger_params 可调）
	if status_type in ["poison", "burn"]:
		var bonus := int(trigger_param("venom_gland", "status_bonus_stacks", 1))
		_ctrl.enemy_status[status_type] = int(_ctrl.enemy_status.get(status_type, 0)) + bonus
		if bool(_ctrl.turn_resolved) and _ctrl.enemy_status_pending.has(status_type):
			_ctrl.enemy_status_pending[status_type] = int(_ctrl.enemy_status_pending[status_type]) + bonus
		_notify("✦ 毒腺囊 +%d层" % bonus, Color(0.55, 1.0, 0.45), true)
	_check_venom_burst()


func on_dot_ticked(dot_damage: int) -> void:
	if dot_damage <= 0 or _ctrl == null or _deprived():
		return
	if has_trigger("void_echo"):
		var ratio := float(trigger_param("void_echo", "dot_shield_ratio", 0.35))
		var sh := int(round(float(dot_damage) * ratio))
		if sh > 0:
			_ctrl.player_shield += sh
			_notify("✦ 虚空回响 +%d盾" % sh, Color(0.66, 0.80, 1.0), false)
	if has_trigger("venom_gland"):
		_check_venom_burst()


func _check_venom_burst() -> void:
	if _ctrl == null or _deprived() or not has_trigger("venom_gland"):
		return
	var threshold := int(trigger_param("venom_gland", "burst_threshold", 8))
	var bdmg := int(trigger_param("venom_gland", "burst_damage", 35))
	var keep_ratio := float(trigger_param("venom_gland", "burst_keep_ratio", 0.5))
	for st in _ctrl.enemy_status.keys():
		if _ctrl.status_system.status_base(String(st)) <= 0.0:
			continue   # 只对伤害型 DoT 生效（frost base=0 减攻控制不参与）
		var cur := int(_ctrl.enemy_status.get(st, 0))
		if cur < threshold:
			continue
		var remain := maxi(1, int(ceil(float(cur) * keep_ratio)))
		_ctrl.enemy_status[st] = remain
		if _ctrl.enemy_status_pending.has(st):
			_ctrl.enemy_status_pending[st] = mini(int(_ctrl.enemy_status_pending[st]), remain)
		if _ctrl.combat != null and _ctrl.enemy_hp > 0:
			_ctrl.combat.apply_enemy_damage(float(bdmg), true)
		_notify("✦ 酸蚀爆裂 -%d" % bdmg, Color(0.55, 1.0, 0.35), true)
		_ctrl.hud._log("✦ 酸蚀爆裂：%s 达 %d 层 → %d 穿透伤，层数减半保留 %d 层" % [String(st), threshold, bdmg, remain])


# ---------------------------------------------------------------------------
# 9. 玩家受敌攻击（减伤在 incoming_damage_mult 前置；反伤/锁血在此后置）
# ---------------------------------------------------------------------------

# 前置减伤倍率（由 CombatSystem.enemy_attack_effective 调用，保证 HUD 预告 = 闸口结算）
func incoming_damage_mult(is_direct_attack: bool) -> float:
	if _ctrl == null or _deprived():
		return 1.0
	var m := 1.0
	if is_direct_attack and has_trigger("rhythm_shell") and _cur_turn() % 2 == 1:
		m *= 1.0 - float(trigger_param("rhythm_shell", "odd_dr", 0.35))
	if has_trigger("innocence_seal") and room_innocence > 0:
		m *= maxf(0.2, 1.0 - float(trigger_param("innocence_seal", "dr_per_stack", 0.05)) * float(room_innocence))
	return m


# 后置效果：stone_shard 盾损 100% 穿透反弹 / 无盾 25% 反弹；hero_emblem 锁血 1 HP + 清负面 + 下回合必暴
# 仅对敌人直接攻击（reason=="attack"）由闸口调用
func on_player_incoming_damage(_raw_dmg: int, _shield_before: int, shield_lost: int, hp_lost: int) -> void:
	if _ctrl == null:
		return
	if _deprived():
		# 封锁期间只检查勇者之证也不触发（非豁免）
		return
	if silence_atk_mult_turn < 1.0 and has_trigger("silence_seal"):
		_silence_atk_consumed = true
	if has_trigger("stone_shard"):
		var refl := 0
		if shield_lost > 0:
			refl += int(round(float(shield_lost) * float(trigger_param("stone_shard", "shield_lost_reflect", 1.0))))
		if hp_lost > 0 and shield_lost <= 0:
			refl += int(round(float(hp_lost) * float(trigger_param("stone_shard", "no_shield_reflect", 0.25))))
		if refl > 0 and _ctrl.enemy_hp > 0:
			_deal_pierce(refl, "✦ 石屑反震 -%d" % refl, "石屑之心")
	check_emergency_lockblood()


func check_emergency_lockblood() -> bool:
	if _ctrl == null or _ctrl.player_hp > 0 or _deprived():
		return false
	if not has_trigger("hero_emblem") or hero_emblem_used:
		return false
	hero_emblem_used = true
	_ctrl.player_hp = 1
	_ctrl.player_frost = 0
	_ctrl.frozen_cols.clear()
	_ctrl.player_status.clear()
	if _ctrl.debuffs != null:
		_ctrl.debuffs.clear_status(_ctrl)
		_ctrl.debuffs.clear_interference(_ctrl)
	hero_next_all_crit = true
	_notify("✦ 勇者之证 锁血!", Color(1.0, 0.86, 0.28), false)
	_ctrl.hud._log("✦ 勇者之证：每房首次致命伤锁血 1 HP、清空自身负面状态，下回合全部攻击必暴！")
	return true


# ---------------------------------------------------------------------------
# 10. 敌人发动干扰/封锁（void_echo 唯一豁免 deprived_level）
# ---------------------------------------------------------------------------

func on_enemy_interfere(intent_type: String) -> void:
	if _ctrl == null or intent_type == "" or intent_type == "none":
		return
	# 唯一豁免：void_echo 干扰返盾在 deprived_level >= 1 下也正常触发
	if has_trigger("void_echo"):
		_void_give_shield(float(trigger_param("void_echo", "interf_shield", 10.0)), "干扰返盾")

	if _deprived():
		return

	# 静默之印：敌本回合攻 -35%，玩家下回合首击 +30%
	if has_trigger("silence_seal"):
		var down := float(trigger_param("silence_seal", "enemy_atk_down", 0.35))
		silence_atk_mult_turn = minf(silence_atk_mult_turn, 1.0 - down)
		_silence_atk_consumed = false
		_silence_atk_carried = false
		silence_next_first_hit = true
		_notify("✦ 静默反制 敌攻-%d%%" % int(round(down * 100.0)), Color(0.72, 0.94, 1.0), false)
		_ctrl.hud._log("✦ 静默之印：反制敌人 %s 干扰 → 本回合敌攻 -%d%%，下回合首击 +%d%%" % [
			intent_type, int(round(down * 100.0)), int(round((float(trigger_param("silence_seal", "first_hit_mult", 1.30)) - 1.0) * 100.0))])


func _void_give_shield(sh: float, tag_txt: String) -> void:
	var v := int(round(sh))
	if v <= 0 or _ctrl == null:
		return
	_ctrl.player_shield += v
	_notify("✦ 虚空回响 +%d盾" % v, Color(0.70, 0.78, 1.0), false)
	_ctrl.hud._log("✦ 虚空回响（%s）：敌人干扰/封锁反补玩家 +%d 护盾" % [tag_txt, v])


# 供 CombatSystem.enemy_attack_effective 读取本回合敌攻减益（静默之印）
func enemy_atk_debuff_mult() -> float:
	if _ctrl == null or _deprived():
		return 1.0
	if silence_atk_mult_turn < 1.0 and has_trigger("silence_seal"):
		return silence_atk_mult_turn
	return 1.0
