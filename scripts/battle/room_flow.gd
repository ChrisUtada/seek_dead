# RoomFlow — 房间推进 / 间歇态 / 元进度与铁砧编排（P2 架构还债，2026-08-24 自 duel_controller 迁入）
# 运行时经 duel_controller preload 实例化（不注册全局 class_name——headless 测试环境不刷新类缓存）。
# 职责：M1 战后成长三槽编排（历练/熟练结算 → 三槽选择 → 铁砧点/金币/drops → 间歇）、
#       间歇态抽屉、战败回整备、铁砧摇奖入口。controller 留单行转发器，HUD 信号连接面不变。
# 状态归属不变：in_interroom / game_state / meta 等仍由 controller 持有，经 _ctrl 读写。

var _ctrl  # DuelController

# 体验单（2026-12-10）：局内存档清理（局末/战败/放弃）。
const RUN_SAVE = preload("res://scripts/systems/run_save.gd")


func _init(ctrl) -> void:
	_ctrl = ctrl


# 清房推进编排（成长三选一）：
# 普通 / 精英胜利 → 结算历练/熟练并生成成长三选一；选一项、付费重抽或免费跳过。
# 任意结算后清空本次未选成长，不进入下一战；BOSS 未选成长采用同一清空规则。
var post_battle_active := false

# L3 §6.6：本场战果快照（胜利结算后生成，供三选一界面同屏展示；零额外点击）
var last_battle_summary: Dictionary = {}
var _summary_before: Dictionary = {}
var _post_offer: Array = []       # 本次胜利可用的成长候选（0 或 1 项，展示前冻结）
var _phase := ""                  # "" | "loot" | "growth"
var _loot_view: Dictionary = {}


func begin_post_battle() -> void:
	if post_battle_active:
		return
	post_battle_active = true
	# L3 §6.6：先结算再开三选一——本场战果在三选一打开时已全部确定，供界面同屏展示。
	# 原本 _award_victory 在 finish_room（选完之后）才发，改到这里提前发，确保战果栏数字准确。
	_snapshot_before()
	_settle_victory()
	_award_victory(false)   # 铁砧/金币/掉落提前结算（原在 finish_room）
	_finish_battle_summary(false)
	# T1.6 正式收口：克制武器不再自动发放——它作为精英三选一的第 1 张候选出现，
	# 玩家以「放弃一次强化」为代价换取克制武器（机会成本替代旧的自动赠送+强化双供给）。
	# 成长候选先冻结：战利品阶段的 post_battle_has_growth() 仍要能回答「本房有没有真实成长」。
	_post_offer = _growth_candidates()
	_start_loot_phase()


# 新一局 / 回整备：清掉未完成的战后结算状态（避免跨局残留 active=true 卡住下一局）。
func reset_flow() -> void:
	post_battle_active = false
	_post_offer = []
	_phase = ""
	_loot_view = {}


func _start_loot_phase() -> void:
	_phase = "loot"
	# T1.4 正式收口：精英房战后走强化专项 Draft（3 张高价值强化，替代自动护符，无双发）
	if _ctrl.current_room != null and String(_ctrl.current_room.kind) == "elite":
		_loot_view = _ctrl._reward_system.build_elite_draft_view()
	else:
		_loot_view = _ctrl._reward_system.build_loot_offer(_current_source(), _current_act(), {"growth_only": true})
	if not bool(_loot_view.get("ok", false)):
		_ctrl._reward_system.settle_loot_skip()
		_ctrl._post_battle.clear_pending_choices()
		_finish_post_battle(Callable())
		return
	_ctrl.hud.show_loot_offer(_loot_view)


# 任意战利品结算后，本次未选成长全部放弃，不再保留到下一战。
func after_loot_settled() -> void:
	if not post_battle_active or _phase != "loot":
		return
	_ctrl._post_battle.clear_pending_choices()
	_finish_post_battle(Callable())


# 重抽：支付递增金币，普通战利品与 queued 成长都重新生成，品质层不变。
func on_loot_reroll() -> void:
	if not post_battle_active or _phase != "loot":
		return
	_ctrl._post_battle.reroll_choices()
	var v: Dictionary = _ctrl._reward_system.reroll_loot_offer(_ctrl._reward_system.loot_locked_index())
	if bool(v.get("ok", false)):
		_loot_view = v
		_ctrl.hud.refresh_loot_offer(v)


