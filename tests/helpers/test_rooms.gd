extends RefCounted

# ============================================================================
# 测试取房接口（迁移台账 2026-12-11 B/C 组）
#
# 背景：节点模式下 duel.ROOMS 是「逐步构建」的——开局只有章节头，确认后才按节点
# 生成房间。线性时代的夹具直接取 ROOMS[i]，release 口径下越界（0 房）。
# 约定：
#   - 测某只怪/某组合的机制 → by_path()/by_name() 直接拿房，再 start_battle()；
#   - 只有真正需要「第 N 间」的 flow 测试才用 scenario()；
#   - 所有接口都不读 duel.ROOMS。
# ============================================================================

const DEFAULT_BATTLE := "res://resources/rooms/a1_brute_none.tres"

# 按 res:// 路径直接 load（最稳；资源不存在返回 null）。
static func by_path(path: String) -> RoomData:
	if path == "" or not ResourceLoader.exists(path):
		return null
	return load(path) as RoomData


# 从 controller.ALL_ROOMS（全量扫描池，与模式无关）按显示名查。
static func by_name(ctrl, room_name: String) -> RoomData:
	if ctrl == null or ctrl.ALL_ROOMS == null:
		return null
	for r in ctrl.ALL_ROOMS:
		if r != null and String(r.name) == room_name:
			return r
	return null


# 按「幕 + 本幕节点序号」返回房：用固定种子把节点状态机走一遍（只读，不碰全局 ROOMS）。
# 说明：节点 9/10 是营地/Boss，用同一 ALL_ROOMS 池的确定性选择兜底。
static func scenario(ctrl, act: int, index: int) -> RoomData:
	var stub = _StubCtrl.new()
	stub.ALL_ROOMS = ctrl.ALL_ROOMS if ctrl != null else []
	stub.shop_run_seed = int(ctrl.shop_run_seed) if ctrl != null else 20261210
	# 复用控制器的真实 RunSetup：宝箱/事件/商店生成依赖奖励池与已拥有内容，
	# 旧 _StubSetup 缺 make_chest_room/_event_pool 等方法，会在 begin_act 时报 SCRIPT ERROR
	# （LOGCHECK 判 BAD）。这里只调用其只读构造方法，随机源由 RunNodes 传入，不消费全局 RNG。
	stub.run_setup = ctrl.run_setup if ctrl != null else null
	var rn = load("res://scripts/systems/run_nodes.gd").new(stub)
	rn.begin_act(act)
	for step in range(1, index):
		var n: Dictionary = rn.current_node()
		if n.is_empty():
			return null
		var kind := String(n.get("kind", ""))
		if kind == "choice":
			var cands: Array = rn.candidates()
			var pick := -1
			for i in cands.size():
				if String((cands[i] as Dictionary).get("kind", "")) == "normal":
					pick = i
					break
			if pick < 0:
				pick = 0 if not cands.is_empty() else -1
			if pick < 0 or rn.choose(pick).is_empty():
				return null
		rn.advance()
	var cur: Dictionary = rn.current_node()
	if cur.is_empty():
		return null
	if String(cur.get("kind", "")) == "choice":
		var cs: Array = rn.candidates()
		var p := -1
		for i in cs.size():
			if String((cs[i] as Dictionary).get("kind", "")) == "normal":
				p = i
				break
		if p < 0:
			p = 0 if not cs.is_empty() else -1
		if p < 0 or rn.choose(p).is_empty():
			return null
	return rn.materialize_node()


# 让 duel 直接进入一个战斗房：不走章节头、不建节点流程，只换「取房方式」。
# 内容类测试在 _confirm_loadout() 之后调用即可；断言内容不变。
static func start_battle(duel, path: String = DEFAULT_BATTLE) -> RoomData:
	var r := by_path(path)
	if r == null or duel == null:
		return null
	enter_room(duel, r)
	return r


