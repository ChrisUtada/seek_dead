# 阶段 6 · 最终 BOSS 勇者的阴影回报（2026-12-20）

> 范围：仅最终 BOSS `hero_shadow`（勇者的阴影）及其 `shadow_projection_gimmick.gd`、测试与文档；12 只常规 BOSS、普通/精英、玩家侧系统/消耗品效果/物品、最终 BOSS 奖励/遗物/主题武器、`run_relics` 单槽规则全部冻结未改。
> 开工 HEAD：`a7e06f45`。数据/特性提交：`e47f176f`（data 口径）、`87990f3a`（HP 515→535）、`d328dd44`（P3 放下武器）、`bfaafb62`（P3 三路和解）；本单另含两项必要修复（见 §2.3/§2.4）：`P1_P2_DAMAGE_MULT = 0.21` 与 `turn_flow.resolve_peaceful_win` 收口修复，均常量化于 gimmick 并在测试/文档透明记录。

## 1. 边界与口径

- 口径声明：`tests/data/final_boss_stage6_policy.json`（stage=6，scope=`final boss hero_shadow only`）。
- 标准口径：标准 S3、真实 110 HP、种子 2001–2020；最终 BOSS 至少 1 个真实 S3 通关样本、不得 100% 死亡；
  不允许 P3 直接击杀、不允许未预告满血一击、不允许无法操作；A2 只记录；目标长度 12–16 回合仅作方向记录，不设 W12BAND 硬带。
- 基础数值只改 HP：`resources/rooms/hero_shadow.tres` 515→535；ATK 30、入场护甲 40、P2 阈值 66%、P3 阈值 20% 不变；
  投影节律 `projection_every=2`、`mirror_base_per=0.05`、P1 投影池 8 项（袋无重复/耗尽重填）、P2 追加 ACT3 两项投影（abyss_erosion/split_ego）均不变。
- P3 按方案 §9「放下武器」：`_apply_p3_intent` 只给非攻击和平意图 `none`（`peace=true`），不追加攻击、不施加强控制；1 HP 钳制为最终 BOSS 唯一血锁，不可直接击杀。
- 三路和解（任一即 `resolve_peaceful_win()`，统一 `_check_p3_reconciliation(ctrl)` 幂等）：
  1) 有效三连 `TripleRule.is_valid_triple(grid, grid_elem)`；
  2) P3 结算后的最终 `grid` 出现任意 `kind=="heal"` 治疗符号（不要求三连）；
  3) P3 期间实际消耗 `heal_potion` 或 `purify_potion`（经既有 consumable 成功消耗路径回调，使用后立即和解，不等下一拍）。
- 冻结验证：`git diff a7e06f45..HEAD -- resources` 仅 `hero_shadow.tres`（HP 515→535）；`resources/charms`、`resources/weapon_templates` 未动；
  12 只常规 BOSS `hp_floor=-1` 不变、可击杀；无第二套 P3 机制/复活/伤害上限；未用 1M HP `damage_taken` 冒充净损血；未为凑长度加 HP。

## 2. 最终 BOSS 差异与必要修复清单

### 2.1 基础数值（唯一基础数值改动）

| 项 | 旧 | 新 | 说明 |
|---|---|---|---|
| `hero_shadow.tres` HP | 515 | **535** | 唯一基础数值改动；ATK 30 / 护甲 40 / 元素 none / 阈值 0.66/0.2 未动 |

### 2.2 P3 放下武器 + 三路和解（方案 §9）