# Sprint 6B：锁列互斥切换（只刷新锁态，绝不重播滚动动画）
func on_loot_lock_toggled(index: int) -> void:
	if not post_battle_active or _phase != "loot":
		return
	var res: Dictionary = _ctrl._reward_system.toggle_loot_lock(index)
	if bool(res.get("ok", false)):
		_loot_view["locked_index"] = int(res["locked_index"])
		_ctrl.hud.refresh_loot_lock_state(_loot_view)


# 免费跳过：不发放本次战利品，未选成长同时放弃。
func skip_loot() -> void:
	if not post_battle_active or _phase != "loot":
		return
	_ctrl._reward_system.settle_loot_skip()
	_ctrl._post_battle.clear_pending_choices()
	_finish_post_battle(Callable())


# 整体跳过：战利品与未选成长都放弃。
func skip_post_battle() -> void:
	if not post_battle_active:
		return
	if _phase == "loot":
		_ctrl._reward_system.settle_loot_skip()
	_ctrl._post_battle.clear_pending_choices()
	_finish_post_battle(Callable())


# 旧成长阶段兼容入口：未选成长不再保留。
func defer_growth() -> void:
	if not post_battle_active:
		return
	_ctrl._post_battle.clear_pending_choices()
	_finish_post_battle(Callable())


func _enter_growth_phase() -> void:
	_phase = "growth"
	_post_offer = _growth_candidates()
	var cand: Dictionary = _post_offer[0] if not _post_offer.is_empty() else {}
	if cand.is_empty():
		_finish_post_battle(Callable())
		return
	_ctrl.hud.show_loot_growth(cand, _growth_summary_text())


func _growth_candidates() -> Array:
	var g: Dictionary = _ctrl._post_battle.build_growth(_current_kind())
	return [] if g.is_empty() else [g]


func _current_source() -> String:
	var k := _current_kind()
	return k if k in ["normal", "elite"] else "normal"


func _current_act() -> int:
	if _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size():
		return maxi(1, int(_ctrl.ROOMS[_ctrl.room_index].act))
	return 1


func finish_room(apply_fn: Callable, is_boss: bool) -> void:
	if post_battle_active:
		_finish_post_battle(apply_fn)
		return
	_ctrl.hud.hide_reward_screen()
	_settle_victory()
	_ctrl._post_battle.clear_pending_choices()
	if apply_fn.is_valid():
		apply_fn.call()
	# L3 §6.6：_award_victory 已提前（普通战在 begin_post_battle / BOSS 在 prepare_boss_summary），此处不再重复。
	_after_victory()


func _finish_post_battle(apply_fn: Callable) -> void:
	if not post_battle_active:
		return
	post_battle_active = false
	_ctrl._post_battle.clear_pending_choices()
	_phase = ""
	_post_offer = []
	_loot_view = {}
	_ctrl.hud.hide_reward_screen()
	if apply_fn.is_valid():
		apply_fn.call()
	# L3 §6.6：_award_victory(false) 已提前到 begin_post_battle，此处不再重复结算。
	_after_victory()


# 房间胜利的成长节奏：房间计数 → 技艺结算 → 熟练（等级已移除）。
func _settle_victory() -> void:
	# 体验单（2026-12-10）：已结算战斗数 +1（存档字段；读档重打同一房后仍与不间断对照一致）。
	_ctrl.battles_fought = int(_ctrl.battles_fought) + 1
	if _ctrl.get("_unlock_system") != null:
		_ctrl._unlock_system.on_battle_won()
	if _ctrl._telemetry != null:
		_ctrl._telemetry.on_room_clear()   # M1-06：清房耗时
	if _ctrl._journal != null:
		_ctrl._journal.note_battle_end("win")   # G5 工具：战斗胜利（战败由局末收口）
	var kind := _current_kind()
	# P0.3：技艺保底计数归 RewardSystem（V1.1 §23 单一权威来源）
	# 普通/精英战后走 Draft 三选一 → 计入；BOSS 走专属战利品 → 不计入
	_ctrl._reward_system.note_skill_pity_room(kind != "boss")
	_ctrl.growth.apply_victory_perks(kind)   # G7-A S1：回春 / 积蓄（无对应技艺时为空操作）
	_ctrl.mastery.settle_room(kind)    # M2-02：样板武器按本房有效结算累计熟练


