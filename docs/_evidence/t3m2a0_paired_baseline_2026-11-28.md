# T3-M2a 前置 · 跑局可复现 + ACT2 固定场景基线（2026-11-28）

范围：只改测试驱动与测量，不改生产随机源、商店/特殊房体验、护盾合并、权重、构筑与种子。
本文件记录：① 现有 36 次完整跑局为何跨进程不可复现 ② 钉住随机源后的配对基线
③ ACT2 固定战斗场景（普通/精英/幕底Boss）的冻结表与基线，供 T3-M2a 4:4 试点作对照。

## 0. 预注册（跑之前冻结）

### 0.1 完整跑局（沿用 M0/M1 样本，不替换、不补跑）

- 6 构筑 × 6 种子 = 36 次，构筑顺序与 `tests/t3m0_fullrun_baseline_test.gd` 的
  `BUILDS` / `SEEDS` 完全一致（B1 火系协同、B2 火焰剑+防御、B3 高盾光、B4 高盾暗、
  B5 无盾、B6 非火对照；种子 20261211–20261216）。
- bot 策略、回合预算、房间推进与 M0/M1 相同；只新增测试侧的随机源钉住与模式开关。
- 每局在 `_confirm_loadout()` 之后、进入任何战斗房之前，把
  `duel.shop_run_seed` 设为 `maxi(1, seed ^ 0x5A17)`，并用同一个派生值重建本局
  全部 `chest/event` 哨兵房的类型与冻结内容（生产 `duel_controller.gd:1297`
  的墙钟赋值不改）。房位、房数与战斗房池顺序仍由 `seed(seed)` 固定。

### 0.2 ACT2 固定战斗场景（跑之前冻结）

| 场景 | 房间资源 | 房型 | 说明 |
|---|---|---|---|
| N 普通 | `res://resources/rooms/a2_brute_dark.tres` | normal | ACT2 普通怪代表 |
| E 精英 | `res://resources/rooms/a2_elite_hexer_dark.tres` | elite | ACT2 精英机制代表 |
| B 幕底Boss | `res://resources/rooms/maze_whisperer.tres` | boss | ACT2 幕底 BOSS |

| 构筑 | 武器 | 角色 |
|---|---|---|
| F1 | fire_sword + flame_staff | 火系协同（试点主对象） |
| B2 | fire_sword + mace | 火焰剑＋防御武器 |
| N1 | iron_sword + battle_axe | 无火对照 |

种子：20261211–20261216（每个场景 × 每个构筑 = 6 次，共 54 场）。

固定项：入口 HP=100、护盾 0、金币 0、充能 0、状态空；护符/消耗品/技能同
`smoke_root` 的测试配装；每场只加载一个真实 ACT2 房间
（`ROOMS.clear(); append(room); start_room_data(room, 0, 0, false)`）；
停轮输入沿用 `smoke_root._play_one_turn` 的固定逐帧 bot；战斗随机流用 `seed(seed)`。
每场记录：胜负、剩余 HP、击杀回合、直接伤害、承伤、护盾段/回合、排定表现时长。
基线 = 当前 HEAD 权重；M2a 试点只改火焰剑权重，场景/种子/入口快照均不得调整。

## 1. A 组 · 复现不可复现问题

### A1 同驱动两次独立进程的差异

同一份 `tests/t3m0_fullrun_baseline_test.gd`（改动前，未钉住）在两个独立进程、各自
隔离 `APPDATA` 下各跑 36 次，取 `T3M0ROOM|` / `T3M0RUN|` 行对比：

```text
进程 A 行数：163 ROOM + 36 RUN = 199
进程 B 行数：161 ROOM + 36 RUN = 197
原始逐行 diff：376 行
去掉墙钟测量字段（settle ms）后仍 diff：226 行
36 个「构筑×种子」中，终局/已胜房/回合/planned/护盾/死亡点完全一致的只有 7 个，
其余 29 个不同
```

样例（B1 火系协同，seed 20261211；房间 1–2 相同，从第 4 房开始分叉）：

```text
A: room 4 elite 腐殖巨蠕 turns 2 planned 6.64s shield 0.42s dmg 227 taken 11 won
B: room 4 elite 腐殖巨蠕 turns 2 planned 5.42s shield 0.42s dmg 170 taken  9 won
A: room 6 elite 锈铁傀儡 turns 4 planned 12.91s shield 0.00s dmg 187 taken 65 won
B: room 6 elite 锈铁傀儡 turns 2 planned  6.00s shield 0.84s dmg  70 taken 45 lost
A: RUN rooms_won 7/25 turns 17 planned_run 52.22s death 8 酸蚀恶鬼
B: RUN rooms_won 5/25 turns 14 planned_run 37.98s death 6 锈铁傀儡
```

**特殊房布局确实由墙钟种子决定**。用同一战斗池随机流（`seed(777)`）、只改
`shop_run_seed` 派生值重建，两次结果的特殊房完全不同：

```text
T3M0PROBE|shop_seed 20280140|1:chest:acid_solvent,2:chest:reroll_scroll,3:event:coin_pact
T3M0PROBE|shop_seed 123442946|1:chest:frost_dagger,2:event:blood_pact,3:event:ember_pact
```

但仅钉住 `shop_run_seed` **不足以**复现：两进程 27/36 仍不同。进一步用
`T3M0GRID`（每房开局落子 + 符号带哈希）定位：同一 run 的房间 1 落子与
`build_strips` 结果完全一致、房间 1 战绩也一致，但房间 2 的符号带哈希已不同——
说明两进程在「房间 1 结算完成到房间 2 开局之间」消耗了数量不同的全局 RNG。
关闭战斗动画器后该漂移仍在，因此不是单一屏震调用；奖励/演出链路里仍有条件性的
`randf()/randi()` 消耗。测试驱动的处理见 B 组：在「本房结算后」与「进下一房前」
两个边界重播全局随机流，而不是逐个追条件分支。


### A2 跑局路径上的进程级随机源

