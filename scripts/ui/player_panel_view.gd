# PlayerPanelView — 左栏玩家面板视图逻辑（P2 架构还债，2026-08-24 自 battle_hud 迁入）
# 模式：照覆盖层 configure 注入——包装 battle_hud.tscn 静态 PlayerPanel 节点引用，
# 拥有装备图标行重建 / 腰带 4 格刷新 / 元素图标映射。节点仍由 tscn 提供（无场景手术），
# 本类只承载「这些节点怎么随状态刷新」的逻辑；battle_hud 留单行转发器。
# 数据一律读 controller.state 快照；使用请求发回 hud 的 consumable_used 信号（controller 统一结算）。

var _hud            # BattleHud
var weapons_row: Control
var charms_row: Control
var skills_row: Control
var consumable_cells: Array


func configure(hud, weapons_row_n: Control, charms_row_n: Control, skills_row_n: Control, cells: Array) -> void:
	_hud = hud
	weapons_row = weapons_row_n
	charms_row = charms_row_n
	skills_row = skills_row_n
	consumable_cells = cells


func controller():
	return _hud.controller


# 元素 emoji 映射（武器图标用；与 ElementCounter.label 文案轴解耦的视觉轴）
func element_icon(elem: String) -> String:
	match elem:
		"fire":   return "🔥"
		"ice":    return "❄"
		"poison": return "☠"
		"light":  return "✨"
		"dark":   return "🌑"
		_:        return ""   # 无属性：仅保留武器本体符号（⚔），避免 ⚔️ 变体在像素字体里成豆腐块


var _card_style: StyleBox = null
var _gear_sig := ""   # 装备签名：内容没变就不重建卡片，避免每次刷新把图标闪一下

# C2：左栏大图标卡片统一规格（左栏内宽 80 → 两列各 39px；高度 38 与 24 主图 + 9px 名对齐）
const CARD_MIN := Vector2(38, 38)
const CARD_NAME_W := 36.0


# 单张大图标卡片：PanelContainer（1px 细框）+ [24/16 图标 或 emoji] + 单行短名。
# 文案一律 clip，不撑宽；完整信息由调用方放进 tooltip。
func _make_gear_card(art: Texture2D, art_size: Vector2, emoji: String, short_name: String, tip: String, compact: bool = false) -> PanelContainer:
	if compact:
		art_size = Vector2(16, 16)
	if _card_style == null:
		var st := StyleBoxTexture.new()
		st.texture = preload("res://assets/ui/gilded_console/equipment_slot.png")
		st.set_texture_margin_all(8)
		st.set_content_margin_all(2)
		_card_style = st
	var card := PanelContainer.new()
	# 紧凑装备格只保留居中图标，名称与完整信息交给 tooltip。
	card.custom_minimum_size = Vector2(28, 28) if compact else CARD_MIN
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.tooltip_text = tip
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.add_theme_stylebox_override("panel", _card_style)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(vb)
	if art != null:
		var tr := TextureRect.new()
		tr.texture = art
		# 🔴 TextureRect 默认 expand_mode = EXPAND_KEEP_SIZE（最小尺寸跟着纹理走），
		# 且 STRETCH_KEEP_CENTERED 不缩放 —— 48px 物品图标会按原尺寸撑大整行卡片。
		# 必须 EXPAND_IGNORE_SIZE + KEEP_ASPECT_CENTERED 才会缩到 art_size。
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.custom_minimum_size = art_size
		tr.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(tr)
	else:
		var el := Label.new()
		el.text = emoji if emoji != "" else "—"
		el.custom_minimum_size = Vector2(art_size.x, art_size.y)
		el.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		el.add_theme_font_size_override("font_size", TypeScale.REEL)
		el.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		el.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		el.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(el)
	if compact:
		return card   # 紧凑卡不放名字，避免卡片被文字撑宽、并在 26px 里挤成省略号
	var nl := Label.new()
	nl.text = short_name
	nl.custom_minimum_size = Vector2(CARD_NAME_W, 0)
	nl.add_theme_font_size_override("font_size", TypeScale.TINY)
	nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nl.clip_text = true
	nl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(nl)
	return card


