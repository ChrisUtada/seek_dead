class_name ReelSystem
extends RefCounted

# reel_system — 转轮系统（2026-08-09 从 duel_controller 拆分）
#
# 职责：转轮带构建（权重聚合 → 预算分配）、旋转推进（节拍器+加速）、按停锁定、格子落子。
# 状态共享：grid / grid_elem / frozen_cols / pending_jam_reel / pending_lock_reel / pending_chaos
#   仍由 DuelController 持有（敌人意图、结算等多处读写），本系统经 _ctrl 访问；
#   转轮专属状态（带子/游标/锁定）内聚在本类。
# 结果信号：spin_finished —— controller 等待它进入结算。
#
# 落点规则（方案 A）：3 根转轮 = base 的洗牌副本，玩家按停时机决定落点，
# 而非后台加权随机；频率 = 带子上该符号的格子数。
# MISS（2026-08-09 恢复）：装备命中率 <1.0 → 带子聚合 MISS 格（占比随 hit_rate 浮动）；
# MISS 与废铁同语义（kind=trash，不匹配/不结算），视觉显示「MISS」文字，玩家可滚过规避。

signal spin_finished

const MISS_SYMBOL = preload("res://resources/symbols/miss.tres")

# B方案（2026-11-19）：废铁转化（mercy）——废铁落点换取的小额金币补偿。
# 2026-11-28 T3-J2：mercy 只管金币，不改落点、不改判、不处理 MISS 之外的判定；
# 改判（trash_reroll）改为玩家主动、每房一次、只针对敌方注入/Boss 污染的 trash.tres。
# 刻意只给少量收益，不把废铁自动改判为有效符号（否则等于免死金牌、破坏风险曲线）。
const TRASH_TO_GOLD := 2
# 2026-11-12 Step 2：停轮吸附时长取 ReelClock 的区间常量（2026-11-13 重标定为
# 0.16–0.20s 实机回调档；t = 2d/v 折算后被上界截断）；用 preload 而非全局类名，
# 避免 --script / 未打开编辑器的环境读不到 global_script_class_cache。
const _REEL_CLOCK = preload("res://scripts/battle/reel_clock.gd")

# 2026-11-23 转轮音效：Kenney CC0 素材（可商用无需署名）。事件映射见方法内注释。
const SFX_SPIN_START: AudioStream = preload("res://assets/audio/reel/spin_start.ogg")
# 2026-11-23：用户拍板改用 Kenney RPG Audio 的 metalClick（450ms，比 chips 更"金属"）。
# 单文件 + 6 个 player 轮换（最快 83ms/格，450ms 音需 ≥6 个 player 才不叠音），
# 每颗 ±3% 音高抖动制造变化。
const SFX_TICK: AudioStream = preload("res://assets/audio/reel/tick_metal.ogg")
const SFX_TICK_PLAYERS := 6
const SFX_REEL_LAND: AudioStream = preload("res://assets/audio/reel/reel_land.ogg")
const SFX_WIN: AudioStream = preload("res://assets/audio/reel/win.ogg")
const SFX_LOSE: AudioStream = preload("res://assets/audio/reel/lose.ogg")
# 金币图标闪烁：RPG Audio handleCoins（850ms）；逐格间隔 420ms，用 2 player 轮换
const SFX_COIN: AudioStream = preload("res://assets/audio/reel/coin_flash.ogg")
const SFX_COIN_DB := -6.0
# 符号格闪烁：仅攻击符号发声，其余（heal/buff/shield/trash）静默。
# 依据经典 slot 音频预算：高频良性事件交给视觉（图标亮起/飘字）表达，
# 声音只留给有打击感、低频次的攻击 + 金币 + 胜负。避免 10,000 次 spin 下的听觉疲劳。
const SFX_SYM_ATTACK: AudioStream = preload("res://assets/audio/reel/sym_attack.wav")   # Mixkit 1487 Dagger woosh 280ms
const SFX_HEAL: AudioStream = preload("res://assets/audio/reel/sym_heal.wav")          # Mixkit 2830 magic potion 实测 1.50s；可听内容约至 1.45s（血条增长帧播）
const SFX_SYM_DB := -8.0
const SFX_SYM_DB_SOFT := -20.0   # 增益符号：同一素材压低音量，攻击重/增益轻（Feedback scale）
const SFX_START_DB := -6.0
const SFX_TICK_DB := -12.0
const SFX_LAND_DB := -4.0
const SFX_WIN_DB := -3.0
const SFX_LOSE_DB := -4.0

const _SPIN_BASE_WAIT := 1.0 / 9.0     # 巡航每跳间隔（秒）——9 格/秒（Step 3）
const _SPIN_MIN_WAIT := 1.0 / 12.0     # 最快每跳间隔——12 格/秒封顶（Step 3）
const STARTUP_CPS := 5.0               # 起转初速：给首轮观察留出时间，不改变巡航/封顶
const STARTUP_RAMP_SECONDS := 0.32     # 二次速度曲线从初速升至巡航，再进入原有逐拍加速
# G3-5 正式参数（2026-11-20，见 docs/G3-5_带长预算上限契约_2026-11-20.md）：
# 最小带长 30 = 视觉循环下限；不足时整份 unit 平铺补足，符号占比不变（无隐藏全局补偿）。
# _STRIP_MIN_CELLS 与 StripTrimSystem.actual_len() 共用同一公式，保证预览=实际。
const _STRIP_MIN_CELLS := 30
const _GOLD_CELLS := 2                 # 金币符号常驻格数（经济引擎，与装备频率解耦）
const ABSORB_DECEL_CELLS := 1.0        # 名义减速格数 d（t = 2d/v 的分子；重标定后真正参与时长计算）
# 2026-11-12 Step 3：逐列基础停顿（方案 §5）——自动/夺轮停列的基础间隔与递增。
const AUTO_STOP_BASE_WAIT := 0.25      # 第 1 列自动停下的基础停顿（方案 0.22–0.28）
const AUTO_STOP_STEP_WAIT := 0.07      # 后续每列递增（方案 0.06–0.08）
# W3（2026-12-06）：夺轮改为「单列第 2 跳 forced」——保留上面的旧逐列间隔常量仅作历史口径，
# 新逻辑只数目标列自己的跳数（不与其他列耦合）。
const STEAL_FORCED_TICK := 2
# 2026-08-09 传统 slots 频率（拍板）：格子数 = 权重档位（保底 2 = 目押下限），
# rare/epic 符号封顶 2 格（≤ 普通——大奖罕见，推翻旧「稀有度不影响次数」决策）。
# 2026-11-13 Step 2：品质（rarity）不再参与格数/频率。符号占格只由聚合权重与带规则决定；
# 旧的「rare/epic 非伤害符号封顶 2 格」已移除——同一符号在 common 与 epic 物品上格数一致。

var _ctrl                                # DuelController
var _timer: Timer
# —— W1/C4（2026-12-06）：乱权（scramble）原地污染记录 ——
# 旧实现只置 pending_chaos，唯一消费点在 build_strips()（只在进房/元素精华重建时调用），
# 而 finish_spin() 会直接清标志 → 乱权意图实际零效果。这里改为「SPIN 开始时原地污染真实带、
# 回合结束还原」：不重建条带、不消耗 RNG。
const SCRAMBLE_FAMILY_CAP := 2           # 每族最多污染 2 格
const SCRAMBLE_RATIO := 0.25             # 每族约 25% 格
var _scramble_restore: Array = []        # [[reel, idx, sym, elem, src], ...] 还原表
var _scramble_targets: Array = []        # 本回合被污染的资源路径（供日志/HUD）
# 音效播放器：三个 tick 轮换（短音效重播需独立 player，避免叠音），其余各一个
var _sfx_start: AudioStreamPlayer
var _sfx_tick_players: Array[AudioStreamPlayer] = []
var _sfx_land: AudioStreamPlayer
var _sfx_win: AudioStreamPlayer
var _sfx_lose: AudioStreamPlayer
var _sfx_coin_players: Array[AudioStreamPlayer] = []
var _sfx_coin_index := 0
var _sfx_sym_attack: AudioStreamPlayer
var _sfx_sym_soft: AudioStreamPlayer
var _sfx_heal: AudioStreamPlayer
var _sfx_tick_index := 0
# 演出随机用独立 RNG（工程铁律10：绝不碰全局 RNG）
var _sfx_rng := RandomNumberGenerator.new()

var reel_strips: Array = []            # [reel] -> Array[ [SymbolData, element, source_weapon_id] ]
# W14-E1（2026-12-09）：本次 SPIN 的真实落定序列（E0 §2.1）。
# 每条 {col:int, reason:String, eligible:bool}；冻结列占位但 eligible=false。
# begin_spin 清零；自动落定在 begin_spin 按列号追加；手动/夺轮在 _lock_at（吸附完成）追加。
var landed_events: Array[Dictionary] = []
var reel_cursor: Array[int] = []       # [reel] -> 当前带子索引（旋转时递增，取模长度）
var reel_stopped: Array[bool] = []     # [reel] -> 该列是否已停
var _locked_prev_sym: Array = []       # [reel] -> 锁轮保留的上一轮符号
var _locked_prev_elem: Array[String] = []   # [reel] -> 锁轮保留的上一轮有效元素
var _locked_prev_src: Array[String] = []    # [reel] -> 锁轮保留的来源武器
var _spinning := false                 # 旋转进行中（供输入分支判断）
var _spin_ticks := 0                   # 已跳次数（用于加速上限）
var _startup_ticks := 0                # 启动段拍数；巡航后的加速从启动段结束时重新计拍
var _startup_tween: Tween = null       # 逐帧更新启动速度；逻辑拍仍由同一 Timer 推进
var _pending_stops: Dictionary = {}    # P1 输入缓冲：reel -> true（最多等到下一逻辑拍锁定）
# 2026-11-12 Step 2：停轮先记录、再吸附、最后落子。
# reel -> {idx, reason, progress, tween}；吸附中拒绝重复停轮，网格与结算只在完成时更新。
var _absorb: Dictionary = {}
# 2026-12-13 组合 B：废铁改判改为自动使用，不再有转轮弹窗/挂起状态。
# 2026-11-12 Step 3：逐列自动停轮节奏与本次旋转的模型耗时（秒）。
var _auto_stop_index := 0
var _auto_stop_left := AUTO_STOP_BASE_WAIT
var _steal_ticks := 0                  # W3：夺轮目标列已转跳数（第 2 跳 forced）
var _spin_model_seconds := 0.0
var _spin_end_model := 0.0
var _last_spin_seconds := 0.0