| 来源 | 位置 | 影响范围 | 是否改战斗结果 | 处理 |
|---|---|---|---|---|
| `shop_run_seed = Time.get_ticks_msec()` | `duel_controller.gd:1297` | 特殊房 `special_rng` 播种 | 是（宝箱/事件类型与冻结内容） | 测试驱动钉住派生值并重建特殊房；生产赋值不改 |
| `_sfx_rng.randomize()` | `reel_system.gd:245` | 音效随机 | 否（只选音效） | 不动 |
| `rng.randomize()` | `career_system.gd:325`（`roll_unlock_candidates`） | 局外解锁候选 UI；跑局路径无调用方 | 否 | 不动 |
| `Time.get_ticks_msec()` | `run_journal.gd:56/173` | 日志时长 | 否（仅记录） | 不动 |
| `Time.get_ticks_msec()/usec()` | `run_telemetry.gd:87/92/151/156`、`combat_system.gd:361/370` | 墙钟/结算耗时测量 | 否（仅统计） | 对照时不计入逐行 diff |
| 全局 `randi()/randf()` | 战斗/奖励/gimmick/演出 | 一切战斗随机 | 是 | 测试已用 `seed(seed)` 固定 |
| **全局 RNG 的进程间消耗量不稳定** | 演出/奖励链路（`battle_animator` 屏震用全局 `randf`；奖励生成/掉落走全局 `randi/randf`） | 同一进程内会平移后续房间的全局流 | 是（间接） | 测试驱动在「本房结算后」「进下一房前」两个边界按派生种子重播全局流 |

结论：`shop_run_seed` 是唯一会改变**特殊房布局**的进程级种子，但只钉它不够——
全局 RNG 虽然由 `seed(s)` 起步，两进程在房间之间的消耗数量仍可能不同（演出/奖励
链路上的条件性 `randf/randi`；关闭战斗动画器后仍存在）。因此测试驱动额外在
每个房间的边界重播全局随机流（B 组），生产代码一行未改。

### A3 旧表作废说明

`t3m0_baseline_2026-11-28.md` 与 `t3m1_baseline_2026-11-28.md` 中的 36 次跑局表
（以及对应原始日志）是在 `shop_run_seed` 未钉住的条件下采集的**单次不可复现快照**：
同一份驱动在两个进程里会得到不同的特殊房类型/内容，进而改变金币、路线与死亡点。
旧数字保留用于历史对照，但**不再作为门槛或因果证据**；本文件的配对表取代之。

## 2. B 组 · 钉住方案（只改测试驱动）

`tests/t3m0_fullrun_baseline_test.gd`（配合 `tests/smoke_root.gd` 一个默认空钩子）：

- `_pin_special_rooms(duel, s)`：`duel.shop_run_seed = maxi(1, s ^ 0x5A17)`，
  断言等于预注册派生值；用 `RandomNumberGenerator.seed = shop_run_seed ^ 0x5A17`
  按 ROOMS 顺序重建每个 `chest/event` 房（同一 `used_events` 去重口径），
  其余房不动。打印 `T3M0PIN|...`（特殊房类型/内容）、`T3M0ROOMS|...`（完整房序列）、
  `T3M0GRID|...`（每房落子与三条符号带哈希），供跨进程逐行核对。
- **逐房重播全局随机流**（解决 A1 的第二个漂移源）：
  - 本房最后一击结算完成、奖励尚未生成时：`seed(_room_seed(room_index, 1))`；
  - 奖励结算完、进下一房前（`smoke_root._before_next_room` 钩子）：
    `seed(_room_seed(room_index + 1, 0))`。
  - 派生式：`abs((run_seed * 1103515245 + idx * 0x9E3779B1 + phase * 0x85EBCA77) % 2147483647) + 1`。
  - 首房沿用 `seed(s)` 后的建局流；因此同一 run 的两进程从房间 0 的落子到每房结局
    都一致。该策略只决定测试驱动的随机流，不改生产代码；M2a 试点必须使用同一驱动。
- `T3M0_MERGE=0` 关闭护盾合并（M0 表现路径），默认开启（M1）；
  仅测试开关，不改生产默认值。
- `T3M0_PROBE=1`：只打印两个 `shop_run_seed` 下的特殊房布局后退出，用于 A1 取证。

不修改：`duel_controller.gd:1297`、`run_setup.gd` 的播种公式、商店/特殊房体验、
护盾结算与合并表现、任何权重/构筑/种子。`smoke_root` 仅新增一个默认空钩子，
其它套件行为不变。

## 3. C 组 · 可复现验收

采集方式：三个独立进程、各自隔离 `APPDATA`，同一份驱动同一批 36 次：
merge 开 ×2（`m2a0_pin_on1.log` / `m2a0_pin_on2.log`）、merge 关 ×1（`m2a0_pin_off.log`）。
对比前统一抹掉墙钟字段（`settle`），其余逐字符比较。

### C1 两个独立进程、同一 36 种子

```text
ROOM + RUN 行：diff=0（202 行）
PIN（钉住断言 + 特殊房类型/内容）：diff=0（36 行）
ROOMS（完整房序列）：diff=0（36 行）
GRID（每房开局落子 + 三条符号带哈希）：diff=0（165 行）
```

逐房行、死亡房、已胜房数、planned、护盾段、回合数全部一致。跨进程可复现成立。

### C2 B5（无盾）/ B6（非火对照）在 merge 开/关下

merge 开与 merge 关的 B5+B6 全部 ROOM/RUN 行：**diff=0（69 行）**。
合并表现只作用于「本回合护盾 ≥2 格」的展示，这两个构筑不产生多格护盾，
因此开/关逐行完全一致，可作为噪声地板（期望差 = 0）。

### C3 护盾构筑（B1–B4）merge 开/关

| 构筑 | 配对房行数 | turns/dmg/taken/outcome 一致 | planned 差均值（开−关） | 护盾段差均值（开−关） |
|---|---:|---|---:|---:|
| B1 火系协同 | 29 | 是 | +0.246s | +0.246s |
| B2 火焰剑+防御 | 26 | 是 | +1.098s | +1.098s |
| B3 高盾光 | 31 | 是 | +0.081s | +0.081s |
| B4 高盾暗 | 22 | 是 | +0.573s | +0.573s |

36 个跑局的终局（已胜房数/回合/死亡房）与逐房直接伤害、承伤、胜负 0 不一致；
差异只出现在 planned 与护盾段（合并后多格护盾的等待被压成一次，护盾段缩短）。
`planned` 差与护盾段差数值相同，说明差异全部来自合并省下的护盾展示时长。
未触发「一旦结果字段不同即停下报告」的条件。

## 4. D 组 · ACT2 固定场景基线

驱动：`tests/t3m2a_act2_battle_test.gd`（3 场景 × 3 构筑 × 6 种子 = 54 场）。

同一驱动两个独立进程：**逐场行 diff=0（54 行）**，`T3M2A2|RESULT PASS (battles=54 fails=0)`。
（失败 HP 已在打印时钳为 0，避免负数干扰逐行对比。）

基线（当前 HEAD 权重；护盾段/回合 = 全场护盾段总和 ÷ 回合数）：