# 装备图标刷新（C2）：双武器 → 两列大卡片；技能 / 护符 → 并排大卡片。
# 武器取 24×24 art，无 art 才回落 16 icon_tex / emoji；完整名、元素、R 熟练、铭印进 tooltip。
# 技能/护符只占一张主卡，其余条目与技艺全部并入 tooltip（避免把卡片挤成多行小字）。
# 护符生效脉冲（2026-11-16）：护符不进转轮，无法靠格子高亮表达「它在起作用」，
# 因此在左栏护符卡上做一次金色脉冲。用 modulate + scale 而不是改 StyleBox
# —— _card_style 是所有卡片共享的同一个 StyleBoxFlat 实例，改它会波及全部卡片。
var _charm_pulse_tweens: Array = []


func pulse_charm_card(paths: Array = []) -> void:
	if charms_row == null:
		return
	# 护符可能是「CCard」（单个）或「CCard_i_xxx」（多个紧凑卡）——
	# 因为整备时护符已被压成总账（charm_damage_mult / *_trickle 等），
	# 调用方通过 paths 传入本回合真正响应的护符路径（来自 ctrl.charm_breakdown），
	# 因此能精确亮到「是哪一个护符在起作用」；空数组时退化为全部脉冲。
	for t in _charm_pulse_tweens:
		if t != null and is_instance_valid(t) and t.is_valid():
			t.kill()
	_charm_pulse_tweens.clear()
	for child in charms_row.get_children():
		var card := child as Control
		if card == null or not card.name.begins_with("CCard"):
			continue
		# 传了 paths 就只脉冲命中的那张卡（来自 ctrl.charm_breakdown 归因）；空数组 = 全部（兜底）
		if not paths.is_empty() and not paths.has(String(card.get_meta("charm_path", ""))):
			continue
		card.modulate = Color.WHITE
		card.pivot_offset = card.size * 0.5
		# 本类不是 Node（无 create_tween），由卡片节点自己创建 tween。
		var tw := card.create_tween()
		tw.set_parallel(true)
		tw.tween_property(card, "modulate", Color(2.2, 1.85, 0.85, 1.0), 0.14)
		tw.tween_property(card, "scale", Vector2(1.10, 1.10), 0.14)
		tw.set_parallel(false)
		tw.tween_property(card, "modulate", Color.WHITE, 0.40)
		tw.parallel().tween_property(card, "scale", Vector2.ONE, 0.40)
		_charm_pulse_tweens.append(tw)


# 武器 tooltip 动态段落：攻击/命中、槽位精锻详情（如有）、12 把 Rare/Epic 固有被动；不再出现 R1~R4 / 熟练。
func _weapon_detail_text(path: String, mastery) -> String:
	var lines: Array[String] = []
	var wd = load(path)
	var ctrl = controller()
	if wd != null:
		var atk: int = int(ctrl.weapon_power(path)) if ctrl != null and ctrl.has_method("weapon_power") else int(wd.base_power)
		var hit_r: float = float(ctrl.weapon_hit(path)) if ctrl != null and ctrl.has_method("weapon_hit") else float(wd.hit_rate)
		lines.append("%s · 攻%d / 命中 %d%%" % [String(wd.weapon_name), atk, int(round(hit_r * 100.0))])
	if mastery != null:
		var imp: String = mastery.imprint_text(path)
		if imp != "":
			lines.append("槽位精锻：" + imp)
	var wa = ctrl.get("_weapon_awakening") if ctrl != null else null
	if wa != null:
		var pl: String = String(wa.passive_line(path))
		if pl != "":
			lines.append(pl)
	return "\n".join(lines)


# 稀有度边框色：Common 暗灰 / Uncommon 绿 / Rare 蓝 / Epic 紫金；ReferenceRect 只画边框不占布局尺寸。
func _rarity_border_color(rar: String) -> Color:
	match rar:
		"uncommon":
			return Color(0.36, 0.80, 0.45, 1.0)
		"rare":
			return Color(0.38, 0.66, 1.0, 1.0)
		"epic":
			return Color(0.76, 0.46, 0.96, 1.0)
	return Color(0.40, 0.39, 0.38, 1.0)