# 与选择无关的清房收益：金币 / T8 掉落（S5-3 起不再发铁砧点）。
func _award_victory(is_boss: bool) -> void:
	_ctrl._meta_store.award_gold(is_boss)    # S6+S8：清房金币 + 利息
	_ctrl._reward_system.apply_room_drops()   # T8：普通房 12% 掉消耗品；精英护符已由强化 Draft 替代（BOSS 走自身战利品）
	# G6-2：Boss 遗物胜利时保证入账（不再混入三选一候选）；grant 内部按 run_relics 去重，重复调用安全。
	if is_boss:
		_ctrl._reward_system.grant_boss_relic(_ctrl.current_room)
	if is_boss and _ctrl._career != null:
		_ctrl._career.on_boss_cleared()        # G6-01：BOSS 通关 → 一次性生涯成就（只记录，不发属性）
	if is_boss and _ctrl._codex != null:
		_ctrl._codex.record_run(_ctrl.mastery)   # G6-04：记录本局武器最高熟练与铭印组合


# ===== L3 §6.6 战果快照（before/after 差值，不改任何结算逻辑）=====
# BOSS 战入口：三选一打开前调用——提前结算收益并生成战果快照（普通战在 begin_post_battle 内）。
func prepare_boss_summary() -> void:
	_snapshot_before()
	_settle_victory()
	_award_victory(true)
	_finish_battle_summary(true)


func _snapshot_before() -> void:
	_summary_before = {
		"gold": int(_ctrl.gold),
		"charms": _ctrl.selected_charms.duplicate(),
		"consumables": [],
	}
	for slot in _ctrl.consumable_slots:
		_summary_before["consumables"].append(String(slot.get("path", "")))


func _finish_battle_summary(is_boss: bool) -> void:
	var d_gold: int = int(_ctrl.gold) - int(_summary_before.get("gold", 0))
	# 掉落：护符/消耗品的集合差（本场新入账的）
	var drops: Array[String] = []
	var before_charms: Array = _summary_before.get("charms", [])
	for p in _ctrl.selected_charms:
		if not before_charms.has(p):
			drops.append("护符")
	var before_cons: Array = _summary_before.get("consumables", [])
	var now_cons: Array[String] = []
	for slot in _ctrl.consumable_slots:
		now_cons.append(String(slot.get("path", "")))
	for p in now_cons:
		if not before_cons.has(p):
			drops.append("消耗品")
	var drop_txt: String = "、".join(drops) if not drops.is_empty() else "无"
	# G7-4：战后复核接入统一机器摘要的可归因行（回路触发/未触发 + 赔付口径）
	var attribution: Array[String] = []
	if _ctrl.machine_summary != null:
		attribution = _ctrl.machine_summary.attribution_lines()
	last_battle_summary = {
		"gold": d_gold,
		"mastery": "本场武器熟练已结算",   # 熟练按本房有效结算，无单一增量字段
		"drops": drop_txt,
		"is_boss": is_boss,
		"attribution": attribution,
		"text": "金币 +%d · 熟练已计 · 掉落 %s" % [
			d_gold, drop_txt],
	}


func _after_victory() -> void:
	# Sprint 6A：线性模式开局未带终局首领但本局当场补齐第 12 位常规首领时，动态追加并进入终局
	if _ctrl.run_nodes == null and _ctrl.room_index >= 0 and _ctrl.room_index < _ctrl.ROOMS.size() \
			and _ctrl.room_index == _ctrl.ROOMS.size() - 1:
		var last_r: RoomData = _ctrl.ROOMS[_ctrl.room_index]
		if last_r != null and not bool(last_r.final_boss) and String(last_r.kind) == "boss" \
				and _ctrl.should_enter_final_boss():
			var fb: RoomData = _ctrl._find_final_boss()
			if fb != null and not _ctrl.ROOMS.has(fb):
				_ctrl.ROOMS.append(fb)
	if _ctrl._is_run_final(_ctrl.room_index):
		RUN_SAVE.clear_save()                         # 通关整局：不再保留可继续的局内存档
		log_telemetry()                               # M1-06：整局结束打印遥测
		_ctrl._reward_system.show_meta_choice()        # 通关整局（最终 BOSS）→元进度结算（持久生效）→回整备
	else:
		enter_interroom()   # opt-in 商店：进入房间歇态（🛒 可选，▶ 下一房继续）
	_ctrl.hud._refresh_meta()   # 幂等兜底：各子系统方法已自包含刷新，防编排层遗漏