| 场景 | 构筑 | 胜/6 | 剩余HP均值 | 击杀回合中位数 | 直接伤害均值 | 承伤均值 | 护盾段/回合 | planned/场 |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| N 普通 | F1 火系协同 | 6/6 | 47.0 | 4.5 | 179.3 | 87.2 | 0.163 | 14.48s |
| N 普通 | B2 火焰剑+防御 | 1/6 | 3.5 | 8.5 | 177.7 | 158.2 | 0.312 | 23.55s |
| N 普通 | N1 无火对照 | 6/6 | 49.3 | 4.5 | 244.3 | 84.3 | 0.000 | 14.02s |
| E 精英 | F1 火系协同 | 6/6 | 90.0 | 5.5 | 196.5 | 16.0 | 0.154 | 18.11s |
| E 精英 | B2 火焰剑+防御 | 6/6 | 92.8 | 11.5 | 231.0 | 7.2 | 0.342 | 38.40s |
| E 精英 | N1 无火对照 | 6/6 | 87.8 | 4.0 | 271.8 | 19.7 | 0.000 | 13.05s |
| B 幕底Boss | F1 火系协同 | 6/6 | 66.7 | 12.0 | 357.3 | 65.0 | 0.160 | 37.12s |
| B 幕底Boss | B2 火焰剑+防御 | 6/6 | 80.0 | 26.5 | 486.3 | 56.2 | 0.301 | 71.97s |
| B 幕底Boss | N1 无火对照 | 6/6 | 67.2 | 11.5 | 558.3 | 77.2 | 0.000 | 32.26s |

读数要点：本场景集下 B2（火焰剑+防御）在普通场景 6 场只赢 1 场、剩余 HP 3.5，
且承伤 158.2 高于直接伤害；F1 与 N1 同场景均 6/6 且剩余 HP 接近（47.0 vs 49.3），
护盾段/回合仅约 0.16。M2a 试点只改火焰剑权重，上线后用同一驱动重跑本表对照。

## 5. E 组 · 配对基线与噪声地板

merge 关 = M0 表现路径，merge 开 = M1。同一批 36 次、同一钉住策略下的配对表：

| 构筑 | 平均已胜房 关/开 | 平均回合 关/开 | planned/局 关/开 | 护盾段/局 关/开 | planned 降幅 |
|---|---:|---:|---:|---:|---:|
| B1 火系协同 | 5.00 / 5.00 | 15.0 / 15.0 | 47.83s / 46.64s | 5.11s / 3.92s | 2.5% |
| B2 火焰剑+防御 | 4.33 / 4.33 | 23.3 / 23.3 | 74.15s / 69.39s | 12.88s / 8.12s | 6.4% |
| B3 高盾光 | 5.50 / 5.50 | 14.8 / 14.8 | 45.45s / 45.03s | 3.78s / 3.36s | 0.9% |
| B4 高盾暗 | 3.67 / 3.67 | 16.8 / 16.8 | 52.30s / 50.20s | 6.58s / 4.48s | 4.0% |
| B5 无盾 | 5.00 / 5.00 | 13.2 / 13.2 | 38.36s / 38.36s | 0.00s / 0.00s | 0.0% |
| B6 非火对照 | 5.00 / 5.00 | 14.5 / 14.5 | 40.08s / 40.08s | 0.00s / 0.00s | 0.0% |

死亡房序号（每构筑 6 个种子，关 → 开）：

| 构筑 | merge 关 | merge 开 |
|---|---|---|
| B1 火系协同 | [6, 8, 5, 6, 6, 5] | [6, 8, 5, 6, 6, 5] |
| B2 火焰剑+防御 | [4, 6, 4, 6, 6, 6] | [4, 6, 4, 6, 6, 6] |
| B3 高盾光 | [8, 6, 5, 8, 6, 6] | [8, 6, 5, 8, 6, 6] |
| B4 高盾暗 | [5, 6, 4, 4, 5, 4] | [5, 6, 4, 4, 5, 4] |
| B5 无盾 | [6, 8, 4, 8, 6, 4] | [6, 8, 4, 8, 6, 4] |
| B6 非火对照 | [8, 6, 4, 6, 6, 6] | [8, 6, 4, 6, 6, 6] |

逐局差分布（开 − 关，36 对）：

```text
won      mean +0.000  median +0.000  min +0.000  max +0.000  非零 0/36
turns    mean +0.000  median +0.000  min +0.000  max +0.000  非零 0/36
planned  mean -1.412  median -0.840  min -6.300  max +0.000  非零 22/36
shield   mean -1.412  median -0.840  min -6.300  max +0.000  非零 22/36
终局不一致（won/turns/死亡房）：0
```

噪声地板：B5/B6 跨模式逐行 diff=0（C2），即本测量链路在「无多格护盾」时
期望差恰为 0；不用估计值。护盾构筑的 paired 差只落在 planned/护盾段，
降幅 0.9%–6.4% 是合并省下的展示时长，不是战果变化。M2a 试点判读时：
won/turns/死亡房/dmg/taken 的任何偏移都不能归因于噪声；planned 差需超过
B5/B6 的 0 地板且结合护盾段解释。

## 6. 未改动清单

生产随机源与赋值时机、商店/特殊房体验、护盾结算与合并表现、权重、`base`、
牌谱/签名条件、频率区间、构筑、种子、bot 强度、`presentation_skip` 默认值均未改；
仅新增测试驱动与证据文档。4:4 试点在 §7 记录为**否决并已回退**，当前权重仍为 5:3。

## 7. T3-M2a 4:4 试点记录（2026-11-28，否决并回退）

### 7.1 唯一改动

`resources/weapon_templates/fire_sword.tres`：`ember_ward` 5.0→4.0、`fire_slash` 3.0→4.0
（总权重 8 不变），`mechanism_summary` 同步为 4/4。未改 `base_power`、稀有度、命中率、
暴击、`status_*`、牌谱/签名、区间、种子、构筑、ACT2 场景。试点数据采集完毕后权重已回退，
`git diff` 为空（文件与 HEAD 逐字节一致）。

前置复跑（未改权重时）：官方门禁与入库值逐字一致（W01 26.9 / W02 22.8 / W03 22.8 /
W03b 20.3 / W04 17.2，SIG 27.3 / 8.6，`PATTERNSAMPLE|RESULT PASS (checks=48 fails=0)`）；
ACT2 54 场与入库 `diff=0`；36 跑局 439 行 `diff=0`。

### 7.2 官方门禁（试点后，原始行）