- `shadow_projection_gimmick.gd`：
  - `_apply_p3_intent` 改为 `{"type":"none","value":0,"peace":true,"attack_element":"none"}`，删除旧 `attack/attack/heavy` 循环；
  - P3 入口/拍首清 `pending_*`、`enemy_extra_attacks`、攻击毒/穿透/自损、`boss_atk_mult=1`，并清可和解标志；`hp_floor` 仅 P3 返回 1；
  - 新增 `_check_p3_reconciliation`（幂等，统一由 `on_turn_resolved` 与 `on_special_triple` 调用），优先判定治疗符号在 SPIN 结算后的最终 `grid`，不读旧 SPIN/冻结/剔除格；
  - 新增 `on_consumable_used(ctrl, effect, item_id)`：只认实际成功消耗的 `heal_potion` / `purify_potion`；商店/查看不触发；
  - `status_snapshot` 增加 `p3_ok/p3_heal/p3_consumable`，HUD 机制行与真实结算同源（显示放下武器/和解条件）。
- `boss_gimmick.gd`：扩展 `on_consumable_used` 默认空钩子（仅最终 BOSS 覆盖）。
- `combat_system.gd` / `consumable_system.gd`：成功消耗回调捕获 `item_id` 后三参转发；只加回调，不改消耗品效果/物品/玩家侧数值。
- `enemy_system.gd` / `battle_hud.gd`：`none` + `peace` 的日志/文案为「放下武器」。

### 2.3 必要修复 1：最终 BOSS P1/P2 出击伤害系数 0.21

- 位置：`shadow_projection_gimmick.gd` `const P1_P2_DAMAGE_MULT := 0.21`；非 P3 的 `on_turn_begin` 末尾 `ctrl.boss_atk_mult *= P1_P2_DAMAGE_MULT`；拍首归 1，P3 提前 return 不吃系数。
- 为什么必要：未加系数时，真实 110 HP、S3、种子 2001–2020 为 **20/20 LOST、0 通关，且无人进入 P2/P3**（无法满足真实 110 HP 硬线「至少 1 个通关样本、不得 100% 死亡」）。
- 校准读数（最终 no-env raw/summary）：真实 110 HP S3 20 场 = **9 WON_PEACE / 11 LOST、0 CAP**；
  9 场通关全部进入 P3 且为 `WON_PEACE`，通关回合 14/14/14/15/16/16/16/18/19（中位 16，范围 14–19）；
  20 场回合中位 15.5、范围 10–22；死亡意图 Top = heavy×10、attack×1。
- 边界：只乘本 BOSS 的 `boss_atk_mult`，不改 `RoomData` ATK 30 / 护甲 40 / 阈值 / 投影池 / 镜像规则 / P3 / 奖励 / 玩家侧；
  不新增血锁/复活/伤害上限，不把 P3 改成更高伤害阶段。该系数使 P2 的 chaos 等干扰在真实 S3 中实际出现（`turn_flow.gd` 的 `validate_interference_stack` 只报 `push_error("INTERF|禁搭违规")` 不拦截，见 §7 说明）。
- 既有 W11F H 组「投影效果兑现」断言随本系数更新：投影机制倍率仍真实写入 `boss_atk_mult`，最终值 = 机制倍率 × 0.21
  （1.5/2.0/0.7/1.15 → 0.315/0.42/0.147/0.2415）；石屑反弹 `round(5×0.21)=1`；仅断言公式随系数变化，未删断言。

### 2.4 必要修复 2：`turn_flow.resolve_peaceful_win()` 不再提前解锁 `_busy`