func _apply_rarity_visual(card: PanelContainer, wd, forge_n: int) -> void:
	var rar := String(wd.rarity) if wd != null else "common"
	card.set_meta("rarity", rar)
	card.set_meta("forge_count", forge_n)
	var c := _rarity_border_color(rar)
	var ov := Control.new()
	ov.name = "RarityOverlay"
	ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ov.custom_minimum_size = Vector2.ZERO
	card.add_child(ov)
	var rr := ReferenceRect.new()
	rr.name = "RarityBorder"
	rr.editor_only = false
	rr.border_color = c
	rr.border_width = 1
	rr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rr.set_anchors_preset(Control.PRESET_FULL_RECT)
	ov.add_child(rr)
	if forge_n > 0:
		var fb := Label.new()
		fb.name = "ForgeBadge"
		fb.text = "⚒%d" % forge_n
		fb.position = Vector2(8, -4)
		fb.size = Vector2(22, 10)
		fb.add_theme_font_size_override("font_size", 8)
		fb.add_theme_color_override("font_color", Color(1.0, 0.84, 0.24, 1.0))
		fb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ov.add_child(fb)


func _slot_forge_count(path: String, mastery) -> int:
	var ctrl = controller()
	if ctrl == null or ctrl.get("weapon_slots") == null:
		return 0
	var slot: int = int(ctrl.slot_of(path))
	var n := 0
	if slot >= 0:
		n = int(ctrl.weapon_slots.total(slot))
	if mastery != null:
		# _tune_count 累加的是权重增量（每次 +TUNE_STEP），换算回调律次数后与槽位精锻次数相加
		var tune_times: int = int(round(float(mastery._tune_count(path)) / float(maxi(1, int(mastery.TUNE_STEP)))))
		n += tune_times
	return n