```text
PATTERNSAMPLE|RESULT PASS (checks=48 fails=0)
PATTERNSAMPLE_B|RESULT PASS (checks=6 fails=0)
  [样板] 烈焰共鸣[中频高潮]：组成率中位 32.1%（34.3%/30.8%/34.1%/32.1%/31.7%）｜每 3.1 回合一次｜触发率中位 32.1%｜多命中 0
  [样板] 霜封连携[中频高潮]：组成率中位 24.0%（24.1%/24.0%/23.7%/23.8%/24.9%）｜每 4.2 回合一次｜触发率中位 24.0%
  [样板] 黎明圣辉[组合高潮]：组成率中位 16.3%（15.8%/16.7%/15.8%/17.8%/16.3%）｜每 6.1 回合一次｜触发率中位 16.3%
  [样板] 毒爆连携[中频高潮]：组成率中位 22.9%（23.0%/24.1%/20.2%/21.3%/22.9%）｜每 4.4 回合一次｜触发率中位 22.9%
  [样板] 毒爆连携（毒后）[中频高潮]：组成率中位 18.4%（18.4%/18.5%/19.9%/18.3%/17.0%）｜每 5.4 回合一次｜触发率中位 18.4%
PATTERNSIG|SIG_W01_FIRESWORD|触发率 27.6%|每 3.63 回合|种子 27.4%/27.6%/27.9%/27.3%/28.8%
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 9.5%|每 10.53 回合|种子 9.5%/7.7%/8.7%/9.8%/10.2%
PATTERNSIG|RESULT DEVIATION (checks=2 in_band=0 out_of_band=2)
```

W01 32.1% 落在硬门禁 18%–33% 内（距上沿 0.9pp），W02/W03/W03b/W04 均在各自带内。

### 7.3 W07 探针与门禁冲突

```text
PH3FREQ|W07 强化燃刃|组成率 20.7%|每 4.84 回合|种子 17.9% / 21.3% / 20.7% / 21.1% / 19.0%
PASS  W07 组成率中位 20.7% 落在 18.0%–33.0%
PASS  W07 每 4.84 回合一次落在 3.0–5.5
PASS  E4 W07 频率回到迁移前 ±3pp（前 20.4%，后 20.7%）
FAIL  E4 W01 频率回到迁移前 ±3pp（前 26.8%，后 31.7%）
PH3FREQ_AB|RESULT FAIL (checks=14 fails=2)
```

W07 结构与频率正常（`ember_ward` 仍是 flame 盾，未改）；但 `PH3FREQ_AB` 的 E4 是
「状态迁移前后无漂移」探针，任何火焰剑权重上调都会让它按设计失败（W01 +4.9pp）。
该套件是 smoke 第 64 步的硬步骤，因此 4:4 下 smoke 不可能 ALL GREEN，
除非修改 E4 的迁移前常量/容差——属于本任务禁止的「改区间顶门禁」。

### 7.4 ACT2 54 场配对（pre 5:3 → post 4:4）

| 场景 | 构筑 | 胜/6 | 剩余HP均值 | 击杀回合中位 | 直接伤害均值 | 承伤均值 | 盾段/回合 | planned/场 |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| N | F1 | 6→6 | 47.0→43.5 | 4.5→4.0 | 179.3→185.2 | 87.2→83.3 | 0.163→0.117 | 14.48→13.36s |
| N | B2 | 1→4 | 3.5→24.8 | 8.5→7.0 | 177.7→210.0 | 158.2→128.5 | 0.312→0.280 | 23.55→18.81s |
| N | N1 | 6→6 | 49.3→49.3 | 4.5→4.5 | 244.3→244.3 | 84.3→84.3 | 0→0 | 14.02→14.02s |
| E | F1 | 6→6 | 90.0→90.0 | 5.5→5.0 | 196.5→190.0 | 16.0→13.5 | 0.154→0.147 | 18.11→16.20s |
| E | B2 | 6→6 | 92.8→93.7 | 11.5→8.0 | 231.0→246.0 | 7.2→7.5 | 0.342→0.321 | 38.40→29.42s |
| E | N1 | 6→6 | 87.8→87.8 | 4.0→4.0 | 271.8→271.8 | 19.7→19.7 | 0→0 | 13.05→13.05s |
| B | F1 | 6→6 | 66.7→76.2 | 12.0→10.5 | 357.3→361.5 | 65.0→50.0 | 0.160→0.155 | 37.12→32.38s |
| B | B2 | 6→6 | 80.0→69.5 | 26.5→23.0 | 486.3→486.3 | 56.2→52.5 | 0.301→0.295 | 71.97→67.83s |
| B | N1 | 6→6 | 67.2→67.2 | 11.5→11.5 | 558.3→558.3 | 77.2→77.2 | 0→0 | 32.26→32.26s |

双方均胜的配对剩余 HP 差（post−pre）中位：N F1 0、N B2 +55（n=1）、E F1 0、
E B2 0、B F1 0、B B2 **−5.5**；N1 全 0。胜负变化仅 3 例，全部为 B2 普通 LOSE→WIN
（seed 20261211/20261214/20261216）。

B2 普通场景逐种子（pre→post）：

```text
seed 20261211: LOSE→WIN  hp 0→50  turns 9→5  dmg 208→230  taken 155→94
seed 20261212: WIN→WIN   hp 21→76 turns 7→6  dmg 204→236  taken 137→68
seed 20261213: LOSE→LOSE hp 0→0   turns 7→7  dmg 188→188  taken 167→167
seed 20261214: LOSE→WIN  hp 0→3   turns 9→7  dmg 160→244  taken 168→140
seed 20261215: LOSE→LOSE hp 0→0   turns 8→8  dmg 146→140  taken 161→163
seed 20261216: LOSE→WIN  hp 0→20  turns 9→7  dmg 160→222  taken 161→139
```

### 7.5 36 跑局配对（pre 5:3 → post 4:4，merge 开）

| 构筑 | 平均已胜房 | 平均回合 | planned/局 | 护盾段/局 | 死亡房 post |
|---|---:|---:|---:|---:|---|
| B1 火系协同 | 5.00→4.83 | 15.0→13.7 | 46.64→42.58 | 3.92→3.08 | [6,8,4,6,6,5] |
| B2 火焰剑+防御 | 4.33→4.33 | 23.3→19.8 | 69.39→58.25 | 8.12→6.65 | [6,6,4,6,6,4] |
| B3 高盾光 | 5.50→5.50 | 14.8→14.8 | 45.03→45.03 | 3.36→3.36 | 不变 |
| B4 高盾暗 | 3.67→3.67 | 16.8→16.8 | 50.20→50.20 | 4.48→4.48 | 不变 |
| B5 无盾 | 5.00→5.00 | 13.2→13.2 | 38.36→38.36 | 0→0 | 不变 |
| B6 非火对照 | 5.00→5.00 | 14.5→14.5 | 40.08→40.08 | 0→0 | 不变 |