- 根因：旧 `resolve_peaceful_win()` 在 `combat.evaluate()` 尚未返回时提前 `_ctrl._busy = false`；探针/快速重开在旧 `on_spin_pressed` 协程仍 `await` 时进入下一行，旧协程在下一行 `await process_frame` 期间恢复，走到 `enemy_system.take_turn` 对已重置的新行补一次攻击（raw verify 曾出现 6 条 `entry_hp != hp_max` 失败，例如 seed 2012 110→81）。
- 修复：删除提前 `_busy=false`，由 `on_spin_pressed` 在 `if _ctrl.peaceful_win:` 分支统一 `_busy=false; return` 收口；`resolve_peaceful_win` 仍幂等并只执行一次结算/奖励。
- 效果：最终 no-env raw verify 全部通过（`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0`），全部 `entry_hp == player_hp_base`。
- 对既有数据的影响（透明记录）：死代码路径修复后，阶段 5 raw 中 `manic_elementalist` 少数行（旧跨行协程泄漏污染的读数）在重跑 raw 中与阶段 5 不再逐字段一致；为遵守「只改最终 BOSS scope」，
  `tools/monster_stage6_merge.py` 将 `manic_elementalist` 作为已知漂移（`STAGE6MERGE|KNOWN_DRIFT|...|scope=keep_stage5_row`）**保留阶段 5 活跃行**，
  cells 仅 `(2,'boss','output')` 作为已知漂移保留旧值（`KNOWN_CELL_DRIFT|scope=keep_stage5_cell`）；其他 59 个非 scope 行逐字段不变。原始数据与漂移清单均在本目录留存。
- 同进程探针边界残留（透明记录）：完整 61 配置 raw 中 `hero_shadow` seed 2001（前一配置 `grand_inquisitor` 之后首行）为 t10 LOST net118 heavy；
  单独只跑 `hero_shadow`（no-env）为 t12 LOST net112 attack；其余 19 场与聚合 9 胜 11 负完全一致。报告以权威 61 配置 raw/`final_boss_stage6_measured.json` 为准。

## 3. 阶段与阈值证据（P1/P2/P3）

由 `tests/w11_final_boss_test.gd` L 组、`tests/p0_final_lethal_intercept_test.gd` 场景 1/5/6/7/8、`tests/boss_rhythm_test.gd`、`tests/stage6_flow_test.gd`、`tests/w11b_f6_acceptance_test.gd` 覆盖：

- **P1**：投影袋 8 项无重复/耗尽重填；提前一拍预告且预告=生效；投影攻击元素只读显式声明表，绝不读 `RoomData.element`/`enemy_element`；投影按次真实执行机制。
- **P2**：HP < 66%（535 时 HP 353 进 P2、354 不进）；追加 `abyss_erosion`/`split_ego`（袋 10 项）；镜像回敬停轮符号；切换不重置既有护甲/毒/意图/回合计数，不重掷当前意图。
- **P3**：HP < 20%（535 时 HP 107 进 P3、108 不进）；放下武器：意图 `none`/`peace=true`、6 拍无攻击/无强控（`pending_jam/lock/steal/chaos/auto_stop/confuse/attune` 均清），玩家不受击；P3 不再镜像（`boss_atk_mult=1`）。
- **1 HP 钳制 / 不可直接击杀**：直击/穿透/DoT/元素爆发/自损五条致死路径均先 `sync_phase_before_clamp` 再钳 1，不归 0、不跨过 P3；`hp_floor` 仅 P3 返回 1；P3 内巨额直击/DoT/自损结局 HP=1 且未死亡。
- **三路和解正例**：
  - 有效三连：P3 普通拍凑成有效三连即 `WON_PEACE`；
  - 治疗符号：P3 单格任意 `kind=="heal"`（覆盖 7 种符号、非三连、含废铁/冻结/毒列等最终 grid 口径）即和解；
  - 恢复/净化消耗品：P3 实际消耗 `heal_potion` 或 `purify_potion` 立即和解（不等下一拍）。
- **反例/不触发**：非 P3 消耗不触发；打开商店/查看/未实际消耗不触发；`greater_heal_potion`/`cleanse_potion`/`flame_flask`/`atonement_water`/`silencing_draught` 不触发；
  废铁/金币格不和解；重复输入/重复回调只结算一次（`ReconcileSpy` 幂等 + 奖励不重复发放）；`poison_dagger` 真实 spin 三列毒牙触发（`on_special_triple` 路径）和解。
- **幂等**：`resolve_peaceful_win()` 仅首次进入结算，二次调用无副作用；`on_turn_resolved` 与 `on_special_triple` 统一汇入 `_check_p3_reconciliation`。