var spinning: bool:
	get:
		return _spinning


# 当前旋转节拍（秒/格）：供转轮滚动视觉按同一速度推进（UI 只读）。
func current_spin_wait() -> float:
	if _timer == null:
		return _base_wait()
	return _timer.wait_time


# P1 预设接管速度；未接入时回落到原常量，保证旧探针/单元测试口径不变。
func _base_wait() -> float:
	if _ctrl.readability != null:
		return float(_ctrl.readability.base_wait)
	return _SPIN_BASE_WAIT


func _min_wait() -> float:
	if _ctrl.readability != null:
		return float(_ctrl.readability.min_wait)
	return _SPIN_MIN_WAIT


func _accel() -> float:
	var a: float = 0.0020
	if _ctrl.readability != null:
		a = float(_ctrl.readability.accel)
	# B方案：缓速操控——每拍加速度 ×0.75（0.0051→0.0038 readable 档），
	# 转轮约 2 秒才到顶速而非 1.5 秒，玩家更容易看清符号、更好按停。
	if _ctrl.reel_controls.has("slow_ramp"):
		a *= 0.75
	return a


func _startup_wait(base: float, progress: float) -> float:
	var start_factor: float = clampf(STARTUP_CPS * base, 0.0, 1.0)
	var u: float = clampf(progress, 0.0, 1.0)
	var factor: float = start_factor + (1.0 - start_factor) * u * u
	return base / maxf(factor, 0.001)


func _spin_wait_at(elapsed: float, spin_ticks: int, startup_ticks: int) -> float:
	var base: float = _base_wait()
	var w := 0.0
	if elapsed < STARTUP_RAMP_SECONDS:
		w = _startup_wait(base, elapsed / STARTUP_RAMP_SECONDS)
	else:
		var accel_ticks: int = maxi(0, spin_ticks - startup_ticks)
		# 从容起手 first_slow 阶段 1：首列（首个可转列）未停前冻结加速段累积，稳定保持巡航基准速 _base_wait()
		if _ctrl != null and _ctrl.reel_controls.has("first_slow") and not _first_slow_consumed:
			accel_ticks = 0
		w = maxf(_min_wait(), base - accel_ticks * _accel())
	# 平滑全局速度缩放（统一作用于节拍间隔，不抽帧跳格、不消耗 RNG）
	return w / maxf(active_spin_speed_mult(), 0.25)


func _set_startup_progress(progress: float) -> void:
	if not _spinning or _timer == null:
		return
	var base: float = _base_wait()
	_timer.wait_time = _startup_wait(base, progress) / maxf(active_spin_speed_mult(), 0.25)


func _finish_startup() -> void:
	_startup_tween = null
	if _spinning:
		_timer.wait_time = _spin_wait_at(STARTUP_RAMP_SECONDS, _spin_ticks, _startup_ticks)


func _clear_startup_tween() -> void:
	if _startup_tween != null and _startup_tween.is_valid():
		_startup_tween.kill()
	_startup_tween = null


func _start_startup_tween() -> void:
	_clear_startup_tween()
	_startup_tween = _ctrl.create_tween()
	_startup_tween.tween_method(_set_startup_progress, 0.0, 1.0, STARTUP_RAMP_SECONDS)
	_startup_tween.finished.connect(_finish_startup)


func has_pending_stop(r: int) -> bool:
	return bool(_pending_stops.get(r, false))


# Step 2：该列是否正处于「停轮吸附」中（已记录落点，尚未写格子/结算）。
func is_absorbing(r: int) -> bool:
	return _absorb.has(r)


# 吸附进度 0..1（供 ReelSpinView 只读驱动减速动画）；非吸附返回 -1。
func absorb_progress(r: int) -> float:
	if not _absorb.has(r):
		return -1.0
	return float(_absorb[r].get("progress", 0.0))


# 吸附目标格（请求停轮时记录的落点）。
func absorb_target(r: int) -> int:
	return int(_absorb[r].get("idx", -1)) if _absorb.has(r) else -1


# 一列是否仍占用输入：已停或吸附中都算 busy，避免重复停轮/重复结算。
func is_busy(r: int) -> bool:
	return r >= 0 and r < reel_stopped.size() and (bool(reel_stopped[r]) or is_absorbing(r))


# 上一次完整旋转的模型耗时（节拍累计 + 吸附，秒）。供探针/报告记录，不参与结算。
func last_spin_seconds() -> float:
	return _last_spin_seconds


# 本次旋转已累计的模型时间（秒，不含尚未发生的吸附）。
func spin_model_seconds() -> float:
	return _spin_model_seconds


# 自动停轮节奏（Step 3）：第 n 列的目标间隔 = 基础 + 递增 × n。
func auto_stop_interval(index: int) -> float:
	return AUTO_STOP_BASE_WAIT + AUTO_STOP_STEP_WAIT * maxi(0, index)


func _reset_auto_stop() -> void:
	_auto_stop_index = 0
	_auto_stop_left = AUTO_STOP_BASE_WAIT
	_steal_ticks = 0


func _init(ctrl) -> void:
	_ctrl = ctrl
	_timer = Timer.new()
	_timer.one_shot = false
	_timer.timeout.connect(on_spin_tick)
	_ctrl.add_child(_timer)
	_sfx_rng.randomize()
	_build_sfx()