逐局差（post−pre）：won 中位 0（非零 3/36，min −2/max +2）；turns 中位 0（非零 9/36）；
planned 均值 −2.534s（非零 9/36）；死亡房序号配对 n=36 中位 0、均值 −0.03。
**死亡房提前 2 / 推迟 1**：B1 seed 20261213 5→4、B2 seed 20261216 6→4；
推迟 B2 seed 20261211 4→6。

### 7.6 固定回合表（C5）

```text
5:3  F1 火焰剑双火|盾格 12|planned 25.98s|护盾段 2.94s|占比 11.3%
4:4  F1 火焰剑双火|盾格  4|planned 28.48s|护盾段 1.68s|占比  5.9%
其余 L1/D1/N1 两轮逐项相同
```

方向符合预期（盾格变少、护盾段下降），但不足以抵消 D3 与门禁冲突。

### 7.7 判读与结论

- D1 内容：ACT2 直接伤害 F1 普通/幕底上调、精英 −6.5；B2 三个场景上调；击杀回合中位不增。
  混合，未触发单点否决。
- D2 ACT2：胜率不降（B2 普通 1→4，其余持平）；双方均胜剩余 HP 配对中位除幕底 B2 的
  −5.5 外均为 0。方向上“不下降”成立但有负向单点。
- D3 完整跑局：**失败**——B1 平均已胜房 5.00→4.83（不得下降）；
  死亡房提前 2 > 推迟 1（要求提前数 ≤ 推迟数）。
- D4 频率：官方 W01 32.1% 在 18%–33% 内，未越界。

结论：按任务通过标准判**不通过**。两项硬性理由：① D3 平均已胜房下降且死亡房提前多于推迟；
② 4:4 使 smoke 第 64 步 `PH3FREQ_AB` 的 E4 W01 硬失败，无法在不修改既有门禁常量的前提下
ALL GREEN。权重已回退到 5:3，**不推广**到其余武器（尤其 6 把 0.70 光/暗武器需另案）。
若评审认为 E4 迁移探针不适用于有意的权重试点，应另案调整探针口径后重新试点，执行方不自行改门禁。

### 7.8 口径限制（必须随数字引用）

- 36 跑局是**逐房重播随机流的受控基线**，不是生产分布：每房边界按派生种子重播全局 RNG，
  用于跨进程可复现比较；绝对胜负/死亡点不代表真实玩家路径。
- ACT2 是**固定快照探针**：入口 HP=100、金币/充能/护盾 0、状态空、单房加载，且沿用
  `smoke_root` 的测试配装（治疗/净化消耗品、guard/sharp 护符、recovery/magic_bolt 技能）；
  绝对胜率不代表真实入口与完整构筑，只用于同场景配对比较。
- 频率数字中官方门禁只认 `pattern_sample_run_test`；`PH3FREQ_AB` 是迁移前后探针，
  其 E4 常量固化于迁移前（896fb6a），与权重试点不是同一口径。

## 8. E4 拆分与火签名 C1 阶梯（2026-11-28 晚）

### 8.1 E4 拆分（两处断言）

`tests/t3_phase3_freq_ab_test.gd`：

- 默认模式 = **内容频率门禁**，对照 `BASELINE_CONTENT`，±3pp；
  `SD_MIGRATION_GUARD=1` = **迁移守卫**，对照原 `PRE`（896fb6a），±3pp。
- `BASELINE_CONTENT`（A1 于 HEAD 2306add 实测冻结）：
  W01 **26.9**（官方门禁值，按裁决固定）、W02 **23.5**、W04 **15.8**、
  W05 **37.3**、W07 **20.4**。不得为通过试点调整。
- A1 原始行：

```text
[样板] 烈焰共鸣[中频高潮]：组成率中位 26.9%（26.4%/27.8%/26.9%/30.4%/25.1%）｜每 3.7 回合
PATTERNSIG|SIG_W01_FIRESWORD|触发率 27.3%|每 3.66 回合
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 8.6%|每 11.65 回合
PH3FREQ|W01 烈焰共鸣|组成率 26.8%|每 3.73 回合
PH3FREQ|W02 霜封连携|组成率 23.5%|每 4.26 回合
PH3FREQ|W04 黎明圣辉|组成率 15.8%|每 6.32 回合
PH3FREQ|W05 暗影处刑|组成率 37.3%|每 2.68 回合
PH3FREQ|W07 强化燃刃|组成率 20.4%|每 4.90 回合
```

- 两处断言均按模式选表：`_run` 内 W01/W02/W04/W05/W07 循环，以及
  `_report_ab` 内第二处 W01；非目标项保护一项未删。
- `run_smoke` 不设环境变量，只跑默认内容门禁；迁移守卫需显式运行。

验收（HEAD，5:3）：

```text
默认：PASS  E4 内容基线 W01/W02/W04/W05/W07 ±3pp（实测 26.8/23.5/15.8/37.3/20.4）
      PH3FREQ_AB|RESULT PASS (checks=14 fails=0)
守卫：PASS  E4 迁移守卫 W01/W02/W04/W05/W07 ±3pp（实测均等于迁移前值）
      PH3FREQ_AB|RESULT PASS (checks=14 fails=0)
```

### 8.2 火签名 C1：路径形式 0.0% 的成因

首次 C1 把第三条件写成
`{"source": "res://resources/weapon_templates/fire_sword.tres"}`，官方门禁实测
`SIG_W01_FIRESWORD` **0.0%**。原因不是概率，而是语义：`PatternMatcher` 的
`source` 条件按**来源 id**严格比较（武器 = 资源名 `fire_sword`，技能 =
`skill:<资源名>`），完整路径只存在于卡片字段 `source_path`，条件从不匹配路径。
`pattern_matcher.gd` 的注释已改为 id 语义；`pattern_contract_3slot_test` 新增
A6 契约 8 条并全绿：

```text
PASS  A6 武器卡 + source 传完整路径 → 不命中（source 只认 id）
PASS  A6 武器卡 + source 传 "fire_sword" → 命中
PASS  A6 技能卡 + source 传 "skill:<技能名>" → 命中
PASS  A6 技能卡 + source 传完整技能路径 → 不命中
PASS  A6 无来源牌（essence_fire/gold/miss/trash）不命中 source 条件 ×4
PAT3SLOT|RESULT PASS (checks=24 fails=0)
```