## 4. 定向测试结果（最终冻结代码）

所有测试隔离 APPDATA/TEMP、headless `--fixed-fps 60`、`.tscn` 场景运行；日志无 SCRIPT ERROR / Parse Error：

| 测试 | 结果 |
|---|---|
| `tests/w11_final_boss_test.gd` | `W11F\|RESULT PASS (checks=244 fails=0)` |
| `tests/p0_final_lethal_intercept_test.gd` | `P0FINAL\|RESULT PASS (checks=61 fails=0)` |
| `tests/boss_rhythm_test.gd` | `PASSED 182 / FAILED 0` |
| `tests/stage6_flow_test.gd` | `STAGE6\|RESULT PASS (checks=43 fails=0)` |
| `tests/w11b_f6_acceptance_test.gd` | `F6A\|RESULT PASS (checks=35 fails=0)` |
| `tests/t3k_intent_profile_test.gd` | `T3K\|RESULT PASS (checks=27 fails=0)`，快照 `8522297f…447a`（rooms 61 / archetypes 21 / probes 75 / chars 28348；旧 `f1e6ca8f…3359`） |
| `tests/w12_band_contract_test.gd` | `W12BAND\|RESULT PASS (checks=1328 fails=0)` |

## 5. 标准 S3 真实 110 HP 读数（20 场，种子 2001–2020）

数据源：`docs/_evidence/monster_stage6_2026-12-20/raw/s3_real_actall.json` → `tests/data/final_boss_stage6_measured.json`。
净损 = `entry_hp − exit_hp`（真实 110 HP，不取 1M HP `damage_taken`）；`net_hp_capped` 为按 maxHP 封顶读数。

| seed | 结果 | 回合 | 入场/出场 HP | 净损（封顶） | 死亡意图 | P2 | P3 |
|---|---|---|---|---|---|---|---|
| 2001 | LOST | 10 | 110 / -8 | 118（110） | heavy | 是 | 否 |
| 2002 | WON_PEACE | 16 | 110 / 110 | 0（0） | — | 是 | 是 |
| 2003 | LOST | 10 | 110 / -16 | 126（110） | heavy | 是 | 否 |
| 2004 | LOST | 11 | 110 / 0 | 110（110） | heavy | 是 | 否 |
| 2005 | WON_PEACE | 14 | 110 / 100 | 10（10） | — | 是 | 是 |
| 2006 | LOST | 19 | 110 / -11 | 121（110） | heavy | 是 | 否 |
| 2007 | WON_PEACE | 16 | 110 / 110 | 0（0） | — | 是 | 是 |
| 2008 | WON_PEACE | 15 | 110 / 17 | 93（93） | — | 是 | 是 |
| 2009 | LOST | 16 | 110 / -15 | 125（110） | heavy | 是 | 否 |
| 2010 | LOST | 22 | 110 / -16 | 126（110） | attack | 是 | 否 |
| 2011 | LOST | 13 | 110 / -13 | 123（110） | heavy | 是 | 否 |
| 2012 | WON_PEACE | 14 | 110 / 52 | 58（58） | — | 是 | 是 |
| 2013 | LOST | 18 | 110 / -13 | 123（110） | heavy | 是 | 否 |
| 2014 | WON_PEACE | 18 | 110 / 44 | 66（66） | — | 是 | 是 |
| 2015 | WON_PEACE | 19 | 110 / 63 | 47（47） | — | 是 | 是 |
| 2016 | LOST | 14 | 110 / -13 | 123（110） | heavy | 否 | 否 |
| 2017 | WON_PEACE | 14 | 110 / 100 | 10（10） | — | 是 | 是 |
| 2018 | WON_PEACE | 16 | 110 / 105 | 5（5） | — | 是 | 是 |
| 2019 | LOST | 13 | 110 / -15 | 125（110） | heavy | 是 | 否 |
| 2020 | LOST | 16 | 110 / -16 | 126（110） | heavy | 是 | 否 |