func refresh_gear_icons() -> void:
	if weapons_row == null or charms_row == null or skills_row == null:
		return
	# 🔴 每次 _refresh_meta 都会走到这里；无脑重建会让底栏武器/技能图标肉眼可见地「闪」一下。
	# 只有「实际展示内容」真的变了才重建，其余情况直接返回。
	# M2 稳定性修复：签名必须覆盖武器 tooltip 的全部动态来源（熟练进度/铭印/铸式），
	# 否则熟练 R1→R2 这类只改 mastery 的变化会被缓存吞掉，tooltip 停留在旧等级。
	var _st0 = controller().state
	var _mastery = controller().mastery
	var weapon_detail_sig: Array[String] = []
	for path in _st0.selected_loadout:
		weapon_detail_sig.append(String(path) + "::" + _weapon_detail_text(String(path), _mastery)
			+ "::fc=" + str(_slot_forge_count(String(path), _mastery)))
	var _sig := "%s|%s|%s|%s|%s" % [str(_st0.selected_loadout), str(_st0.selected_skills),
		str(_st0.selected_charms), str(controller().growth.perk_ids),
		"~".join(weapon_detail_sig)]
	if _sig == _gear_sig:
		return
	_gear_sig = _sig
	for row in [weapons_row, charms_row, skills_row]:
		for child in row.get_children():
			row.remove_child(child)
			child.queue_free()
	var st = controller().state
	var mastery = controller().mastery
	var idx := 0
	for path in st.selected_loadout:
		var wd = load(path)
		if wd == null:
			continue
		var name_txt: String = String(wd.weapon_name) if "weapon_name" in wd else path.get_file().get_basename()
		var elem: String = String(wd.element) if "element" in wd else ""
		var tip := name_txt
		if elem != "" and elem != "none":
			tip += " · " + ElementCounter.label(elem)
		# 与签名共用同一段文本生成，确保缓存 key 与实际展示不脱节。
		var detail: String = _weapon_detail_text(String(path), mastery)
		if detail != "":
			tip += "\n" + detail
		# 🔴 WeaponData 没有 art / icon_tex 字段（只有 weapon_name 等），
		# 武器图标一律走 WeaponIcons 的 icon_<id>.png；原代码走 emoji 兜底所以永远不是真图。
		var wico: Texture2D = WeaponIcons.icon_for_path(String(path))
		var art: Texture2D = wd.get("art") if wd != null else null
		var icon_tex: Texture2D = wd.get("icon_tex") if wd != null else null
		var card: Control
		if wico != null:
			card = _make_gear_card(wico, Vector2(24, 24), "", name_txt, tip, true)
		elif art != null:
			card = _make_gear_card(art, Vector2(24, 24), "", name_txt, tip, true)
		elif icon_tex != null:
			card = _make_gear_card(icon_tex, Vector2(24, 24), "", name_txt, tip, true)
		else:
			card = _make_gear_card(null, Vector2(24, 24), "🗡️" + element_icon(elem), name_txt, tip, true)
		card.name = "WCard_%d_%s" % [idx, path.get_file().get_basename()]
		_apply_rarity_visual(card, wd, _slot_forge_count(String(path), mastery))
		weapons_row.add_child(card)
		idx += 1

	# 未装备的武器槽也留格（上限 cat_cap("weapon") = 2），否则看不出还有位置
	var weapon_cap: int = controller()._loadout_system.cat_cap("weapon")
	while idx < weapon_cap:
		var blank := _make_gear_card(null, Vector2(16, 16), "", "", "空武器槽（未装备）", true)
		blank.name = "WCard_%d_empty" % idx
		weapons_row.add_child(blank)
		idx += 1

	# 技能：每个技能占一格，未装备的留空槽（上限 cat_cap("skill") = 3）；
	# 技艺（M2-03）只进 tooltip，不占格子。
	var skill_paths: Array = st.selected_skills
	var perk_lines: Array[String] = []
	for pid in controller().growth.perk_ids:
		perk_lines.append("%s · %s" % [controller().growth.perk_name(pid), controller().growth.perk_desc(pid)])
	var perk_tip: String = ("技艺: " + " / ".join(perk_lines)) if not perk_lines.is_empty() else ""
	var skill_cap: int = controller()._loadout_system.cat_cap("skill")
	for si in skill_cap:
		if si < skill_paths.size():
			var sp: String = String(skill_paths[si])
			var sd = load(sp)
			var s_name: String = String(sd.get("buff_name")) if sd != null and sd.get("buff_name") != null else sp.get_file().get_basename()
			var s_desc: String = String(sd.get("description")) if sd != null and sd.get("description") != null else ""
			var s_tip: String = s_name + (" · " + s_desc if s_desc != "" else "")
			# T3 阶段 2（结构批）：六个状态技能撤销归档（改造不归档），但仍因 kind=status
			# 不进轮池；保留装备位，只标注当前不产牌，内容批落地后自动恢复。
			if sd != null and (sd.get("archived") == true \
					or (sd.get("symbol") != null and String(sd.get("symbol").kind) == "status")):
				s_tip += "\n该技能已停用：状态符号已离池，不参与当前转轮"
			if si == 0 and perk_tip != "":
				s_tip += "\n" + perk_tip
			# SkillData 继承 ItemData，自带 icon_tex（48px，与武器同规格）→ 显示 24 = 0.5× 清晰。
			# 之前误取 symbol 的图标（32px 转轮符号图），缩到 24 是 0.75×，所以技能格外糊。
			var s_icon_tex: Texture2D = sd.get("icon_tex") if sd != null else null
			if s_icon_tex == null:
				var sym = sd.get("symbol") if sd != null else null
				s_icon_tex = sym.get("icon_tex") if sym != null else null
			var s_emoji: String = String(sd.get("icon")) if sd != null else ""
			if s_emoji == "":
				s_emoji = "✦"
			var scard := _make_gear_card(s_icon_tex, Vector2(24, 24), s_emoji, s_name, s_tip, true)
			scard.name = "SCard_%d" % si
			skills_row.add_child(scard)
		elif si - skill_paths.size() < controller().growth.perk_ids.size():
			# 技艺（2026-11-17）：习得后没有独立槽位，改为占用技能行的空槽，
			# 否则玩家选完技艺在底栏看不到任何变化。
			var pid: String = String(controller().growth.perk_ids[si - skill_paths.size()])
			var p_name: String = controller().growth.perk_name(pid)
			var p_desc: String = controller().growth.perk_desc(pid)
			var pcard := _make_gear_card(null, Vector2(24, 24), "✦", p_name,
				"技艺 · %s\n%s" % [p_name, p_desc], true)
			pcard.name = "PCard_%d" % si
			pcard.modulate = Color(1.0, 0.93, 0.74, 1.0)   # 淡金色，与技能区分
			skills_row.add_child(pcard)
		else:
			var blank_s := _make_gear_card(null, Vector2(24, 24), "", "", "空技能槽（未装备）" + ("\n" + perk_tip if perk_tip != "" else ""), true)
			blank_s.name = "SCard_%d_empty" % si
			skills_row.add_child(blank_s)

	# 护符：主护符一张卡，其余护符并入 tooltip
	var charm_paths: Array = st.selected_charms
	if charm_paths.is_empty():
		charms_row.add_child(_make_gear_card(null, Vector2(16, 16), "🛡", "无护符", "未装备护符"))
	else:
		# 2026-11-16：护符逐个成卡。原先只显示「主护符+N」一张合并卡，
		# 多护符时玩家分不出个体，也无法在生效时对应高亮。
		# 左栏仅 88px 宽：1 张走常规卡（带名字），2~3 张改紧凑卡（只显示图标、名字进 tooltip）。
		if charm_paths.size() == 1:
			var cd = load(charm_paths[0])
			var c_name: String = String(cd.get("item_name")) if cd != null and cd.get("item_name") != null else charm_paths[0].get_file().get_basename()
			var c_desc: String = String(cd.get("description")) if cd != null and cd.get("description") != null else ""
			var c_tip := c_name + (" · " + c_desc if c_desc != "" else "")
			var c_icon_tex: Texture2D = cd.get("icon_tex") if cd != null else null
			var ccard := _make_gear_card(c_icon_tex, Vector2(16, 16), "", c_name, c_tip, true)
			ccard.name = "CCard"
			ccard.set_meta("charm_path", String(charm_paths[0]))
			charms_row.add_child(ccard)
		else:
			for i in charm_paths.size():
				var cp: String = String(charm_paths[i])
				var cdo = load(cp)
				var nm := String(cdo.get("item_name")) if cdo != null and cdo.get("item_name") != null else cp.get_file().get_basename()
				var ds := String(cdo.get("description")) if cdo != null and cdo.get("description") != null else ""
				var tip := nm + (" · " + ds if ds != "" else "")
				var ctex: Texture2D = cdo.get("icon_tex") if cdo != null else null
				var cc := _make_gear_card(ctex, Vector2(16, 16), "", "", tip, true)
				cc.name = "CCard_%d_%s" % [i, cp.get_file().get_basename()]
				cc.set_meta("charm_path", cp)
				charms_row.add_child(cc)