func _make_sfx_player(stream: AudioStream, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = db
	p.bus = &"Master"
	_ctrl.add_child(p)
	return p


func _build_sfx() -> void:
	_sfx_start = _make_sfx_player(SFX_SPIN_START, SFX_START_DB)
	for i in range(SFX_TICK_PLAYERS):
		_sfx_tick_players.append(_make_sfx_player(SFX_TICK, SFX_TICK_DB))
	_sfx_land = _make_sfx_player(SFX_REEL_LAND, SFX_LAND_DB)
	_sfx_win = _make_sfx_player(SFX_WIN, SFX_WIN_DB)
	_sfx_lose = _make_sfx_player(SFX_LOSE, SFX_LOSE_DB)
	for i in range(2):
		_sfx_coin_players.append(_make_sfx_player(SFX_COIN, SFX_COIN_DB))
	_sfx_sym_attack = _make_sfx_player(SFX_SYM_ATTACK, SFX_SYM_DB)
	_sfx_sym_soft = _make_sfx_player(SFX_SYM_ATTACK, SFX_SYM_DB_SOFT)
	_sfx_heal = _make_sfx_player(SFX_HEAL, SFX_SYM_DB)


func _play_one(p: AudioStreamPlayer) -> void:
	if p != null:
		p.play()



# —— W1/C4：乱权（scramble）原地污染 ——
# 规则（W0 §3）：SPIN 前公开真实带中格数最多的两个**有效攻击符号族**，各约 25% 格子被污染为废铁，
# 每族最多 2 格；只作用于本回合带，回合结束还原；不重建条带、不消耗 RNG。
# 有效族口径：只看 damage/special，排除 MISS / 废铁 / 金币 / 治疗 / 护盾 / 增益（W0「不污染非攻击功能符号」）。
func apply_scramble() -> void:
	restore_scramble()
	if reel_strips.is_empty():
		return
	var fam := {}
	for r in DuelController.REELS:
		if r >= reel_strips.size():
			continue
		var strip: Array = reel_strips[r]
		for i in strip.size():
			var cell = strip[i]
			if cell == null or cell.size() < 1 or cell[0] == null:
				continue
			var sym = cell[0]
			if not (sym is SymbolData):
				continue
			if String(sym.kind) != "damage" and String(sym.kind) != "special":
				continue
			var key := String(sym.resource_path)
			fam[key] = int(fam.get(key, 0)) + 1
	if fam.is_empty():
		return
	# 格数降序、并列按资源路径升序（确定性，无 RNG）
	var paths: Array = fam.keys()
	paths.sort_custom(func(a, b):
		if int(fam[a]) != int(fam[b]):
			return int(fam[a]) > int(fam[b])
		return String(a) < String(b))
	var take: int = mini(2, paths.size())
	_scramble_targets = []
	for pi in take:
		var path: String = String(paths[pi])
		var quota: int = mini(SCRAMBLE_FAMILY_CAP, maxi(1, int(ceil(float(fam[path]) * SCRAMBLE_RATIO))))
		var polluted := 0
		_scramble_targets.append(path)
		# 按「列 0→2、格 0→末」的固定顺序取格，保证同一带每次污染位置一致
		for r in DuelController.REELS:
			if r >= reel_strips.size() or polluted >= quota:
				continue
			var strip2: Array = reel_strips[r]
			for i in strip2.size():
				if polluted >= quota:
					break
				var cell2 = strip2[i]
				if cell2 == null or cell2.size() < 1 or cell2[0] == null:
					continue
				var sym2 = cell2[0]
				if not (sym2 is SymbolData) or String(sym2.resource_path) != path:
					continue
				_scramble_restore.append([r, i, cell2[0], cell2[1] if cell2.size() > 1 else "none",
					String(cell2[2]) if cell2.size() > 2 else ""])
				strip2[i] = [DuelController.TRASH_SYMBOL, "none", ""]
				polluted += 1
			reel_strips[r] = strip2
	if not _scramble_restore.is_empty():
		# W5：乱权真正生效（污染落到真实带）。cast 记在 request_scramble；这里记 applied。
		if _ctrl._telemetry != null:
			_ctrl._telemetry.on_interf_applied("scramble")
		var names: Array = []
		for p in _scramble_targets:
			var sd: SymbolData = load(String(p))
			names.append(sd.name if sd != null else String(p).get_file())
		_ctrl.hud._log("🌀 乱权：污染主符号族「%s」，共 %d 格（本回合有效，回合结束恢复）"
			% ["/".join(names), _scramble_restore.size()])
		# W3：污染目标写进 HUD tooltip（该次 apply 后立即刷新；之后 SPIN 内的刷新保持可见）
		if _ctrl.hud != null:
			_ctrl.hud._refresh_meta()


# 还原 apply_scramble 的污染（回合结束/条带重建前调用）；幂等。
func restore_scramble() -> void:
	if _scramble_restore.is_empty():
		return
	for rec in _scramble_restore:
		var r: int = int(rec[0])
		var i: int = int(rec[1])
		if r < reel_strips.size() and i < (reel_strips[r] as Array).size():
			reel_strips[r][i] = [rec[2], rec[3], rec[4]]
	_scramble_restore = []
	_scramble_targets = []


# 本回合被乱权污染的资源路径（诊断/断言用，只读副本）
func scramble_targets() -> Array:
	return _scramble_targets.duplicate()


# 当前是否处于乱权污染中
func scramble_active() -> bool:
	return not _scramble_restore.is_empty()


# 开始一次旋转：构建转轮带、随机起点、启动节拍器。结果在 spin_finished 后结算。
# 冻结列已在回合一开始（_begin_player_turn）声明——此处仅让冻结列不转、其余正常转。
func begin_spin() -> void:
	_clear_absorbs()
	_triple_tempo_active = _ctrl.reel_controls.has("triple_tempo") and bool(_ctrl.get("triple_tempo_pending"))
	if _ctrl.get("triple_tempo_pending") != null:
		_ctrl.set("triple_tempo_pending", false)
	reel_cursor = []
	reel_stopped = []
	_pending_stops.clear()
	_locked_prev_sym = []
	_locked_prev_elem = []
	_locked_prev_src = []
	# Sprint 2C 口径 A：新 SPIN 只清落定序列，不清尚存护盾的旧 ward_element（免费重转同口径保留）。
	landed_events.clear()
	if int(_ctrl.player_shield) <= 0:
		_ctrl.ward_element = "none"
	_ctrl.invalidate_state()   # HUD 护盾颜色在 SPIN 开始按新预览刷新
	# W3：本轮锁轮列（基础收益有效 / 组合无效）——由 begin_spin 唯一记录，evaluate 读取。
	# 用 clear() 而非赋 []：lock_cols 声明为 Array[int]，赋无类型数组会运行时报错。
	_ctrl.lock_cols.clear()
	for r in DuelController.REELS:
		if r in _ctrl.frozen_cols:
			# 冻结列：本轮不转、不可按停（锁定 spin 前的符号；结算时该格失效，见 _evaluate）
			reel_cursor.append(0)
			reel_stopped.append(true)
			_locked_prev_sym.append(_ctrl.grid[r][0] if _ctrl.grid.size() > r and _ctrl.grid[r].size() > 0 else DuelController.TRASH_SYMBOL)
			_locked_prev_elem.append(_ctrl.grid_elem[r][0] if _ctrl.grid_elem.size() > r and _ctrl.grid_elem[r].size() > 0 else "none")
			_locked_prev_src.append(String(_ctrl.grid_src[r][0]) if _ctrl.grid_src.size() > r and _ctrl.grid_src[r].size() > 0 else "")
			_ctrl.hud.set_reel_enabled(r, false)
			# 冻结列：格失效 → 只占「SPIN 开始自动落定」的顺序位，不提供护盾/不成为守护候选。
			landed_events.append({"col": r, "reason": "frozen", "eligible": false})
			continue
		if r == _ctrl.pending_lock_reel:
			# 2026-08-14 锁轮语义修正（用户拍板）：锁定列本轮不转——转轮开始前即固定显示
			# 上一轮符号（金框标记），玩家直接看到"被锁"，不再有"转了但被替换"的割裂；
			# 锁住的符号【照常参与结算】（与冻结的"失效格"语义区分——锁 = 保留，冻 = 作废）
			reel_cursor.append(0)
			reel_stopped.append(true)
			_locked_prev_sym.append(_ctrl.grid[r][0] if _ctrl.grid.size() > r and _ctrl.grid[r].size() > 0 else DuelController.TRASH_SYMBOL)
			_locked_prev_elem.append(_ctrl.grid_elem[r][0] if _ctrl.grid_elem.size() > r and _ctrl.grid_elem[r].size() > 0 else "none")
			_locked_prev_src.append(String(_ctrl.grid_src[r][0]) if _ctrl.grid_src.size() > r and _ctrl.grid_src[r].size() > 0 else "")
			_ctrl.hud.set_reel_enabled(r, false)
			_ctrl.hud._refresh_cell(r, 0)   # spin 前刷新：金框 + 固定符号立即可见
			_ctrl.lock_cols.append(r)       # W3：该列结算时只走「1 格基础通道」
			# 锁轮列：保留上一符号并照常结算 → 可成为守护候选（顺序位 = SPIN 开始）。
			landed_events.append({"col": r, "reason": "lock", "eligible": true})
			_ctrl.hud._log("🔒 第 %d 列被锁轮：本轮固定不转（符号照常结算）" % (r + 1))
			continue
		var strip_len = reel_strips[r].size() if reel_strips.size() > r and not reel_strips[r].is_empty() else 1
		reel_cursor.append(randi() % strip_len)
		reel_stopped.append(false)
		_locked_prev_sym.append(_ctrl.grid[r][0] if _ctrl.grid.size() > r and _ctrl.grid[r].size() > 0 else DuelController.TRASH_SYMBOL)
		_locked_prev_elem.append(_ctrl.grid_elem[r][0] if _ctrl.grid_elem.size() > r and _ctrl.grid_elem[r].size() > 0 else "none")
		_locked_prev_src.append(String(_ctrl.grid_src[r][0]) if _ctrl.grid_src.size() > r and _ctrl.grid_src[r].size() > 0 else "")
		# 旋转期间允许点击该列以停止
		_ctrl.hud.set_reel_enabled(r, true)
	_spinning = true
	_spin_ticks = 0
	_startup_ticks = 0
	_first_slow_consumed = false
	_reset_auto_stop()
	_spin_model_seconds = 0.0
	_spin_end_model = 0.0
	_last_spin_seconds = 0.0
	_timer.wait_time = _spin_wait_at(0.0, 0, 0)
	_timer.start()
	_play_one(_sfx_start)   # 启动：RPG Audio chop
	_sfx_tick_index = 0
	_start_startup_tween()
	if _ctrl.readability != null:
		_ctrl.readability.begin_spin()
	_ctrl.hud._refresh_p1_previews()
	if _ctrl._telemetry != null:
		_ctrl._telemetry.spin_start()   # M1-06：旋转耗时
	_ctrl.hud._log("转轮旋转中——按【空格】逐列停止，或点击某一列单独停下（不停就一直转）")


# 同族建带（2026-11-13）：符号族汇总权重并决定总格数，再按来源分配每把武器的格子。
# 每条带子 entry = [SymbolData, 有效元素, 来源武器id]；同族可连线，每格按来源结算。
# MISS 仍按各装备权重与命中率聚合，最小带长平铺不改变分源比例。

var _triple_tempo_active: bool = false
var _first_slow_consumed: bool = false


# 平滑全局速度倍率（只读、零 RNG；作用于 _timer.wait_time 间隔，所有列每拍统一走 1 格）。
func active_spin_speed_mult() -> float:
	if _ctrl == null:
		return 1.0
	var mult := 1.0
	# 连捷节拍：下一轮全列平滑放慢 20%（wait / 0.80 = 1.25×）
	if _triple_tempo_active and _ctrl.reel_controls.has("triple_tempo"):
		mult *= 0.80
	# 双同聚神：前两列已停且同非废铁符号、第 3 列仍在转时平滑放慢 35%（wait / 0.65 ≈ 1.54×）
	if _ctrl.reel_controls.has("pair_focus") and _first_two_same_symbol() \
			and reel_stopped.size() >= 3 and not bool(reel_stopped[2]):
		mult *= 0.65
	return mult


# 兼容只读查询：平滑速度语义下全列同速，返回当前全局平滑速度倍率（不再驱动单列抽帧）。
func reel_speed_multiplier(_r: int) -> float:
	return active_spin_speed_mult()


func _first_two_same_symbol() -> bool:
	if reel_stopped.size() < 2 or not (bool(reel_stopped[0]) and bool(reel_stopped[1])):
		return false
	if _ctrl.grid.size() < 2 or _ctrl.grid[0].is_empty() or _ctrl.grid[1].is_empty():
		return false
	var s0 = _ctrl.grid[0][0]
	var s1 = _ctrl.grid[1][0]
	if s0 == null or s1 == null or String(s0.kind) == "trash" or String(s1.kind) == "trash":
		return false
	return s0.resource_path == s1.resource_path


func shield_weight_bonus(sym) -> float:
	if sym == null or String(sym.kind) != "shield":
		return 0.0
	if not _ctrl.reel_controls.has("heavy_ward"):
		return 0.0
	var itype := String(_ctrl.enemy_intent.get("type", ""))
	if itype == "heavy" or itype == "double":
		return 2.0
	return 0.0


func build_strips() -> void:
	restore_scramble()   # W1/C4：重建条带前先还原，避免污染被固化进新带
	reel_strips = []
	if _ctrl.pool_items.is_empty():
		for r in DuelController.REELS:
			reel_strips.append([[DuelController.TRASH_SYMBOL, "none", ""]])
		return
	# 符号族负责总格数与同族连线；来源武器负责该格的图标和实际数值。
	var agg := {}
	var miss_w := 0.0
	for it in _ctrl.pool_items:
		var syms: Array = it["syms"]
		if syms.is_empty():
			continue
		var it_total_w := 0.0
		for s in syms:
			var w = max(0.0, s[1] + _ctrl.combat.agg_symbol_weight_mod(s[0]) + _ctrl._synergy_system.weight_mod(s[0]) + shield_weight_bonus(s[0]))
			if w <= 0.0:
				continue
			it_total_w += w
			var key: String = s[0].resource_path + "|" + s[2]
			if not agg.has(key):
				agg[key] = {"sym": s[0], "elem": s[2], "w": 0.0,
					"src": "", "src_power": -1.0, "src_weights": {}}
			agg[key]["w"] += w
			var src_id: String = String(s[3]) if s.size() > 3 else ""
			var src_pw: float = float(s[4]) if s.size() > 4 else 0.0
			if src_id != "":
				agg[key]["src_weights"][src_id] = float(agg[key]["src_weights"].get(src_id, 0.0)) + w
			if src_id != "" and src_pw > float(agg[key]["src_power"]):
				agg[key]["src"] = src_id
				agg[key]["src_power"] = src_pw
		var hit: float = clamp(it.get("hit", 1.0), 0.0, 1.0)
		if hit < 1.0:
			miss_w += it_total_w * (1.0 - hit)
	var wsum: float = 0.0
	for k in agg:
		wsum += agg[k]["w"]
	var base := []
	var total_cells := 0
	if wsum > 0.0:
		for k in agg:
			var cnt: int = cells_for(agg[k]["w"])
			cnt = _apply_trim(String(k), cnt)
			var allocation: Dictionary = allocate_source_cells(agg[k]["src_weights"], cnt)
			if allocation.is_empty():
				for _c in cnt:
					base.append([agg[k]["sym"], agg[k]["elem"], ""])
			else:
				for src_id in allocation:
					for _c in int(allocation[src_id]):
						base.append([agg[k]["sym"], agg[k]["elem"], String(src_id)])
			total_cells += cnt
	if miss_w > 0.0:
		var miss_cells: int = maxi(1, roundi(float(total_cells) * miss_w / maxf(0.001, wsum)))
		for _c in miss_cells:
			base.append([MISS_SYMBOL, "none", ""])
	for _c in _GOLD_CELLS:
		base.append([DuelController.GOLD_SYMBOL, "none", ""])
	if _ctrl.pending_chaos:
		var extra: int = roundi(float(base.size()) * 0.20)
		for _c in extra:
			base.append([DuelController.TRASH_SYMBOL, "none", ""])
	for _i in _ctrl.boss_trash:
		base.append([DuelController.TRASH_SYMBOL, "none", ""])
	if base.size() < _STRIP_MIN_CELLS:
		var unit = base.duplicate(true)
		while base.size() < _STRIP_MIN_CELLS:
			base.append_array(unit.duplicate(true))
	for r in DuelController.REELS:
		var copy = base.duplicate(true)
		for i in range(copy.size() - 1, 0, -1):
			var j = randi() % (i + 1)
			var tmp = copy[i]
			copy[i] = copy[j]
			copy[j] = tmp
		reel_strips.append(copy)


# 在符号族总格数内按权重分配来源。每个来源先保 1 格，其余用最大余数法分配；
# 不新增 RNG，装备顺序决定同权重余数的归属。
static func allocate_source_cells(weights: Dictionary, total: int) -> Dictionary:
	var out := {}
	if total <= 0 or weights.is_empty():
		return out
	var keys: Array = weights.keys()
	if keys.size() == 1:
		out[keys[0]] = total
		return out
	for i in mini(total, keys.size()):
		out[keys[i]] = 1
	if total <= keys.size():
		return out
	var remaining: int = total - keys.size()
	var weight_sum := 0.0
	for k in keys:
		weight_sum += float(weights[k])
	if weight_sum <= 0.0:
		return out
	var fractions := {}
	var allocated := 0
	for k in keys:
		var exact: float = float(remaining) * float(weights[k]) / weight_sum
		var add: int = floori(exact)
		out[k] = int(out.get(k, 0)) + add
		fractions[k] = exact - add
		allocated += add
	remaining -= allocated
	while remaining > 0:
		var best = keys[0]
		for k in keys:
			if float(fractions[k]) > float(fractions[best]) + 0.0001:
				best = k
		out[best] = int(out.get(best, 0)) + 1
		fractions[best] = 0.0
		remaining -= 1
	return out


# 单条 (符号|有效元素) 聚合项的格子数（G3-2 真实格数模型，2026-11-20）。
# 整数权重直接 = 格数，不再经过 2/3/4 档位——档位模型下连续灌注很快触顶
# （见 docs/G3-1_一格一权重原型对照结论：治疗 w=1 灌注 [2,3,3,4,4,4...] 第1次后停滞）。
# 下限 1 防死带（G3-4 核心保护）；上限 MAX_SYMBOL_CELLS=8 是 G3-5 正式定值——
# G3-1 原型证实整数模型下 w=1→8 每次灌注都有真实格数变化，8 格足以支撑整局改造。
# 与灌注预算 SYMBOL_WEIGHT_MAX=6（增量上限，最多2次×3）是两个不同口径：
# 前者是"单符号最终格数天花板"，后者是"本局可灌注的权重增量预算"，不可混用。
# build_strips、灌注预览、减带预览与 ReelPreview 共用此口径，避免「卡片说 +N 格、实际带子不变」。
const MAX_SYMBOL_CELLS := 8


static func cells_for(w: float) -> int:
	return clampi(int(round(maxf(0.0, w))), 1, MAX_SYMBOL_CELLS)


# 节拍器回调：推进仍在旋转的转轮并逐步加速。没有自动停止——只有玩家按停才会锁定。
func on_spin_tick() -> void:
	if not _spinning:
		return
	_spin_ticks += 1
	# 每格推进：Casino chips 短齿感，三音随机轮换 + ±3% 音高抖动（独立 RNG，铁律10）
	if not _sfx_tick_players.is_empty():
		var p: AudioStreamPlayer = _sfx_tick_players[_sfx_tick_index % _sfx_tick_players.size()]
		_sfx_tick_index += 1
		p.pitch_scale = 1.0 + _sfx_rng.randf_range(-0.03, 0.03)
		p.play()
	# 模型耗时：本拍间隔 = 上一拍设置的 wait_time（冻结/吸附时也计入真实等待）。
	if _spin_model_seconds < STARTUP_RAMP_SECONDS:
		_startup_ticks += 1
	_spin_model_seconds += current_spin_wait()
	var any_active := false
	for r in DuelController.REELS:
		if reel_stopped[r]:
			continue
		any_active = true
		if is_absorbing(r):
			continue   # 停轮吸附中：结果已记录，不再推进/改写该列
		var strip_len = reel_strips[r].size() if reel_strips.size() > r and not reel_strips[r].is_empty() else 1
		# 平滑减速时代：每一拍所有活跃列严格统一前进 1 格，视觉跳格/滴答音/输入缓冲 100% 同步，零卡拍
		reel_cursor[r] = (reel_cursor[r] + 1) % strip_len
		write_reel_cell(r)
	if not any_active:
		finish_spin()
		return
	# P1 输入缓冲：上一拍按停时视觉中心还在「下一格」，本拍已到达——现在提交停轮吸附。
	for r in _pending_stops.keys():
		if reel_stopped[r] or is_absorbing(r):
			_pending_stops.erase(r)
			continue
		_pending_stops.erase(r)
		var strip_len2: int = reel_strips[r].size() if reel_strips.size() > r and not reel_strips[r].is_empty() else 1
		_begin_absorb(r, int(reel_cursor[r]) % strip_len2, "player")
	if not _spinning:
		return   # 缓冲落子可能刚好停完最后一列，finish_spin 已接管
	_ctrl.hud._refresh_p1_previews()
	# 敌人夺轮（W3 = steal）：只锁宣告期定下的那一列，转到第 2 跳 forced；
	# 其余两列完全由玩家控制。玩家先按停该列 = 已消费，自动停不再触发。
	# 消费即清 pending_steal_reel；未被消费的由 enemy_system.take_turn 回合末统一清。
	if int(_ctrl.pending_steal_reel) >= 0:
		var sc: int = int(_ctrl.pending_steal_reel)
		if sc >= DuelController.REELS or reel_stopped[sc] or is_absorbing(sc):
			_ctrl.pending_steal_reel = -1
			_ctrl.pending_auto_stop = false
		else:
			_steal_ticks += 1
			if _steal_ticks >= STEAL_FORCED_TICK:
				_ctrl.hud._log("⏹ 夺轮：第 %d 列转满 %d 跳，自动停止（其余两列仍可控）" % [sc + 1, STEAL_FORCED_TICK])
				lock_reel(sc, false, "forced")
				_ctrl.pending_steal_reel = -1
				_ctrl.pending_auto_stop = false
	_timer.wait_time = _spin_wait_at(_spin_model_seconds, _spin_ticks, _startup_ticks)


func _set_grid_src(r: int, row: int, source_id: String) -> void:
	while _ctrl.grid_src.size() <= r:
		_ctrl.grid_src.append([])
	while _ctrl.grid_src[r].size() <= row:
		_ctrl.grid_src[r].append("")
	_ctrl.grid_src[r][row] = source_id


# 把当前带子位置的符号写入展示格（旋转中每跳调用，复用既有 _refresh_cell）。
func write_reel_cell(r: int) -> void:
	var strip = reel_strips[r] if reel_strips.size() > r else null
	if strip == null or strip.is_empty():
		_ctrl.grid[r][0] = DuelController.TRASH_SYMBOL
		_ctrl.grid_elem[r][0] = "none"
		_set_grid_src(r, 0, "")
	else:
		var idx = reel_cursor[r] % strip.size()
		_ctrl.grid[r][0] = strip[idx][0]
		_ctrl.grid_elem[r][0] = strip[idx][1]
		_set_grid_src(r, 0, String(strip[idx][2]) if strip[idx].size() > 2 else "")
	_ctrl.hud._refresh_cell(r, 0)


# 当前带子位置的下一格符号（只读，供 HUD 预览/遥测使用）。无带子返回 null。
func next_symbol(r: int) -> SymbolData:
	var arr := next_symbols(r, 1)
	return arr[0] if not arr.is_empty() else null


# P1 预览：从 base_index 之后取 count 个符号（不含 base_index 本身）。
# base_index < 0 时用逻辑游标；旋转中 HUD 传视觉中心索引，保证「看到的下一格」就是真的下一格。
func next_symbols(r: int, count: int, base_index: int = -1) -> Array:
	var strip = reel_strips[r] if reel_strips.size() > r else null
	if strip == null or strip.is_empty() or count <= 0:
		return []
	var n: int = strip.size()
	var base: int = base_index if base_index >= 0 else int(reel_cursor[r])
	var out: Array = []
	for i in range(1, count + 1):
		out.append(strip[(base + i) % n][0])
	return out


# 锁定某列：默认取视觉中心（P1），并在需要时进入最多一拍的输入缓冲。
# use_visual=false 用于敌人自动停等非玩家目押路径；reason 只影响遥测与 HUD 反馈。
func lock_reel(r: int, use_visual: bool = true, reason: String = "player") -> void:
	if r < 0 or r >= DuelController.REELS or reel_stopped[r] or is_absorbing(r):
		return
	# 2026-11-12 Step 1：缠绕——本回合只能按指定方向逐列停止。
	# 只约束玩家手动按停；自动停轮（reason="forced"）不受限，避免与夺轮/冻结叠加时软锁。
	if reason == "player" and _ctrl.debuffs != null and _ctrl.debuffs.entangle_active():
		var need: int = _ctrl.debuffs.entangle_next(self)
		if need >= 0 and r != need:
			var dir_txt: String = "从左往右" if _ctrl.debuffs.entangle_order() == "ltr" else "从右往左"
			_ctrl.hud._log("🪢 缠绕：本回合需%s逐列停止（下一列：第 %d 列）" % [dir_txt, need + 1])
			return
	# 注废/锁轮列的结果是机制决定的，不进入视觉解析或输入缓冲。
	if r == _ctrl.pending_jam_reel or r == _ctrl.pending_lock_reel:
		# 2026-12-13：注废列同样自动改判（本房 1 次），不再暂停等二选一。
		if r == _ctrl.pending_jam_reel \
				and _try_auto_trash_reroll(r, _jam_landing_index(r, use_visual), reason, true):
			return
		_lock_at(r, 0, reason)
		return
	var strip = reel_strips[r] if reel_strips.size() > r else null
	var idx := 0
	if strip != null and not strip.is_empty():
		var n: int = strip.size()
		var cur: int = int(reel_cursor[r]) % n
		idx = cur
		if reason == "player" and use_visual and _ctrl.readability != null:
			var vi: int = _ctrl.hud.visual_center_index(r)
			if vi >= 0:
				vi %= n
				if vi == cur:
					idx = vi
				elif vi == (cur + 1) % n and _ctrl.readability.buffer_enabled:
					# 视觉中心已到下一格、逻辑尚未推进：等一拍（最多一拍）。
					if not has_pending_stop(r):
						_pending_stops[r] = true
						_ctrl.readability.on_buffer_queued()
						_ctrl.hud._log("⏳ 第 %d 列进入输入缓冲：下一拍锁定视觉中心符号" % (r + 1))
						return
			# B方案（2026-11-19）：宽判窗口已移除（改缓速操控），视觉落点对齐只由 preset 的 visual_stop 控制。
			if _ctrl.readability.visual_stop:
				var delta: int = absi(vi - cur)
				delta = mini(delta, n - delta)   # 环形距离
				if delta <= 1:
					idx = vi
		# 2026-11-17 命中确定性三技艺：只改玩家按停的落点，不动伤害与速度。
		if reason == "player" and strip != null and not strip.is_empty() and _ctrl.readability != null:
			# 废铁处理（两张独立操控卡，各有频率上限）：
			# ① 废铁改判（trash_reroll）：仅敌方 trash.tres；本房首次符合即自动使用。
			# ② 废铁转化（mercy）：只把无效格换 +2 金，不改落点、不参与改判。
			var sym_now = strip[idx][0] if strip[idx] is Array else strip[idx]
			if sym_now != null and String(sym_now.kind) == "trash":
				if _is_enemy_trash(sym_now) and _ctrl.readability.trash_reroll_ready():
					if _try_auto_trash_reroll(r, idx, reason, false):
						return
				if _ctrl.readability.mercy_ready() and _mercy_source_allowed(sym_now):
					_apply_trash_mercy(r, sym_now)
	_begin_absorb(r, idx, reason)


# T1.9 第三档来源过滤（默认 mercy_enemy_jam_enabled=false → 恒 true，生产行为不变）。
# 开启后：只放行敌人注入废铁(trash.tres)，精度未命中(miss.tres)不触发该档。
# 判据用 resource_path（资源对象在建带/落点链保真，见 t19 身份探针），不依赖对象引用相等。
# T3-J2 起 mercy 只负责 +2 金；是否可改判由 _is_enemy_trash 单独判定，两者不共用。
func _mercy_source_allowed(sym) -> bool:
	if _ctrl == null or _ctrl.readability == null:
		return false
	if not _ctrl.readability.mercy_enemy_jam_enabled:
		return true   # 正式默认：所有无效格一视同仁
	if sym == null:
		return false
	return String(sym.resource_path) != String(MISS_SYMBOL.resource_path)


# T3-J2：只有敌方注入/Boss 污染的 trash.tres 可改判；精度 miss.tres 永不进入。
# 用精确资源路径，避免把同为 kind=trash 的 MISS 混进来。
func _is_enemy_trash(sym) -> bool:
	if sym == null or not (sym is Resource):
		return false
	return String(sym.resource_path) == String(DuelController.TRASH_SYMBOL.resource_path)


# 从 idx 向两侧找最近的非废铁格（含 idx 自身之外的相邻格）；同距离固定先左后右。
# 全废铁返回 -1。T3-J2：不新增随机，也不允许玩家从整条带任选。
func _nearest_non_trash(strip: Array, idx: int) -> int:
	var n: int = strip.size()
	if n <= 0:
		return -1
	for d in range(1, n):
		for off in [-d, d]:
			var i: int = (idx + off + n) % n
			var sym = strip[i][0] if strip[i] is Array else strip[i]
			if sym != null and sym is Resource and String(sym.kind) != "trash":
				return i
	return -1


# T3-J2：注废列的落点基准。优先视觉中心，其次逻辑游标；用于取环形带最近有效符号。
func _jam_landing_index(r: int, use_visual: bool) -> int:
	var strip = reel_strips[r] if reel_strips.size() > r else null
	if strip == null or strip.is_empty():
		return 0
	var n: int = strip.size()
	if use_visual and _ctrl.hud != null and _ctrl.hud.has_method("visual_center_index"):
		var vi: int = _ctrl.hud.visual_center_index(r)
		if vi >= 0:
			return vi % n
	var cur: int = int(reel_cursor[r]) if reel_cursor.size() > r else 0
	return cur % n


# 2026-12-13 组合 B：废铁改判自动使用。条件满足时消耗本房 1 次，落到环形带最近有效符号；
# 返回 true 表示已处理（调用方必须直接 return，不得继续吸附/落子）。
# false = 接受原废铁：全带无有效符号、次数已用、或非敌方废铁（精度 MISS 永不触发）。
func _try_auto_trash_reroll(r: int, idx: int, reason: String, jam: bool) -> bool:
	if _ctrl.readability == null or not _ctrl.readability.trash_reroll_ready():
		return false
	var strip = reel_strips[r] if reel_strips.size() > r else null
	if strip == null or strip.is_empty() or idx < 0 or idx >= strip.size():
		return false
	if not jam:
		var sym = strip[idx][0] if strip[idx] is Array else strip[idx]
		if not _is_enemy_trash(sym):
			return false
	var good: int = _nearest_non_trash(strip, idx)
	if good < 0:
		return false   # 全带无有效符号：不改判、不消耗
	_ctrl.readability.consume_trash_reroll()
	if _ctrl.hud != null:
		_ctrl.hud._log("🔁 废铁改判（自动）：第 %d 列 → 环形带最近有效符号（本房已用）" % (r + 1))
	if jam:
		_ctrl.pending_jam_reel = -1
		_lock_at(r, good, "player")
	else:
		_begin_absorb(r, good, reason)
	return true


func _apply_trash_mercy(r: int, sym) -> void:
	if _ctrl.readability == null or not _ctrl.readability.mercy_ready():
		return
	if not _mercy_source_allowed(sym):
		return
	_ctrl.gold += TRASH_TO_GOLD
	_ctrl.readability.consume_mercy()
	if _ctrl.hud != null:
		var src_name := String(sym.name) if sym != null else "无效格"
		_ctrl.hud._log("♻️ 废铁转化：第 %d 列%s（无效格） → +%d 金（不抵消空转）" % [r + 1, src_name, TRASH_TO_GOLD])


# Step 2：停轮请求先记录，不立即写格子；0.16–0.20s 减速吸附结束才落子并进入结算
# （2026-11-13 按 19→30px 槽距与 9.0→5.7 格/秒重标定，见 ReelClock 常量注释）。
# 吸附是本列「请求之后唯一允许的动作」：期间拒绝重复停轮，位置不再由节拍器推进。
func _begin_absorb(r: int, idx: int, reason: String) -> void:
	if r < 0 or r >= DuelController.REELS or reel_stopped[r] or is_absorbing(r):
		return
	var strip = reel_strips[r] if reel_strips.size() > r else null
	if strip == null or strip.is_empty():
		_lock_at(r, 0, reason)   # 无带子：保持旧行为（直接落废铁）
		return
	idx = int(idx) % strip.size()
	_pending_stops.erase(r)
	var secs: float = _absorb_seconds()
	_spin_end_model = maxf(_spin_end_model, _spin_model_seconds + secs)
	var tween: Tween = _ctrl.create_tween()
	_absorb[r] = {"idx": idx, "reason": reason, "progress": 0.0, "tween": tween}
	_ctrl.hud.set_reel_enabled(r, false)   # 吸附中拒绝点击/空格重复停列
	tween.tween_method(_set_absorb_progress.bind(r), 0.0, 1.0, secs)
	tween.finished.connect(_complete_absorb.bind(r))


# 吸附时长：t = 2d/v（d = 名义减速格数，v = 当前节拍折算的格/秒），收敛到
# 实机回调档 0.16–0.20s；用户两次反馈慢，优先响应速度，接受巡航段约 1.75× 的
# 轻微前窜。因 2d/v 恒 ≥0.263s，当前实际时长恒等于上界 0.20s（与速度脱钩）。
# 落点仍是按停时的视觉中心，不受时长影响。
func _absorb_seconds() -> float:
	var speed: float = 1.0 / maxf(current_spin_wait(), 0.001)
	return clampf(2.0 * ABSORB_DECEL_CELLS / maxf(speed, 0.001),
		_REEL_CLOCK.MIN_STOP_SECONDS, _REEL_CLOCK.MAX_STOP_SECONDS)


func _set_absorb_progress(p: float, r: int) -> void:
	if _absorb.has(r):
		_absorb[r]["progress"] = clampf(p, 0.0, 1.0)


# 吸附完成：此时才写入格子符号、收尾并检查是否所有列都停完。
func _complete_absorb(r: int) -> void:
	if not _absorb.has(r):
		return
	var rec: Dictionary = _absorb[r]
	_absorb.erase(r)
	_lock_at(r, int(rec.get("idx", 0)), String(rec.get("reason", "player")))


# 中断吸附（新回合/房间重置）：只清理状态，不落子。
func _clear_absorbs() -> void:
	for r in _absorb.keys():
		var tw = _absorb[r].get("tween")
		if tw != null and is_instance_valid(tw):
			tw.kill()
	_absorb.clear()


# 真正落子并收尾（不经过视觉解析；吸附完成才走这里）。
func _lock_at(r: int, idx: int, reason: String) -> void:
	if r < 0 or r >= DuelController.REELS or reel_stopped[r]:
		return
	_play_one(_sfx_land)   # 列落定：RPG Audio metalLatch
	_pending_stops.erase(r)
	var sym = DuelController.TRASH_SYMBOL
	if r == _ctrl.pending_jam_reel:
		_ctrl.grid[r][0] = DuelController.TRASH_SYMBOL
		_ctrl.grid_elem[r][0] = "none"
		_set_grid_src(r, 0, "")
		_ctrl.pending_jam_reel = -1
		sym = DuelController.TRASH_SYMBOL
		reason = "jam"
		_ctrl.hud._log("⚠ 干扰列作废：第 %d 列被废铁占据（红框列，按停即废）" % (r + 1))   # 2026-08-14 UX：替换即时提示
		# T1.9 第三档（默认关闭）：仅当试验开关开启时，敌人注废 jam 落点才纳入 mercy 补偿。
		# 不改落点、不改伤害、不额外消耗 RNG；次数由 mercy_ready/consume_mercy 统一约束，
		# 与 trash_reroll 各自独立（jam 走早退路径，本就不进 trash_reroll 判定，互不绕过）。
		if _ctrl.readability != null and _ctrl.readability.mercy_enemy_jam_enabled and _ctrl.readability.mercy_ready():
			_ctrl.gold += TRASH_TO_GOLD
			_ctrl.readability.consume_mercy()
			if _ctrl.hud != null:
				_ctrl.hud._log("♻️ 废铁转化（敌人注废·试验档）：第 %d 列 → +%d 金（不抵消空转）" % [r + 1, TRASH_TO_GOLD])
	elif r == _ctrl.pending_lock_reel:
		_ctrl.grid[r][0] = _locked_prev_sym[r]
		_ctrl.grid_elem[r][0] = _locked_prev_elem[r]
		_set_grid_src(r, 0, _locked_prev_src[r])
		_ctrl.pending_lock_reel = -1
		sym = _locked_prev_sym[r]
		reason = "lock"
		_ctrl.hud._log("🔒 锁轮列：第 %d 列保留旋转前符号（金框列）" % (r + 1))
	else:
		var strip = reel_strips[r]
		if strip != null and not strip.is_empty():
			idx = int(idx) % strip.size()
			_ctrl.grid[r][0] = strip[idx][0]
			_ctrl.grid_elem[r][0] = strip[idx][1]
			_set_grid_src(r, 0, String(strip[idx][2]) if strip[idx].size() > 2 else "")
			sym = strip[idx][0]
		else:
			_ctrl.grid[r][0] = DuelController.TRASH_SYMBOL
			_ctrl.grid_elem[r][0] = "none"
			_set_grid_src(r, 0, "")
	reel_stopped[r] = true
	# 从容起手 first_slow 阶段 2：本轮首次停下可转列（非开局自动锁/冻列）→ 重置其余列加速起算点
	if _ctrl.reel_controls.has("first_slow") and not _first_slow_consumed and reason != "lock":
		_first_slow_consumed = true
		_startup_ticks = _spin_ticks
	if _ctrl.reel_controls.has("scrap_guard") and (sym == null or String(sym.kind) == "trash"):
		_ctrl.player_shield = int(_ctrl.player_shield) + 3
		if _ctrl.hud != null:
			_ctrl.hud._log("🛡 废铁化盾：废铁/失手格落定，护盾 +3（当前 %d）" % int(_ctrl.player_shield))
	# W14-E1：真实落定（吸附完成）才进入本次序列；点击/排队不算。
	# 注废列落成废铁 → 非候选；锁轮列保留符号 → 可候选（冻结列不会走到这里）。
	landed_events.append({"col": r, "reason": reason, "eligible": reason != "jam"})
	# Sprint 2C：每列真实落定完成（吸附完成后才走到这里）立即只读刷新护盾条颜色预览。
	if _ctrl.hud != null and _ctrl.hud.has_method("_refresh_ward_shield"):
		_ctrl.hud._refresh_ward_shield()
	# W5：干扰真正生效（注废/锁轮落点被替换、夺轮被强制停）——只统计机制接管的那一列。
	if _ctrl._telemetry != null:
		match reason:
			"jam": _ctrl._telemetry.on_interf_applied("jam")
			"lock": _ctrl._telemetry.on_interf_applied("lock")
			"forced": _ctrl._telemetry.on_interf_applied("steal")
	_ctrl.hud._refresh_cell(r, 0)
	_ctrl.hud.set_reel_enabled(r, false)
	if _ctrl.readability != null:
		_ctrl.readability.on_stop(r, sym, reason)
	_ctrl.hud._refresh_p1_previews()
	var all := true
	for rr in DuelController.REELS:
		if not reel_stopped[rr]:
			all = false
			break
	if all:
		finish_spin()
	elif _spinning and _timer != null:
		# 仍有列在旋转：pair_focus / first_slow 的平滑减速当帧立即刷新节拍间隔
		_timer.wait_time = _spin_wait_at(_spin_model_seconds, _spin_ticks, _startup_ticks)


# Sprint 2C 口径 A：扫描 landed_events 真实落定顺序中全部 eligible==true 且 kind=="shield" 的符号，
# 取最后一个落定盾符号的自身 sym.element（白盾 element=="none" 也作为有效落定，返回 "none" 供洗白）。
# 返回 "" 表示本轮尚未落定任何有效盾符号（供 _update_ward_element 区分「保留旧守护」与「白盾洗回 none」）。
func last_landed_shield_element() -> String:
	var elem_found := ""
	var any_shield := false
	for ev in landed_events:
		if not bool(ev.get("eligible", false)):
			continue
		var col: int = int(ev.get("col", -1))
		if col < 0 or col >= _ctrl.grid.size():
			continue
		var reel: Array = _ctrl.grid[col]
		if reel.size() <= 0 or reel[0] == null or not (reel[0] is Resource):
			continue
		var sym = reel[0]
		if String(sym.kind) != "shield":
			continue
		any_shield = true
		var e := String(sym.element)
		elem_found = e if (e != "none" and ElementCounter.is_valid_element(e)) else "none"
	return elem_found if any_shield else ""


# 兼容查询：本轮最后一个落定盾的元素（白盾或无落定均回 "none"，不区分无落定哨兵）。
func compute_ward_element() -> String:
	var e := last_landed_shield_element()
	return e if e != "" else "none"


# 停止下一列（空格）：依次锁定尚未停下的列，时机由玩家掌握。
# 输入缓冲中的列不会重复入队；敌人 auto_stop 传 use_visual=false / reason="forced"。
func stop_next_reel(use_visual: bool = true, reason: String = "player") -> void:
	# 2026-11-12 Step 3：缠绕时「下一列」必须按指定方向——否则空格键会反复点被拒绝的列导致软锁。
	# 自动停轮（forced）不受此约束，仍按普通顺序。
	if reason == "player" and _ctrl.debuffs != null and _ctrl.debuffs.entangle_active():
		var need: int = _ctrl.debuffs.entangle_next(self)
		if need >= 0 and not reel_stopped[need] and not is_absorbing(need) and not has_pending_stop(need):
			lock_reel(need, use_visual, reason)
			return
	for r in DuelController.REELS:
		if not reel_stopped[r] and not is_absorbing(r) and not has_pending_stop(r):
			lock_reel(r, use_visual, reason)
			return


# 全部转轮停下：停止节拍器、复位交互态、发信号让结算继续。
func finish_spin() -> void:
	if not _spinning:
		return
	_last_spin_seconds = maxf(_spin_model_seconds, _spin_end_model)
	_spinning = false
	_clear_startup_tween()
	_clear_absorbs()   # 防御性清理：所有列都已停，不应再有吸附中的记录
	_timer.stop()
	_pending_stops.clear()
	if _ctrl._telemetry != null:
		_ctrl._telemetry.spin_end()
	for r in DuelController.REELS:
		_ctrl.hud.set_reel_enabled(r, false)
	# W3（2026-12-06）：乱权污染不在 SPIN 结束还原——持续到下一回合玩家回合开始
	# （turn_flow.begin_player_turn 调用 restore_scramble），免费重转同样受污染。
	_ctrl.pending_jam_reel = -1
	_ctrl.pending_lock_reel = -1
	# scramble/steal 的 pending 由 enemy_system.take_turn 统一清（clear_interference_pending）；
	# 此处不再清 pending_chaos/pending_auto_stop，否则免费重转与下一回合预告会丢失干扰。
	if _ctrl.readability != null:
		_ctrl.readability.finish_spin()
	_ctrl.hud._refresh_p1_previews()
	spin_finished.emit()


# 结算音效：由 turn_flow 在 combat.evaluate() 判定胜负后调用（spin_finished 之后才知道胜负）。
func play_result_sfx(win: bool) -> void:
	_play_one(_sfx_win if win else _sfx_lose)


# 金币图标闪烁音：由 combat_system 在读格播报金币格时调用（2 player 轮换防叠音）。
func play_coin_sfx() -> void:
	if _sfx_coin_players.is_empty():
		return
	var p: AudioStreamPlayer = _sfx_coin_players[_sfx_coin_index % _sfx_coin_players.size()]
	_sfx_coin_index += 1
	p.play()


# 符号格闪烁（格子亮起那一刻的确认音）——
#   攻击(damage/special) = 重音(Dagger woosh -8dB)
#   buff                 = 同素材压低音量(-20dB)的轻确认音
#   heal / status / shield / trash = 静默（heal 的治愈音在血条增长帧由 play_heal_sfx() 播）
func play_symbol_sfx(kind: String) -> void:
	match kind:
		"damage", "special":
			_play_one(_sfx_sym_attack)
		"buff":
			_play_one(_sfx_sym_soft)


# 治疗结果音：血条真实增长那一帧播（音随结果走）。满血无增长时不调用。
func play_heal_sfx() -> void:
	_play_one(_sfx_heal)


# 房间开局 / 精华注入后重建落子：清空角标，逐格从新带子随机落子（先于旋转的初始画面）。
func reset_grid() -> void:
	_clear_absorbs()   # 新房间/精华注入：丢弃未完成的吸附记录
	_ctrl.hud._clear_turn_feedback()
	_ctrl.hud._clear_stop_feedback()   # 新房间/精华注入：上一回合的停轮结果不再适用
	_ctrl.grid_elem = []
	_ctrl.grid_src = []
	for reel in DuelController.REELS:
		_ctrl.grid_elem.append([])
		_ctrl.grid_src.append([])
		for row in DuelController.ROWS:
			_ctrl.grid_elem[reel].append("none")
			_ctrl.grid_src[reel].append("")
			_ctrl.grid[reel][row] = DuelController.TRASH_SYMBOL
			if reel_strips.size() > reel and not reel_strips[reel].is_empty():
				var idx = randi() % reel_strips[reel].size()
				_ctrl.grid[reel][row] = reel_strips[reel][idx][0]
				_ctrl.grid_elem[reel][row] = reel_strips[reel][idx][1]
				_ctrl.grid_src[reel][row] = String(reel_strips[reel][idx][2]) if reel_strips[reel][idx].size() > 2 else ""
			_ctrl.hud._refresh_cell(reel, row)
	_ctrl.invalidate_state()   # grid_elem / grid_src 重新实例化


# ----------------------------------------------------------------------------
# P2 架构还债（2026-08-24）：符号池构建自 duel_controller._build_pool 迁入——
# 池/带子/落子同域（pool_items 在此被 build_strips 消费）。controller 留单行转发器。
# ----------------------------------------------------------------------------

# 装备自洽建池：强度轴映射 → 武器/技能/精华各生成符号段 → 扁平池 + 金币常驻。
# 2026-11-08（G8）：按物品段拆分；各段纯函数（make_pool_item / weapon_syms / skill_pool_item /
# essence_pool_item / flatten_pool）不读写 _ctrl，装配顺序与拆分前逐段一致。
func build_pool(loadout: Array) -> void:
	_ctrl._synergy_system.refresh()   # 装备集合变化：重估共鸣激活集（每房/换装时一次）
	_reset_pool_state()
	_apply_weapon_strength(loadout)
	if _ctrl.deprived_level < 2:
		_apply_skill_strength()   # 无名虚空（deprived_level≥2）：技能符号也不进强度聚合
	_collect_weapon_items(loadout)
	if _ctrl.deprived_level < 2:
		_collect_skill_items()   # 技能段（deprived_level≥2 剥离不入池）
	_collect_essence_items()
	# 扁平池（图例/状态查询等 legacy 消费者）+ 金币常驻
	var flat: Array = flatten_pool(_ctrl.pool_items, DuelController.GOLD_SYMBOL, _ctrl.BALANCE.gold_pool_weight)
	_ctrl.pool.clear()
	_ctrl.pool.append_array(flat)
	_build_sym_src_maps()
	_apply_symbol_effect_overrides()
	_ctrl.hud._update_enemy_element()
	_ctrl.invalidate_state()


# P1.1②：把本局符号效果覆盖重新应用到聚合 map（build_pool 每次重建会清空这些 map）。
# 覆盖写在 symbol_path 键上，combat 的 map.get(sk, map.get(sym.resource_path)) 会读到。
func _apply_symbol_effect_overrides() -> void:
	var ov: Dictionary = _ctrl.symbol_effect_overrides
	if ov.is_empty():
		return
	for path in ov:
		var effects: Dictionary = ov[path]
		for effect_id in effects:
			var delta = effects[effect_id]
			match effect_id:
				"status":
					_ctrl._item_status_bonus[path] = int(_ctrl._item_status_bonus.get(path, 0)) + int(delta)
				"crit":
					_ctrl._item_crit_map[path] = float(_ctrl._item_crit_map.get(path, 1.0)) + float(delta)
				"crit_chance":
					_ctrl._item_crit_chance_map[path] = float(_ctrl._item_crit_chance_map.get(path, 0.0)) + float(delta)
				"power":
					_ctrl._weapon_power_map[path] = float(_ctrl._weapon_power_map.get(path, 0.0)) + float(delta)


# 2026-11-16：建立两张供 UI 用的旁路表（零结算影响）。
# 🔴 必须在这里（build_pool）建，不能放在 build_strips：整备界面/商店换装只调 _build_pool、
# 不调 build_strips，建在后者会让换完武器后的兜底表一直是空的。
#   ① _sym_src_map： (符号路径|有效元素) → 武器 id，多把共用取 base_power 最高者
#   ② _weapon_damage_count：武器 id → 该武器的伤害符号个数，供 _symbol_follows_weapon 判定
func _build_sym_src_maps() -> void:
	_ctrl._sym_src_map.clear()
	_ctrl._weapon_damage_count.clear()
	var best: Dictionary = {}
	for it in _ctrl.pool_items:
		var wid := ""
		var dmg := 0
		for s in it["syms"]:
			if s.size() <= 4:
				continue   # 技能 / 精华段没有来源武器
			var w := String(s[3])
			if w == "":
				continue
			wid = w
			if String(s[0].kind) == "damage":
				dmg += 1
			var key: String = s[0].resource_path + "|" + s[2]
			var pw := float(s[4])
			if pw > float(best.get(key, -1.0)):
				best[key] = pw
				_ctrl._sym_src_map[key] = w
		if wid != "":
			_ctrl._weapon_damage_count[wid] = dmg


func _reset_pool_state() -> void:
	_ctrl.pool.clear()
	_ctrl.pool_items.clear()
	_ctrl.loadout_names.clear()
	_ctrl._weapon_power_map = {}
	_ctrl._item_crit_map = {}
	_ctrl._item_crit_chance_map = {}
	_ctrl._item_pierce_map = {}
	_ctrl._item_pierce_at = {}
	_ctrl._item_status_bonus = {}
	_ctrl._source_archetype_map = {}
	_ctrl._source_weapon_type_map = {}
	_ctrl._sym_src_map = {}
	_ctrl._weapon_damage_count = {}


static func source_key(symbol_path: String, source_id: String) -> String:
	return symbol_path if source_id == "" else symbol_path + "|" + source_id


# 基础键继续服务技能、单源与旧探针；扩展键保存每把武器自己的强度与三连特性。
func _apply_weapon_strength(loadout: Array) -> void:
	for path in loadout:
		var wd: WeaponData = load(path)
		if wd == null or wd.symbols == null:
			_ctrl.hud._log("⚠ 武器加载失败（符号未入池）: %s" % path)
			continue
		var wid: String = str(wd.resource_path).get_file().get_basename()
		_ctrl._source_archetype_map[wid] = int(wd.archetype)
		_ctrl._source_weapon_type_map[wid] = int(wd.weapon_type)
		var style_power: int = _ctrl._forge_styles.power_bonus(path) if _ctrl._forge_styles != null else 0
		var style_pierce: int = _ctrl._forge_styles.pierce_at(path) if _ctrl._forge_styles != null else 3
		var aw_pierce: int = _ctrl._weapon_awakening.pierce_at_for(path) if _ctrl.get("_weapon_awakening") != null else 3
		style_pierce = mini(style_pierce, aw_pierce)
		var style_status: int = _ctrl._forge_styles.status_bonus(path) if _ctrl._forge_styles != null else 0
		var eff: float = wd.base_power + _ctrl.mastery.forge_bonus(path) + style_power
		var crit_add: float = _ctrl.mastery.crit_bonus(path) if _ctrl.mastery != null else 0.0
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			var sp = sw.symbol.resource_path
			var sk: String = source_key(sp, wid)
			_ctrl._weapon_power_map[sk] = eff
			_ctrl._item_crit_map[sk] = wd.crit_mult + crit_add
			_ctrl._item_crit_chance_map[sk] = wd.crit_chance
			_ctrl._weapon_power_map[sp] = max(_ctrl._weapon_power_map.get(sp, 0.0), eff)
			_ctrl._item_crit_map[sp] = max(_ctrl._item_crit_map.get(sp, 1.0), wd.crit_mult + crit_add)
			_ctrl._item_crit_chance_map[sp] = max(_ctrl._item_crit_chance_map.get(sp, 0.0), wd.crit_chance)
			if wd.triple_pierce or aw_pierce < 3:
				_ctrl._item_pierce_map[sk] = true
				_ctrl._item_pierce_at[sk] = style_pierce
				_ctrl._item_pierce_map[sp] = true
				_ctrl._item_pierce_at[sp] = mini(int(_ctrl._item_pierce_at.get(sp, 3)), style_pierce)
			if style_status > 0:
				_ctrl._item_status_bonus[sk] = style_status
				_ctrl._item_status_bonus[sp] = maxi(int(_ctrl._item_status_bonus.get(sp, 0)), style_status)


func _apply_skill_strength() -> void:
	for path in _ctrl.selected_skills:
		var sd: SkillData = load(path)
		if sd == null or sd.symbol == null:
			continue
		# 与 _collect_skill_items 同口径，两条显式规则各自独立：
		if sd.archived:
			continue   # 归档技能不参与（老档装备也不生效，见 B1 裁决）
		if String(sd.symbol.kind) == "status":
			continue   # 阶段 2 前提：状态符号不再从技能进入轮池
		var eff2: float = sd.base_power
		var sp2 = sd.symbol.resource_path
		_ctrl._weapon_power_map[sp2] = max(_ctrl._weapon_power_map.get(sp2, 0.0), eff2)
		_ctrl._item_crit_map[sp2] = max(_ctrl._item_crit_map.get(sp2, 1.0), sd.crit_mult)
		_ctrl._item_crit_chance_map[sp2] = max(_ctrl._item_crit_chance_map.get(sp2, 0.0), sd.crit_chance)
		if sd.triple_pierce:
			_ctrl._item_pierce_map[sp2] = true
		# T3-H 补丁（2026-11-28）：同符号可被多个技能/武器复用，符号路径上的 max 只适合
		# 无来源牌兜底；具体技能必须写「符号|skill:<id>」来源键，与武器侧 sk 口径一致。
		var sid: String = "skill:" + str(sd.resource_path).get_file().get_basename()
		var sk2: String = source_key(sp2, sid)
		_ctrl._weapon_power_map[sk2] = eff2
		_ctrl._item_crit_map[sk2] = sd.crit_mult
		_ctrl._item_crit_chance_map[sk2] = sd.crit_chance
		if sd.triple_pierce:
			_ctrl._item_pierce_map[sk2] = true
			_ctrl._item_pierce_at[sk2] = int(_ctrl._item_pierce_at.get(sp2, 3))


# G7-B B1：符号精简——按本局精简状态扣格（每符号保底 1 格）。无精简系统时原样返回。
func _apply_trim(key: String, cells: int) -> int:
	if _ctrl._trim == null:
		return cells
	var cut: int = int(_ctrl._trim.trimmed.get(key, 0))
	return maxi(1, cells - cut) if cut > 0 else cells


func _collect_weapon_items(loadout: Array) -> void:
	for path in loadout:
		var wd: WeaponData = load(path)
		if wd == null:
			continue
		_ctrl.loadout_names.append(wd.weapon_name)
		if wd.symbols == null or wd.symbols.is_empty():
			continue
		# 权重修正按 symbol path 汇总后交给纯函数（M2-02 调律 + G6-05 铸式权重）
		var weight_bonus := {}
		for sw in wd.symbols:
			if sw == null or sw.symbol == null:
				continue
			var sp: String = sw.symbol.resource_path
			var style_w: float = _ctrl._forge_styles.weight_delta(path, sp) if _ctrl._forge_styles != null else 0.0
			weight_bonus[sp] = _ctrl.mastery.tune_bonus(path, sp) + style_w
		# S2 命中口径统一（2026-11-20 用户裁定 a）：校准铭印（槽位）与铸式命中都必须进入真实建池，
		# 面板与实际带读同一精度结果。改用 controller 的权威口径 weapon_hit_in_slot（含 forge_style + weapon_slots）。
		var slot: int = _ctrl.slot_of(path) if _ctrl != null else -1
		var hit: float = _ctrl.weapon_hit_in_slot(path, slot) if _ctrl != null else clampf(float(wd.hit_rate), 0.0, 1.0)
		_ctrl.pool_items.append(make_pool_item(wd.weapon_name, hit, weapon_syms(wd, weight_bonus), wd.get("rarity")))


func _collect_skill_items() -> void:
	for path in _ctrl.selected_skills:
		var sd: SkillData = load(path)
		if sd == null or sd.symbol == null:
			continue
		# T3 阶段 1（0E）：归档技能不产生转轮牌；状态类技能符号整体离池。
		# 只跳过入池，不改 skill_pool_item 的池元组结构，也不自动替换装备位。
		if sd.archived:
			continue   # 归档技能不参与（老档装备也不生效，见 B1 裁决）
		if String(sd.symbol.kind) == "status":
			continue   # 阶段 2 前提：状态符号不再从技能进入轮池
		_ctrl.pool_items.append(skill_pool_item(sd))


# 元素精华：使用后本房间内注入对应元素攻击符号
func _collect_essence_items() -> void:
	for e in _ctrl.room_element_mult:
		var ess_sym: SymbolData = DuelController.ESSENCE_SYMBOLS.get(e)
		if ess_sym != null:
			_ctrl.pool_items.append(essence_pool_item(e, ess_sym, DuelController.ESSENCE_POOL_WEIGHT))


# —— 纯函数段（不读写 _ctrl，供建池与定向测试共用）——

# 池条目统一格式：name / hit / syms / rarity。hit 与 rarity 在这里做一次兜底归一。
static func make_pool_item(item_name: String, hit_rate: float, syms: Array, rarity: Variant) -> Dictionary:
	return {"name": item_name, "hit": clampf(hit_rate, 0.0, 1.0), "syms": syms, "rarity": String(rarity if rarity != null else "common")}


# 武器符号段：[符号, 权重, 有效元素, 武器 id, 武器 base_power]。
# weight_bonus 按符号 resource_path 给出调律/铸式增量。
# 武器 id 随每个带格保留，供完整图标和来源结算；base_power 仅用于无多源格子时的旧显示兜底。
# 实际生效强度读取 _weapon_power_map 的「符号|武器id」扩展键，包含锋铸与铸式修正。
static func weapon_syms(wd: WeaponData, weight_bonus: Dictionary) -> Array:
	var syms := []
	var wid: String = str(wd.resource_path).get_file().get_basename()
	for sw in wd.symbols:
		if sw == null or sw.symbol == null:
			continue
		# T3-1（对应基线 §5 T3-1）：已迁移武器（status_migrated=true）的状态符号不再入池，改由攻击后概率触发；
		# 未迁移武器（默认 false）原样展开，90 把武器行为不变。
		if wd.status_migrated and String(sw.symbol.kind) == "status":
			continue
		var sp: String = sw.symbol.resource_path
		syms.append([sw.symbol, float(sw.weight) + float(weight_bonus.get(sp, 0.0)),
			effective_element(sw.symbol, wd.element, wd.reel_element), wid, float(wd.base_power)])
	return syms


# 技能段：元素取符号自身（none 保持 none，不继承武器元素）；名称带图标。
# T3 阶段 2 Q5 方案 A：符号元组与武器段同形，第 4 位为来源 id "skill:<技能资源名>"，
# 第 5 位为技能 base_power。来源 id 随格进入 grid_src，牌谱才能按 source 精确锁定技能。
static func skill_pool_item(sd: SkillData) -> Dictionary:
	var elem: String = sd.symbol.element if sd.symbol.element != "none" else "none"
	var sid: String = "skill:" + str(sd.resource_path).get_file().get_basename()
	return make_pool_item("技能" + sd.icon, sd.hit_rate,
		[[sd.symbol, float(sd.weight), elem, sid, float(sd.base_power)]], sd.get("rarity"))


static func essence_pool_item(e: String, sym: SymbolData, weight: float) -> Dictionary:
	return make_pool_item("精华·" + ElementCounter.label(e), 1.0, [[sym, weight, e]], "common")


# 扁平池：[符号, 权重, 元素] 逐条展开，末尾追加金币常驻（不参与强度/元素克制）。
static func flatten_pool(items: Array, gold_sym: SymbolData, gold_weight: float) -> Array:
	var flat: Array = []
	for it in items:
		for s in it["syms"]:
			# 后两项（来源 id / base_power）武器段与技能段都有；精华段留空，
			# 它不参与「斩击图标跟随来源」。
			flat.append([s[0], s[1], s[2],
				String(s[3]) if s.size() > 3 else "",
				float(s[4]) if s.size() > 4 else 0.0])
	flat.append([gold_sym, gold_weight, "none", "", 0.0])
	return flat


# 符号「有效元素」（武器元素化）：special 优先武器 reel_element；其余自身优先、否则继承武器元素。
func eff_element(sym: SymbolData, wd: WeaponData) -> String:
	return effective_element(sym, wd.element, wd.reel_element)


# 纯计算版本（M1-04 预览共用，避免两处口径漂移）；技能/精华传 weapon_element="none"。
static func effective_element(sym: SymbolData, weapon_element: String, reel_element: String) -> String:
	if sym.kind == "special":
		return reel_element if reel_element != "none" else sym.element
	return sym.element if sym.element != "none" else weapon_element