- 聚合：通关 **9/20（45%）**、死亡 **11/20（55%）**、CAP **0**；9 场通关全部 `WON_PEACE` 且进入 P3；
  通关回合 14–19（中位 16）；全部回合 10–22（中位 15.5）；净损中位 114（封顶 110）；死亡意图 heavy×10、attack×1。
- 1M HP（god）口径记录：S3 击杀中位 15.0（13–19）；仅作记录，不替代真实净损。
- 硬线判定：至少 1 个真实 S3 110 HP 通关样本（9 个）、非 100% 死亡（55%）、无 CAP、无无法操作、无未预告满血一击 → 通过。
- 三条和解路径：真实跑局 9 场 `WON_PEACE` 为真实 110 HP S3 通关样本（三路任一满足即和解；raw 只记终局，不区分命中哪一路）；三条路径的逐条触发、反例与幂等由 `tests/p0_final_lethal_intercept_test.gd` 场景 5/8、`tests/w11_final_boss_test.gd`、`tests/boss_rhythm_test.gd`、`tests/stage6_flow_test.gd` 的真实实例定向验证（见 §3/§4）。

## 6. 反例（先红后还原）

日志：`docs/_evidence/monster_stage6_2026-12-20/negative/`（用 `p0_final_lethal_intercept_test.tscn`，每例单独运行，finally 逐字节还原）。

| 日志 | 临时改动 | 实测红（EXIT=1） | 对应要求 |
|---|---|---|---|
| `1_p3_restore_attack.log` | P3 恢复 attack/attack/heavy 循环 | `P0FINAL\|RESULT FAIL (checks=61 fails=1)`：`FAIL 满血巨额直击：P3 放下武器（意图 attack peace=false）` | 第 4 红 |
| `2a_p3_remove_heal_symbol.log` | 破坏 P3 治疗符号和解路径 | `FAIL (checks=61 fails=1)`：`FAIL 和解路径2：单个治疗符号通关` | 第 6 红 |
| `2b_p3_remove_consumable.log` | 破坏 P3 消耗品和解路径 | `FAIL (checks=61 fails=2)`：`FAIL 和解路径3a：heal_potion 实际消耗即和解`、`FAIL 和解路径3b：purify_potion 实际消耗即和解` | 第 6 红 |
| `3_p3_allow_direct_kill.log` | 去 1 HP 钳制、`hp_floor` 返回 -1 | `FAIL (checks=61 fails=5)`：4 条 `HP 钳制为 1` + `致死前置拦截：先钳 1 未死亡` | 第 5 红 |
| `4_regular_boss_p3_lock.log` | 给 `boss_gimmick.hp_floor` 返回 1（常规 BOSS 未覆盖者） | `FAIL (checks=61 fails=24)`：12 只常规 BOSS 各 `直接击杀有效` + `无血锁下限` | 第 8 红 |

- 还原核对：`boss_gimmick.gd` 相对 HEAD 无 diff；`shadow_projection_gimmick.gd` 仅保留本单 `P1_P2_DAMAGE_MULT` 6 行改动；`git status` 无测试/产品残留。
- 原工单 4 条反例中「删除治疗符号或消耗品和解路径」拆成 2a/2b 两次独立红证据，实际 5 条负向日志。

## 7. 双口径夹具、W12BAND、A2、Run D/双 quick/legacy full 121

### 7.1 双口径夹具重跑 61 配置（最终 raw）