### 8.3 C1（id 形式）采用

第三条件改为 `{"source": "fire_sword"}`，其余字段不动。官方门禁原始读数：

```text
PATTERNSIG|SIG_W01_FIRESWORD|触发率 20.3%|每 4.92 回合|种子 21.6%/19.3%/18.8%/20.3%/20.8%
PATTERNSIG|SIG_W01_FIRESWORD|入带（15%–25%）
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 8.6%|每 11.65 回合|种子 8.1%/8.6%/9.8%/9.2%/7.3%
  [样板] 烈焰共鸣[中频高潮]：组成率中位 26.9%（26.4%/27.8%/26.9%/30.4%/25.1%）
PATTERNSAMPLE|RESULT PASS (checks=48 fails=0)
PATTERNSIG|RESULT DEVIATION (checks=2 in_band=1 out_of_band=1)
```

判定：目标签名 20.3% 落在 15%–25%；W01 26.9% 同时通过官方 18%–33% 与内容门禁
26.9±3pp（Δ0.0）→ **采用 C1，不测 C2**。

采用后回归：

- `PH3FREQ_AB` 默认内容门禁：`PASS (checks=14 fails=0)`（五项实测 26.8/23.5/15.8/37.3/20.4）；
- `SD_MIGRATION_GUARD=1` 迁移守卫：`PASS (checks=14 fails=0)`（五项均等于迁移前值）；
- 两套探针下 `PH3FREQ|SIG_W01_FIRESWORD` 均为 20.3%（入带），焚世法杖 9.2%（仍越界）；
- 36 跑局：与 5:3 基线逐局一致（won/turns/planned/shield/死亡房差值全 0）；仅
  B1 seed 20261211 房间 2 直接伤害 148→146，房间胜负与整局结果不变；
- ACT2 54 场：胜率/剩余 HP/击杀回合/承伤 0 变化；F1 直接伤害小幅下降
  （N 179.3→178.5、E 196.5→195.5、B 357.3→355.0），B2/N1 不变；
- `pattern_matcher_test` 的手工火焰剑牌把燃烧牌来源改为 `fire_sword`，使 A/B/C
  三条条件各分配到一张不同牌（断言与 +30%/燃烧+1 检查未删），`PATTERNMATCH|RESULT PASS (checks=166 fails=0)`；
- 全量 smoke：`SMOKE|RESULT PASS (checks=2848 fails=0)`、`LOGCHECK: OK (66 files)`、
  `DEV: 1`（采用签名后从 2 降到 1）、`[smoke] RESULT: ALL GREEN`。

### 8.4 结论与范围

- 采用 C1；签名资源保留 id 形式 `{"source":"fire_sword"}`，不兼容路径。
- 焚世法杖（SIG_W01_FLAMESTAFF 8.6%/9.2%）仍是**独立欠账**；火焰剑签名定稿
  不等于两条火签名全部定稿。

### 8.5 2026-11-29 source 显示修复与焚世法杖 S 阶梯

显示修复（`6af9167 fix(ui)` / `2e54355 test(contract)`，纯显示）：

- `PatternMatcher.describe_condition` 新增 `source` 分支：武器 id → 读
  `weapon_templates/<id>.tres` 的 `weapon_name`，`skill:<id>` → 读 `skills/<id>.tres`
  的 `buff_name`；带 `kind="damage"` 追加「伤害」；解析失败固定「指定来源牌」，
  不回退「任意牌」。`solve_rule` / `_card_satisfies` / source 匹配语义未改。
- `ComboCatalog._condition_text` 仅 `flame`→「火焰」、`blade`→「刀刃」，其余类别原文；
  `card_desc` 优先级不变。
- 面板实测（真实 `_condition_text`）：火焰剑签名 `火焰 + 火系伤害 + 火焰剑牌`，
  焚世法杖签名 `火焰 + 炎爆 + 火系伤害`；均无「任意牌」。火焰剑第三条
  `{"source":"fire_sword"}` 无 `kind`，故不带「伤害」后缀（燃烧牌也能顶）。
- 契约测试 `PAT3SLOT|RESULT PASS (checks=44 fails=0)`：两条签名完整文案、
  5 组牌 × 2 签名真值表（改动前后逐项一致）、source id 命中/完整路径不命中、
  blade/projectile 类别映射反例。
- 官方门禁复跑与改前一致：`SIG_W01_FIRESWORD 20.3%`（入带）、
  `SIG_W01_FLAMESTAFF 8.6%`（越界）、W01 组成率中位 26.9%；
  `PH3FREQ` 内容门禁 W01 26.8% vs 基线 26.9%（Δ−0.1pp），四条 W 不变；
  `PATTERNMATCH 166/0`。
- 全量 smoke：`SMOKE|RESULT PASS (checks=3112 fails=0)`、`LOGCHECK: OK (66 files)`、
  `DEV: 1`、`ALL GREEN`。

焚世法杖 S 阶梯（官方 `pattern_sample_run_test`）：

- S1 `[E,B,B]`：触发率 **12.3%**（8.16 回合/次；种子 12.3/12.1/12.8/12.6/10.3）。
  旧 S2′ 读数（与 S1 逐种子相同）**作废**，不能作为 S2′ 生效或拒绝的证据。
- S2′ 复验（`tests/t3_s2_staff_rule_test.tscn`，2026-11-29）：
  - 运行时规则（经 `DuelController._pattern_system.get_pattern` 读取，与实盘同一份
    资源）为 `{"all":[E, B, {"any":true}]}`，第三条恰为 `{"any":true}`，
    与磁盘 `match_rule` 行一致；文件 sha256 `08c9edb9…cf07f`（981 字节）。
  - 决定性手牌 `[flame_special, flame_special, fire_slash]`：直接匹配
    S1 false / S2′ true；真实 grid 牌卡同上。
  - 实际牌谱链：该手牌**不匹配 W01 基础牌谱**（W01 要求两张火系伤害武器牌，
    该手牌只有一张），`pattern_weapon` 为空，签名查询不会发生。
    能过 W01 的样本 `[flame_special, fire_slash, fire_slash]` 在链上正常触发
    `SIG_W01_FLAMESTAFF`，证明规则确已生效。
  - 因此官方门禁域内 W01 已保证两张火伤，S1 与 S2′ 逻辑等价（都只取决于炎爆
    是否在场），逐种子必然相同；这不是加载/还原链故障——原规则 8.6%→S1 12.3%
    已证明规则改变确实被加载。复跑 S2′ 同读数 **12.3%**（种子与 S1 完全相同）。