func _current_kind() -> String:
	if _ctrl.room_index < 0 or _ctrl.room_index >= _ctrl.ROOMS.size():
		return "normal"
	return String(_ctrl.ROOMS[_ctrl.room_index].kind)


# 当前三槽候选（测试 / 探针只读）。
func post_offer() -> Array:
	return _post_offer


# 成长位是否为真实成长触发（技艺 / 铭印）；fallback 对策不算。
func post_battle_growth_candidate() -> Dictionary:
	for c in _post_offer:
		if String(c.get("slot", "")) == "growth" and String(c.get("kind", "")) in ["perk", "imprint", "awakening"]:
			return c
	return {}


func post_battle_has_growth() -> bool:
	return not post_battle_growth_candidate().is_empty()


# 测试 / bot 用：按槽位偏好自动选择一项并确认（与玩家点卡走同一套应用路径）。
# Step 7：先结算战利品（取第一项可正常授予的物品；全是替换 / 转化时按跳过），再处理成长位。
# want_growth_id 非空时，只接受该 id 的成长卡（探针按铭印类型分组用）；不匹配则保留到下次。
func auto_pick_post_battle(prefer: Array = ["growth", "supply", "build"], want_growth_id: String = "") -> bool:
	if not post_battle_active:
		return false
	if _phase == "loot":
		_auto_settle_loot(prefer, want_growth_id)
		if not post_battle_active:
			return true
	if _phase != "growth":
		return false
	var chosen := _growth_candidate(want_growth_id)
	if chosen.is_empty() or not prefer.has("growth"):
		defer_growth()
		return true
	_ctrl._on_post_battle_growth_chosen(chosen)
	return true


# bot 策略：优先处理 queued 成长，再取普通战利品；保留无替换与跳过兜底。
# 体验单（2026-12-10）C 组：选卡按内容规则，不看下标——键 = 增长 id > 奖励 id > 路径 > 标题，
# 取字典序最小。C4 反证：同一组卡临时打乱顺序，选择不变（规则同步写在 tests/smoke_root.gd 头部）。
func _auto_settle_loot(prefer: Array = [], want_growth_id: String = "") -> void:
	var opts: Array = _ctrl._reward_system.loot_offer_view().get("options", [])
	if prefer.has("growth"):
		var gi := bot_growth_index(opts, want_growth_id)
		if gi >= 0:
			_ctrl._on_loot_offer_chosen(gi)
			return
	var pick := bot_fallback_index(opts)
	var res: Dictionary = {}
	if pick >= 0:
		res = _ctrl._reward_system.settle_loot_offer(pick)
	if not bool(res.get("ok", false)):
		res = _ctrl._reward_system.settle_loot_skip()
	after_loot_settled()


# bot 内容键（与候选所在下标无关）。
static func bot_option_key(o: Dictionary) -> String:
	var k := String(o.get("id", ""))
	if k != "":
		return k
	var ge = o.get("growth_entry", {})
	if ge is Dictionary:
		k = String((ge as Dictionary).get("growth_id", ""))
	if k != "":
		return k
	k = String(o.get("growth_id", ""))
	if k != "":
		return k
	k = String(o.get("path", ""))
	if k != "":
		return k
	return String(o.get("title", ""))


# 成长卡（技艺 perk_* / queued_growth）按内容键取最小。
static func bot_growth_index(opts: Array, want_growth_id: String = "") -> int:
	var best := -1
	var best_key := ""
	for i in opts.size():
		var o = opts[i]
		if not (o is Dictionary):
			continue
		var d: Dictionary = o
		var is_perk := String(d.get("id", "")).begins_with("perk_")
		var is_queued := String(d.get("kind", "")) == "queued_growth"
		if not is_perk and not is_queued:
			continue
		if want_growth_id != "" and bot_option_key(d) != want_growth_id:
			continue
		var k := bot_option_key(d)
		if best < 0 or k < best_key:
			best = i
			best_key = k
	return best


# 普通战利品：先按内容取可直发的物品/熟练，再按内容取不需要替换的一张。
static func bot_fallback_index(opts: Array) -> int:
	var best := -1
	var best_key := ""
	var any := -1
	var any_key := ""
	for i in opts.size():
		var o = opts[i]
		if not (o is Dictionary):
			continue
		var d: Dictionary = o
		if bool(d.get("needs_replace", false)):
			continue
		var k := bot_option_key(d)
		if any < 0 or k < any_key:
			any = i
			any_key = k
		if String(d.get("kind", "")) == "item" and String(d.get("grant", "")) in ["item", "mastery"]:
			if best < 0 or k < best_key:
				best = i
				best_key = k
	return best if best >= 0 else any