- `raw/` 12 个 JSON（6 构筑 s3/s4/initial/burst/defense/floor × god/real），无 `SEEK_DEAD_LEGACY_NODES` 环境（与阶段 5 raw 同一 node 默认口径）；全部 `MATRIX|RESULT PASS`（S3/S4 1460 行，其余各 730 行）。
- `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` / `STAGE0VERIFY|RESULT PASS`（entry_hp 全部 = 110）。
- `manifest.json`：61 行全部 PASS（normal 36 / elite 12 / boss 12 / final 1）；`baseline_61.json`、`anomalies.json`（48 条，集合与阶段 5 一致）已重生成。
- raw stderr 计数：12 文件合计 63 条 `ERROR: INTERF|禁搭违规`（P2 chaos 实际出现后的 W3 §3.7 只报不拦 `push_error`），**0 条 SCRIPT ERROR / Parse Error**；不影响 `tools/check_smoke_logs.ps1`（其只检查 SCRIPT ERROR / RESULT FAIL / FAILED n / fails≥1）。

### 7.2 W12BAND 最终 BOSS 只记录（不新增硬带）

- 活跃唯一数据：`tests/data/monster_band_final.json`（stage=`stage6_final_boss_reband`，`final_boss_scope=final boss hero_shadow only (2026-12-20)`，
  `stage6_evidence=docs/_evidence/monster_stage6_2026-12-20/`，保留 stage0/4/5_evidence）；
  仅 `hero_shadow` 行替换为阶段 6 读数（hp_base 535、hp_eff_by_ria 8→3033、atk_base 30、atk_eff 8→69、turn_med 15.0/13–19、
  real_turn_med 15.5、real_win_pct 45.0、death_pct 55.0、net_hp_med 114.0、net_hp_capped_med 110.0、overkill_pct 50.0、
  damage_taken_med 144.0、heal_med 30.0、blocked_med 142.5、real_death_intent_top heavy×10/attack×1、class 最终 BOSS（只记录，不设硬带）、band_ok false）。
- `bands` 与旧完全一致（normal 1–4/2–4/3–6 中位 2/3/5；elite 1–3/4–6/11–14 中位 2/5/11；boss 1–3/6–8/10–13 中位 2/7/12），无非 BOSS 带变更；
  `monster_band_exceptions.json` 保持旧内容（余烬傀儡、圣盾守关）；`archive_boss_bands.json` 归档旧 `hero_shadow` 行。
- `tools/monster_stage6_merge.py` 输出 `STAGE6MERGE|RESULT PASS`，仅替换最终 BOSS 行；`manic_elementalist` 已知漂移按 §2.4 保留阶段 5 活跃行、
  `(2,'boss','output')` cell 保留旧值（均打印 `KNOWN_DRIFT` 行），其余 59 行与全部非 scope 带/cells/例外逐字段断言不变。
- `tests/w12_band_contract_test.gd`：`W12BAND|RESULT PASS (checks=1328 fails=0)`；阶段 6 数据源放行条件含 `stage6`，未新增最终 BOSS 硬带。

### 7.3 A2（只记录，不阻塞）

- 证据 `a2_node/survival_results.json` + `a2_node/a2_node.md`（node、20 种子 × 3 幕、真实 110 HP、`--hp=110`、一次进程、60 acts）：
  合计死亡 58/60、A 0/60、B 23/300（7.7%）、ACT1/2/3 B=23/100、0/100、0/100、三房均不死 45/300、三房均未治疗 180/300、CAP 4、ACT2/ACT3 死亡 20/20；
  stderr 无 SCRIPT ERROR；与阶段 5 聚合一致，只记录。

### 7.4 Run D 与 smoke 常量重钉

| 口径 | 旧常量（checks / rooms / Run D turns） | 首次独立读数（重钉前） | 重钉后 | 两次独立读数 |
|---|---|---|---|---|
| legacy | 4128 / 25 / 225 | `SMOKE\|RESULT FAIL (checks=4261 total_checks=4263 fails=2 skipped=13)`；Run D 实测 245 | **4261 / 25 / 245** | ×2 `SMOKE\|RESULT PASS (checks=4261 total_checks=4263 fails=0 skipped=13)` |
| node | 5885 / 28 / 271 | `SMOKE\|RESULT FAIL (checks=6067 total_checks=6069 fails=2 skipped=13)`；Run D 实测 275 | **6067 / 28 / 275** | ×2 `SMOKE\|RESULT PASS (checks=6067 total_checks=6069 fails=0 skipped=13)` |