# 统一的「进房」口径：收起章节头、清歇态标记，再从 0 号位开战。
# 节点模式下 in_interroom 会残留为 true（章节头/岔路），而 TurnFlow.on_spin_pressed
# 在 in_interroom 时直接 return；夹具自己调 start_room_data 而不清它，就会「按了没反应」。
static func enter_room(duel, r: RoomData, ria_override: int = -1, is_final: bool = false) -> void:
	if duel == null or r == null:
		return
	var ci = duel._chapter_intro
	if ci != null and ci.visible:
		ci.auto_continue("power")
	if duel._chapter_pending_next_idx >= 0:
		duel._chapter_pending_next_idx = -1
	duel.ROOMS.clear()
	duel.ROOMS.append(r)
	duel.in_interroom = false
	duel._refresh_interroom_entry()
	duel.start_room_data(r, 0, ria_override, is_final)

# 全量池里第一只符合条件的房（act<=0 表示不限幕）。
static func first_by(ctrl, act: int, kind: String) -> RoomData:
	if ctrl == null or ctrl.ALL_ROOMS == null:
		return null
	for r in ctrl.ALL_ROOMS:
		if r == null or bool(r.final_boss):
			continue
		if (act <= 0 or int(r.act) == act) and String(r.kind) == kind:
			return r
	return null


# 把 duel 的「当前房」指向某只全量池房（只改取房方式；需要按幕读奖励/计数的老夹具用）。
static func focus_room(duel, act: int, kind: String) -> RoomData:
	var r := first_by(duel, act, kind)
	if r == null:
		return null
	duel.ROOMS.clear()
	duel.ROOMS.append(r)
	duel.room_index = 0
	duel.current_room = r
	duel.current_act = int(r.act)
	return r


# 合成特殊房（宝箱/事件没有独立资源文件），放到 ROOMS[idx]，供 _start_linear_special 读取。
# 前置空位用真实普通房填充，不用 null：线性时代的 ROOMS 不会有空槽，存档点（save_run）会
# 逐房读 kind，null 槽会抛 「Invalid access ... on Nil」（2026-12-11 收口修掉的日志噪声）。
static func special_room(duel, kind: String, params: Dictionary, idx: int = 2) -> RoomData:
	var r := RoomData.new()
	r.name = "测试宝箱" if kind == "chest" else "测试事件"
	r.kind = kind
	r.act = 1
	r.gimmick_params = params
	duel.ROOMS.clear()
	var filler: RoomData = _normal_filler(duel)
	for i in range(idx):
		duel.ROOMS.append(filler)
	duel.ROOMS.append(r)
	return r


# 填充用普通房：优先取全量池的普通战斗房，取不到再合成一间。
static func _normal_filler(ctrl) -> RoomData:
	if ctrl != null and ctrl.ALL_ROOMS != null:
		for r in ctrl.ALL_ROOMS:
			if r != null and String(r.kind) == "normal":
				return r
	var room := RoomData.new()
	room.name = "测试填充房"
	room.kind = "normal"
	room.act = 1
	return room


# flow 类：当前口径是否允许跑「只对旧线性结构成立」的断言。
# release（节点模式）下返回 true = 跳过，且必须打印可检索的可见标记。
static func legacy_only(reason: String) -> bool:
	var notice := legacy_skip_notice(reason)
	print(notice)
	return OS.get_environment("SEEK_DEAD_LEGACY_NODES") != "1"


# 跳过标记的单一构造点：反例②把它改成空串 → 契约套件断言红。
static func legacy_skip_notice(reason: String) -> String:
	var why := reason.strip_edges()
	if why == "":
		why = "未写明原因"
	return "LEGACYONLY|SKIP|" + why


# 真·最终 Boss（勇者的阴影）：节点模式开局 ROOMS 为空，flow 夹具用它替代 ROOMS[-1]。
static func final_boss(ctrl) -> RoomData:
	if ctrl == null or ctrl.ALL_ROOMS == null:
		return null
	for r in ctrl.ALL_ROOMS:
		if r != null and bool(r.final_boss):
			return r
	return null


# 内存哨兵房：宝箱/事件/营地没有独立资源文件，也不在 ALL_ROOMS 里。
# 节点模式 0 房时，flow 夹具用它取「特殊房不产 Draft」这类样本。
static func sentinel(kind: String, act: int = 1) -> RoomData:
	var r := RoomData.new()
	r.name = "测试" + kind
	r.kind = kind
	r.act = act
	return r


class _StubCtrl:
	var ALL_ROOMS: Array = []
	var shop_run_seed := 20261210
	var run_setup = null