func _growth_candidate(want_growth_id: String = "") -> Dictionary:
	for cand in _post_offer:
		if String(cand.get("slot", "")) != "growth":
			continue
		if String(cand.get("kind", "")) not in ["perk", "imprint"]:
			continue
		if want_growth_id != "" and String(cand.get("growth_id", "")) != want_growth_id:
			continue
		return cand
	return {}


# 当前阶段（测试 / 探针只读）："" | "loot" | "growth"。
func post_battle_phase() -> String:
	return _phase


func loot_view() -> Dictionary:
	return _loot_view.duplicate(true)


# P0-2：成长摘要（结算页头 + 确认后日志），让「本局成长方向」可复述。
func _growth_summary_text() -> String:
	var bits: Array[String] = []
	if not _ctrl.growth.perk_ids.is_empty():
		bits.append(_ctrl.growth.summary_line())
	if _ctrl.mastery.imprint_total() > 0:
		bits.append(_ctrl.mastery.summary_line())
	return "本局成长：" + " ｜ ".join(bits)


# M1-06：局末遥测输出（真人评测指标；只打印/记日志，不改变结算）
func log_telemetry() -> void:
	if _ctrl._journal != null:
		_ctrl._journal.finish()   # G5 工具：局末写 JSON + 预填记录表（只读，不改结算）
	if _ctrl._telemetry == null:
		return
	# P4：记录局末结果（构筑标签 vs 通关/死亡，仅作相关性观察）
	var win: bool = _ctrl.game_state == DuelController.FlowState.WON
	var tags: Array = []
	var affinity = _ctrl.get("element_affinity")
	if affinity is Dictionary:
		for k in affinity:
			if int(affinity[k]) > 0:
				tags.append("build." + String(k))
	_ctrl._telemetry.on_run_outcome(win, int(_ctrl.room_index), tags)
	var txt: String = _ctrl._telemetry.summary_text()
	print("TELEMETRY|" + txt)
	_ctrl.hud._log("📊 本局遥测：" + txt)


func enter_interroom(roll_shop: bool = true) -> void:
	_ctrl.in_interroom = true
	# 体验单（2026-12-11）④：战斗房结算后直接推进到下一节点——
	# 岔路下一帧就出候选卡（不再经过「下一房」按钮），固定节点直接进房。
	# 常驻商店：重抽次数按“库存”重置，不随每场战斗清零。
	if _ctrl.run_nodes != null:
		_ctrl._node_advance_and_present()
		return
	_ctrl._shop_system.reroll_used = 0   # 2026-08-09：刷新次数随房间歇期清零（价格重新从 reroll_base 起）
	_ctrl.hud._hide_overlay()    # 防御性：确保胜利弹层已关闭，避免其遮挡/重触发
	_ctrl._refresh_interroom_entry()
	if roll_shop:
		# 每房间歇期货架生成一次——反复开关商店不刷新（防「买完再开刷货架」）
		_ctrl._roll_shop()
	_ctrl.invalidate_state()


# 🛒 入口已删除（体验单 2026-12-11 D 组）：商店只经节点模式里的商店房进入。
func on_next_room_pressed() -> void:
	_ctrl.in_interroom = false
	_ctrl._refresh_interroom_entry()
	# 体验单（2026-12-11）B 组：节点模式由节点状态机推进（岔路未选时不前进）。
	if _ctrl.run_nodes != null:
		_ctrl._node_advance_and_present()
		return
	# M-02b：挂起期间直接 return（双保险，防绕过章节头进房）；跨幕首房前先显示章节头。
	# 确认后由回调继续锻魂+进房（此处 return 防止提前进房/双发）。
	if _ctrl._chapter_pending_next_idx >= 0:
		return
	if _ctrl.maybe_show_chapter_intro(_ctrl.room_index + 1):
		return
	# T0-5：线性模式跨幕时触发对应锻魂。
	_ctrl._maybe_grant_linear_act_boon(_ctrl.room_index + 1)
	_ctrl._start_room(_ctrl.room_index + 1)