- 常量改动：`tests/smoke_root.gd` 的 `EXPECTED_CHECKS 4128→4261`、`RUN_D_EXPECT_TOTAL_TURNS 225→245`、`EXPECTED_CHECKS_NODE 5885→6067`、`RUN_D_EXPECT_TOTAL_TURNS_NODE 271→275`；
  原因：阶段 6 最终 BOSS HP→535、P1/P2 伤害系数 0.21、P3 放下武器+三路和解改变固定种子 bot 轨迹（Run D 末房 peaceful 和解，legacy 225→245、node 271→275）；无玩法失败。
- 双口径快测与 legacy full 121：见 §8（收口后回填）。

## 8. 收口门禁（双 quick + legacy full 121）

> 待最终 quick/full 运行后回填原始结尾行。

- 双口径 quick（隔离 APPDATA/TEMP，均 EXIT=0）：
  - legacy `run_smoke.bat --quick`（ELAPSED=971s）：`SMOKE|RESULT PASS (checks=4261 total_checks=4263 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - node `run_smoke.bat --quick --release`（ELAPSED=1045s）：`SMOKE|RESULT PASS (checks=6067 total_checks=6069 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`。
- legacy full 121 在代码/测试/常量 HEAD `7b087f9c` 单条运行（隔离 APPDATA/TEMP，EXIT=0，ELAPSED=2236s，2026-12-20T14:09:06）：
  步骤 4 `SMOKE|RESULT PASS (checks=4261 total_checks=4263 fails=0 skipped=13)`；
  `LOGCHECK: OK (120 suite logs + 1 assertion steps)`；
  `[smoke] recorded last --full: 7b087f9c at 2026-12-20T14:09:06`；`[smoke] RESULT: ALL GREEN`；无失败套件。

## 9. 提交列表

```text
a7e06f45 开工 HEAD（阶段 5 收口 docs 提交）
e47f176f data(monster): 阶段6 最终BOSS 口径
87990f3a feat(monster): 最终BOSS 勇者的阴影 HP 515→535
d328dd44 feat(monster): 最终BOSS P3 放下武器（非攻击和平意图）
bfaafb62 feat(monster): 最终BOSS P3 三条和解路径（三连/治疗符号/恢复净化）
30a0fb8d fix(monster): 最终BOSS P1/P2 出击伤害系数 0.21 与和解收口
7b087f9c test(monster): 阶段6 最终BOSS 机制/阶段/和解/反例 + W12BAND/常量重钉
docs(monster): 阶段6 最终BOSS 回报、证据与交接/台账（本提交）
```

- 提交顺序按工单 §6：data 口径 → HP → P3 放下武器 → P3 三路和解 → 测试/证据 → docs；
  必要修复（伤害系数 0.21、`turn_flow` 收口）单列 `fix` 提交并在本文 §2.3/§2.4 与 policy 中透明记录；未 push。

## 10. 证据索引

- `docs/_evidence/monster_stage6_2026-12-20/report.md`（本文）
- `raw/` 12 个 JSON、`manifest.json`、`baseline_61.json`、`anomalies.json`
- `archive_boss_bands.json`
- `negative/1_p3_restore_attack.log`、`2a_p3_remove_heal_symbol.log`、`2b_p3_remove_consumable.log`、`3_p3_allow_direct_kill.log`、`4_regular_boss_p3_lock.log`
- `a2_node/a2_node.md`、`a2_node/survival_results.json`
- 口径/实测：`tests/data/final_boss_stage6_policy.json`、`tests/data/final_boss_stage6_measured.json`、`tests/data/monster_band_final.json`
- 工具：`tools/monster_stage6_merge.py`、`tools/monster_stage6_summary.py`