# 腰带 4 格刷新（C2-3）：方格内「居中图标 + 剩余次数」；名称与详情进 tooltip。
# 空位 / 禁用 / 律法锁（⚖）三种状态仍可辨；格内永远只有短内容，避免撑破 34px 方格。
func refresh_consumable_panel() -> void:
	if consumable_cells.is_empty():
		return
	var can_use = (controller().state.game_state == DuelController.FlowState.PLAYING) and (not controller().state.in_loadout)
	for i in range(consumable_cells.size()):
		var cell = consumable_cells[i]
		var count_label := cell.get_node_or_null("CountLabel") as Label
		if i < controller().state.consumable_slots.size():
			var slot = controller().state.consumable_slots[i]
			var cd: Resource = load(slot["path"])
			var charges: int = int(slot["charges"])
			if cd != null:
				cell.icon = cd.get("icon_tex")
				if cell.icon != null:
					cell.expand_icon = true
					cell.add_theme_constant_override("icon_max_width", 16)
				cell.text = "" if cell.icon != null else String(cd.icon)
				if count_label != null:
					count_label.text = str(charges)
				elif cell.icon == null:
					cell.text = "%s×%d" % [cd.icon, charges]
				else:
					cell.text = "×%d" % charges
				cell.tooltip_text = "%s · %s\n剩 %d 次" % [cd.item_name, ItemTooltip.for_resource(cd), charges]
			else:
				cell.icon = null
				cell.text = "?"
				if count_label != null:
					count_label.text = ""
				cell.tooltip_text = "资源缺失"
			var locked: bool = controller().state.locked_consumable_slot == i
			cell.disabled = not can_use or charges <= 0 or locked
			if locked:
				if count_label != null:
					count_label.text = "⚖%d" % charges
				else:
					cell.text = "⚖%d" % charges
		else:
			cell.icon = null
			cell.text = "—"
			if count_label != null:
				count_label.text = ""
			cell.tooltip_text = "消耗品空位"
			cell.disabled = true


# 4 格子点击：发 consumable_used(uid) 让 controller 走统一扣减+结算路径。
func on_consumable_cell_pressed(cell_index: int) -> void:
	if cell_index < 0 or cell_index >= controller().state.consumable_slots.size():
		return
	var slot: Dictionary = controller().state.consumable_slots[cell_index]
	# 精简剪（2026-11-17）：改带子只能在棋盘/间歇期做，战斗中拒绝且不扣次数
	var d = load(String(slot.get("path", "")))
	if d is ItemData and String(d.effect) == "trim_belt" and not _hud._interroom_on:
		_hud._log("✂ 精简剪：只能在棋盘 / 间歇期使用，战斗中用不了")
		return
	var uid = slot["uid"]
	_hud.consumable_used.emit(uid)