func on_shop_leave_pressed() -> void:
	# Sprint 7A：幕间圣所内打开的行商只是覆盖层，关店返回圣所，绝不推进节点或房间
	if _ctrl._chapter_intro != null and _ctrl._chapter_intro.visible:
		_ctrl.hud.hide_shop_screen()
		if _ctrl._chapter_intro.has_method("refresh_sanctuary_status"):
			_ctrl._chapter_intro.refresh_sanctuary_status()
		return
	# 体验单（2026-12-11）D 组：商店房离开 = 结算本节点并推进（不进战斗）。
	if _ctrl.run_nodes != null and _ctrl.current_room != null \
			and String(_ctrl.current_room.kind) == "shop":
		_ctrl._linear_shop_leave()
		return
	_ctrl.hud.hide_shop_screen()
	enter_interroom(false)   # 离开商店回房间歇态：不重滚货架（每房一次，防刷商店）


# 元进度确认：应用 + 落盘（子系统内）→ 回整备。
# 2026-10-31（P0）：原实现直接 _full_reset() 开新一局，导致「通关 / 一局结束」没有落点——
# 试玩者看不到结束信号，且整备 / 铁砧 / 图鉴只能靠战败进入，刚攒的铁砧点数无从花掉。
# 改为回整备：换配装、花铁砧点、看图鉴，确认后由 confirm_loadout → full_reset 开新局。
func on_meta_choice_chosen(opt: Dictionary) -> void:
	_ctrl.hud.hide_meta_screen()
	_ctrl._reward_system.on_meta_choice_chosen(opt)   # 元进度应用 + 落盘（_save_meta 在子系统内）
	_ctrl.hud._refresh_meta()
	return_to_loadout()


# 失败弹层按钮：关闭弹层；LOST → 回整备开新局。
func on_overlay_button_pressed() -> void:
	_ctrl.hud._hide_overlay()    # 关闭失败弹层（通关已改走 reward→meta 直链，无 cleared 弹层）
	if _ctrl.game_state == _ctrl.FlowState.LOST:
		return_to_loadout()


# 战败回整备：落盘保进度 → 清上局勾选/腰带/成长 → 解除终态 → 重开整备页。
func return_to_loadout() -> void:
	# Sprint 6D：先取消旧战斗协程/旋转，防止放弃后旧协程在整备页继续醒来
	if _ctrl.turn_flow != null:
		_ctrl.turn_flow.cancel_active_turn()
	if _ctrl._chapter_intro != null:
		_ctrl._chapter_intro.hide()
	_ctrl._chapter_pending_next_idx = -1
	_ctrl.hud.hide_shop_screen()
	RUN_SAVE.clear_save()   # 战败 / 放弃 / 通关结算回整备：本局存档立即失效
	_ctrl._meta_store.save_meta()
	# S4-2：仅清整备页可见的本局残留，不调用完整 reset_run_state（避免快照双调漏算新收藏）
	_ctrl._loadout_system.reset_loadout_visible_state()
	# 泛型数组属性跨对象只能 clear()/assign()，不能整体赋 []（运行时类型检查会拒绝）
	_ctrl.selected_loadout.clear()
	_ctrl.selected_skills.clear()
	_ctrl.selected_charms.clear()
	_ctrl.selected_consumables.clear()
	_ctrl.consumable_slots.clear()
	_ctrl.game_state = _ctrl.FlowState.PLAYING   # 解除 lost 终态，避免整备/铁砧界面误读终局
	_ctrl.hud._show_loadout_screen()
	_ctrl.in_loadout = true
	_ctrl.invalidate_state()


# 扫雷棋盘 Step 3：主动撤回整备（BoardScreen 二次确认后调用）。
# 不发 BOSS / 通关奖励，记录 result=retreat；图鉴、收藏、解锁与局外点数由 return_to_loadout 落盘保留。
func retreat_run() -> void:
	if _ctrl._journal != null:
		_ctrl._journal.finish("retreat")
	if _ctrl._codex != null:
		_ctrl._codex.record_run(_ctrl.mastery)   # 保留本局武器最高熟练（同战败口径）
	return_to_loadout()


# S5-4：返回整备（原 on_anvil_back_pressed 归一命名）
func on_back_to_loadout() -> void:
	_ctrl.hud.hide_meta_screen()
	_ctrl.hud._show_loadout_screen()   # 返回后重建整备 2D 场景（loadout 内会 hud.hide()）
	_ctrl.hud._update_loadout_anvil()