- 结论：S2′ 在官方门禁下与 S1 不可区分，读数 12.3% 仍 <15%，不满足采用条件；
  `sig_flame_staff.tres` 已还原原规则（`git diff` 空），未提交 `feat(pattern)`。
  若需给 S2′ 独立读数，必须另案调整验证口径（如非 W01 域直接测量或放宽 E），
  本批不做。期间火焰剑 20.3% 入带、W01 26.9%、DEV 仍为 1，焚世法杖继续欠账。

### 8.6 2026-11-29 焚世法杖 5:2→5:3 单变量试点（未采用，已回退）

改动：仅 `resources/weapon_templates/flame_staff.tres` 的炎爆符号权重 2.0→3.0
（余烬迸发 5.0 不变，总权重 7→8），`mechanism_summary` 同步「炎爆（3权重）」。
其余武器、牌谱/签名条件、区间、容差、种子、构筑一律未动。

基线（改动前，同 HEAD）：官方 W01 26.9 / FS 20.3 / STAFF 8.6 / W02 22.8 /
W03 22.8 / W03b 20.3 / W04 17.2，DEV 1；PH3FREQ 两模式 `PASS (14/0)`，W07 20.4；
36 跑局与 ACT2 与入库配对基线仅相差已记录的 C1 效应（B1 seed 20261211 房2
dmg 148→146；F1 直接伤害小幅下降），终局/回合/胜负/剩余 HP 全同。

试点后（官方 `pattern_sample_run_test`）：

```text
PATTERNSIG|SIG_W01_FIRESWORD|触发率 19.8%|每 5.06 回合|种子 21.3%/19.8%/19.9%/18.8%/18.8%
PATTERNSIG|SIG_W01_FIRESWORD|入带（15%–25%）
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 10.6%|每 9.45 回合|种子 10.2%/11.0%/10.4%/13.5%/10.6%
PATTERNSIG|SIG_W01_FLAMESTAFF|越界-既有偏差（15%–25%）
```

- W01 组成率中位 25.3%（18%–33% 内）；W02 23.7 / W03 22.6 / W03b 19.8 /
  W04 16.8（均在各自带内）；`PATTERNSAMPLE|RESULT PASS (checks=48 fails=0)`。
- PH3FREQ 默认与迁移守卫两模式：W01 24.8%（内容门禁 Δ−2.1pp、迁移守卫
  26.8→24.8，均 ±3pp 内）、W07 20.1%（18%–33% 内），两模式
  `PH3FREQ_AB|RESULT PASS (checks=14 fails=0)`。
- 焚世法杖签名虽从 8.6% 升到 10.6%，仍低于 15% 下沿 → **目标签名硬门禁失败**。
  按 E2 立即回退 5:2（`git diff` 空），未采用、未执行 B、未加护盾/减伤/回血补偿；
  DEV 仍为 1。频率硬门禁先失败，故 D 组 36 跑局/ACT2 生存复测未执行
  （基线已在改动前确认与入库一致），不把未测写成通过。
- 结论：焚世法杖负债未收口；两条火签名仍只有火焰剑在带内。焚世法杖后续方案
  （B 4:3 / C 保留欠账 / 其它）须按本轮实测另案裁决，不得自动执行。

### 8.7 2026-11-29 焚世法杖签名 E 条件改为余烬迸发（采用）

改动：仅 `resources/patterns/sig_flame_staff.tres`，精确符号条件
`flame_special.tres` → `ember_spark.tres`，其余两条件与 effect/绑定/优先级冻结：

```text
{"all":[{"symbol_category":"flame","kind":"damage"},
        {"sym":"res://resources/symbols/ember_spark.tres"},
        {"kind":"damage","source_element":"fire"}]}
name = "烈焰共鸣·余烬展开"
desc = "焚世法杖签名：余烬迸发＋另一张火系伤害牌展开；余烬迸发不进其它牌谱"
card_desc 保持为空（由 describe_condition 渲染）
```

官方 `pattern_sample_run_test` 试算（改动后）：

```text
PATTERNSIG|SIG_W01_FIRESWORD|触发率 20.3%|每 4.92 回合|种子 21.6%/19.3%/18.8%/20.3%/20.8%
PATTERNSIG|SIG_W01_FIRESWORD|入带（15%–25%）
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 15.3%|每 6.52 回合|种子 15.3%/16.6%/15.3%/15.1%/15.8%
PATTERNSIG|SIG_W01_FLAMESTAFF|入带（15%–25%）
PATTERNSAMPLE|RESULT PASS (checks=48 fails=0)
PATTERNSAMPLE_B|RESULT PASS (checks=6 fails=0)
PATTERNSIG|RESULT PASS (checks=2 in_band=2 out_of_band=0)
```

改动前同 HEAD 基线：W01 26.9 / FS 20.3 / STAFF 8.6，`PATTERNSIG|RESULT DEVIATION
(in_band=1 out_of_band=1)`。W01 组成率 26.9%（26.4/27.8/26.9/30.4/25.1），内容门禁
Δ0pp；W02 22.8 / W03 22.8 / W03b 20.3 / W04 17.2 不变。

PH3FREQ 两模式（默认 / `SD_MIGRATION_GUARD=1`）读数一致：W01 26.8%、
W02 23.5%、W04 15.8%、W07 20.4%，`PH3FREQ_AB|RESULT PASS (checks=14 fails=0)`。

契约与回归：

- `pattern_contract_3slot_test`：`PAT3SLOT|RESULT PASS (checks=47 fails=0)`，
  面板文案「火焰 + 余烬迸发 + 火系伤害」；新规则真值表 6 组写死：
  双 ember_spark true、ember_spark+fire_slash true、无 ember_spark false、
  含余烬壁垒 false、含 flame_special false、三张 ember_spark false。
- `pattern_matcher_test`：`PATTERNMATCH|RESULT PASS (checks=166 fails=0)`；
  焚世法杖优先签名的样板手牌改用 ember_spark。
- `t3_s2_staff_rule_test`：`T3S2|RESULT PASS (checks=14 fails=0)`；正面链按运行时
  精确符号构造（现为 ember_spark），S1/S2′ 直接匹配历史断言保留。
- 36 跑局：202 行中仅 8 行差异（4 对，全部在 B1 火系构筑的房间伤害/回合）：
  seed 20261211 房2 dmg 146→153、房5 turns 2→3/dmg 76→142、房6 taken 84→49/
  turns 3→2，seed 20261212 房1 dmg 88→78；胜负、已胜房、死亡房、死亡房号
  36/36 全同（已胜房均值 4.75 不变，死亡房均值 5.75 不变，死亡房 Δ 全部为 0）。
- ACT2 54 场：胜负 49/54 不变；配对剩余 HP 中位 0（−33…+17），击杀回合中位 0
  （−8…+2），整体回合中位 8→7、剩余 HP 中位 72 不变；变化全部来自 F1 火系
  构筑（13 对），B2 逐种子不变。无生存退化。
- DEV 由 1 收口为 0。全量 smoke：`[smoke] RESULT: ALL GREEN`、
  `LOGCHECK: OK (66 files)`、`[smoke] DEV: 0 (signature out-of-band)`。

### 8.8 2026-11-29 焚世法杖签名文案修正（纯展示）

只改 `sig_flame_staff.tres` 的两个展示字段：

```text
desc      = "焚世法杖签名：火斩＋余烬迸发＋火系伤害展开；需搭配提供火斩的武器"
card_desc = "火斩＋余烬迸发＋火系伤害"
```

`match_rule` / effect_id / effect_params / name / priority / tier 未动。规则行文本
（不含 `match_rule = ` 前缀）sha256 改前改后均为
`405ebfb589117b1bb53f2ef55c3d38cab00f3cc497875667c1f369ff95cdf2f1`。

面板（真实 `ComboCatalog._condition_text`，card_desc 优先）：
`火斩＋余烬迸发＋火系伤害`，不含「无属性」「任意牌」「炎爆」；
`PAT3SLOT|RESULT PASS (checks=49 fails=0)`。

官方门禁与改前逐字一致：

```text
PATTERNSIG|SIG_W01_FIRESWORD|触发率 20.3%|每 4.92 回合|种子 21.6%/19.3%/18.8%/20.3%/20.8%
PATTERNSIG|SIG_W01_FLAMESTAFF|触发率 15.3%|每 6.52 回合|种子 15.3%/16.6%/15.3%/15.1%/15.8%
PATTERNSIG|RESULT PASS (checks=2 in_band=2 out_of_band=0)   → DEV 0
```

PH3FREQ 两模式不变（W01 26.8 / W02 23.5 / W04 15.8 / W05 37.3 / W07 20.4，
`RESULT PASS (14/0)`）；全量 smoke ALL GREEN、LOGCHECK OK、DEV 0。

- 风险：STAFF 15.3% 仅高于 15% 下沿 0.3pp。后续任何火系武器/符号/命中/牌谱
  改动都必须重新官方复测两条火签名。

### 8.9 2026-11-29 W05 / W06 HEAD 探针（只测不改）

口径：`w05_w06_probe_test`，真实转轮带、每列随机取一格、5 固定种子×1200 轮，
组成率中位数为报告值；每次测量前重置全局种子（`build_strips` 洗带用全局
`randi()`），保证 HEAD 与候选是同一批带子的配对比较。**这是探针，不是
`pattern_sample_run_test` 官方覆盖项，不写入任何门禁断言。**

W05（`night_scythe + abyss_staff`）：

```text
W56PROBE|W05|HEAD|组成率 36.5%|每 2.74 回合|种子 38.1% / 36.5% / 35.3% / 35.2% / 37.0%
W56PROBE|W05|CAND|组成率 18.3%|每 5.45 回合|种子 18.8% / 16.7% / 18.8% / 16.9% / 18.3%
```

候选 = 三张暗系武器伤害牌（第三条件也加 `kind=damage/source_element=dark`）。
**只测不采用**：候选规则仅临时替换运行时实例，测完立即还原（测试内断言
`JSON.stringify` 与保存值一致），资源未落盘、未提交候选。HEAD 36.5% 仍 >33%。
现有 `PH3FREQ` 同构筑同种子读数为 37.3%/2.68，差异来自套件顺序下的全局洗带
状态，两者都 >33%，不互相替代。

W06（两组分别登记，不取平均）：

```text
W56PROBE|W06|A 铁剑+钉锤|组成率 31.4%|每 3.18 回合|种子 31.4% / 32.3% / 34.1% / 30.5% / 30.2%
W56PROBE|W06|A 铁剑+钉锤|STATS|触发手牌 1901|含非无元素武器牌 0（0.0%）|三张同一把武器 432（22.7%）
W56PROBE|W06|B 铁剑+战斧|组成率 37.1%|每 2.70 回合|种子 37.2% / 37.1% / 35.0% / 35.3% / 38.3%
W56PROBE|W06|B 铁剑+战斧|STATS|触发手牌 2194|含非无元素武器牌 0（0.0%）|三张同一把武器 583（26.6%）
```

- A 组 31.4% 在 18%–33% 内；B 组 37.1% 超 33%。历史 36.44% 缺少可核对的
  当前构筑证据，**不作为 HEAD 值或差值基准**。
- 额外统计原始计数：两组“含非无元素武器牌”均为 0/N——两组构筑只含无元素
  武器，第三格由非无元素牌顶替的情况在这两个构筑里不会出现；真值表另行证明
  第三格**允许**非无元素武器牌。
- “三张全部来自同一把武器”：A 432/1901（22.7%）、B 583/2194（26.6%）。

真值表（`W06` 资源规则，全部通过）：

```text
T1 两张无元素伤害（同一把武器）+ 非无元素武器牌 → 命中（第三格不要求无元素）
T2 三张无元素伤害全部同一把武器 → 命中（单一来源可触发）
T3 两张无元素伤害 + 金币 / MISS / 废铁 → 不命中（第三格必须是武器牌）
W06 effect_params 仍声明 min_sources=2（死参数保留，未删除）
W56PROBE|TRUTH|来源未校验（第三格只要求 source_kind=weapon）；min_sources 未生效
```

`min_sources` 在 `scripts/` 下无任何引用：匹配器不读取 `effect_params`，故
T2 的单一来源仍命中；本轮未删该参数，也未改 W05/W06 的 desc / match_rule /
effect_params / 武器权重。`W56PROBE|RESULT PASS (checks=8 fails=0)`。

判读：W05 超标来自规则第三格为“任意武器牌”且暗系伤害牌供给充足；三张暗伤
候选可把它压到 18.3%，但要不要收紧属于语义裁决，本轮不采用。W06 两组分裂：
纯双伤害武器（铁剑+战斧）37.1% 超标，掺防御牌（铁剑+钉锤）31.4% 在带内；
`min_sources` 从未生效意味着“至少两个来源”只是文案承诺，是否实现同样延后
裁决。

全量 smoke：`[smoke] RESULT: ALL GREEN`、`LOGCHECK: OK (66 files)`、
`[smoke] DEV: 0 (signature out-of-band)`；本探针不改生产文件，W05/W06 资源
`git diff` 为空。
