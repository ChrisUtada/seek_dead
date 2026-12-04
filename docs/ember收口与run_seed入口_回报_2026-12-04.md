# ember 议题收口 · BOSS 相位审计 · run_seed 入口 · 回报（2026-12-04）

> 仓库：`E:\YID\seek_dead`（Godot 4.7，起点 HEAD `ca0b641d`）
> 范围：① 撤销 ember 议题并登记测量缺口；② 9 个 BOSS 相位只读审计与处置；③ 生产侧 `forced_run_seed` 入口与探针改造；④ 全量验收。
> 未做：不改任何技能/BOSS 数值；不为降 skipped 给 BOSS 加新行为；不改 run_seed 默认（不设时仍随机）；不 push。

---

## ① ember 议题收口（只改文档）

### 结论

**撤销「ember 稳定偏低」，维持 `base_power=18`，不再扩样本。**

探针固定房 `a2_brute_dark` 的敌人为 `dark`，元素克制关系为：

| 技能 | 元素 → dark | 倍率 | 单次命中基础伤害 |
|---|---|---:|---:|
| ember | fire → dark | ×1.0（中性） | 18 |
| blight | poison → dark | ×1.5（克制） | 27 |
| holy_sear | light → dark | ×1.5（克制） | 27 |

毒 / 光在暗房里天然多 50% 克制收益，跨元素横向对照被污染。「补回 8.5」不是状态补偿的功劳，而是克制白送。元素干净的对照只有 `ember vs flame_mark`（同为火、同乘区），差值恰为 10 点 `base_power` 设计档位——「用状态换直伤」，属预期行为。

### 文档改动

| 文件 | 改动 |
|---|---|
| `docs/H-Step5_数值复核结论_2026-12-03.md` | 顶部新增 2026-12-04 最终裁决；新增 §16：撤销 ember 议题、测量缺口（探针未控克制）、APPDATA 口径差异 |
| `docs/Seek_Dead_统一设计基线与总体进度_2026-11-22.md` | 删除 P2「H-Step 5 数值调整」待办；新增 2026-12-04 复核记录；未完成清单 `序列内 3 + 序列外 6` → `序列内 2 + 序列外 4`；§24.4 同步 |

### 测量缺口（登记，不修）

- H5 探针固定房 `a2_brute_dark` 未控制元素克制；跨元素横向对照不可比。后续强度评估必须改中性房（`element=none`）或只做同元素对照。
- DoT 仍是二等指标；6 种子与 12 种子中位不可混算。

### 纪律沉淀

已写入 `docs/Seek_Dead_统一设计基线与总体进度_2026-11-22.md` §6 第 20 条：**跨元素数值对照必须先控元素克制**。要点是「先问倍率，再问数值」，且扩样本救不了偏置的对照——这条比修十个技能更值钱。

---

## ② 9 个 BOSS 相位审计

只读代码审计，未修改任何 gimmick。三问：① 有无 HP 阈值分阶段逻辑；② 周期型还是相位型；③ smoke_root 的相位断言是否本就不适用。

| BOSS | gimmick 脚本 | 有 HP 相位逻辑 | 机制类型 | 缺字段 = 缺设计？ | 处置 |
|---|---|---|---|---|---|
| 冰封铁瓮 | `rust_armor_gimmick` | 无 | 周期型（每 3 回合叠甲/冻结） | 是 | 免检 |
| 呓语教徒 | `whisper_lock_gimmick`（`phase2_hp_ratio=0`） | 无（参数 0，单阶段） | 周期型（每 3 回合锁列） | 是 | 免检 |
| 天平审判官 | `compulsion_rule_gimmick` | 有 P2（HP<50%） | 周期律法 + P2 | `_phase2` 已有；`_phase3` 无设计 | 免检 P3 |
| 无名虚空 | `emotional_vacuum_gimmick` | 有 P2（HP<50%） | P2 相位 | `_phase2` 已有；`_phase3` 无设计 | 免检 P3 |
| 碎裂石像鬼 | `glass_cannon_gimmick` | 无 | 周期型（反弹/展开交替） | 是 | 免检 |
| 茧居石雕 | `cocoon_cycle_gimmick` | 无 | 周期型（每 4 回合开合） | 是 | 免检 |
| 躁怒元素使 | `bipolar_phase_gimmick` | 有 P2（HP<50%） | P2 相位 | `_phase2` 已有；`_phase3` 无设计 | 免检 P3 |
| 迷宫低语者 | `whisper_lock_gimmick`（`phase2_hp_ratio=0.5`） | 有 P2（HP<50%） | 周期锁列 + P2 | `_phase2` 已有；`_phase3` 无设计 | 免检 P3 |
| 酸蚀恶鬼 | `acid_bomb_gimmick` | 无 | 周期型（挂毒/爆炸） | 是 | 免检 |

**审计结论：不存在「有相位逻辑但缺字段」的 BOSS。** 所有缺失字段都对应「设计上本就没有该 HP 相位」。因此按工单 2.2② 处置：不补字段、不加行为。

### smoke_root 处置

- 新增显式免检清单 `PHASE_HP_EXEMPT`：按 BOSS 名 + 字段 + 设计说明登记 14 条合法缺口。
- 探针逻辑改为：字段缺失/为零时，**在清单内才 SKIP，清单外一律 FAIL**；`ratio>0` 但无对应标志位也改为 FAIL。
- `skipped` 断言改为「等于清单长度」（运行时统计 `_phase_exempt_total()`），不再硬编码独立常量。
- 清单长度 = **14**；`checks` 仍为 **3476**（判定口径，见下）。

### 顺带修正：checks 打印口径

原先 `EXPECTED_CHECKS=3476` 与打印 `checks=3478` 恒差 2（两条 meta 断言自身被计入 `_checks`）。本轮改为：

- 在两条 meta 断言前捕获 `gate_checks`，用它做收敛断言；
- 结果行改为 `checks=3476 total_checks=3478`，`checks` 即「参与收敛判定的 checks 数」，与常量同口径。

---

## ③ run_seed 入口

### 实现

| 位置 | 改动 |
|---|---|
| `scripts/battle/duel_controller.gd` | 新增 `forced_run_seed: int = -1`；`_reset_run_state` 优先取它，-1 仍取 `Time.get_ticks_msec()`；随后用 `shop_run_seed` 重播 Draft RNG |
| `scripts/reward/draft_composer.gd` | 新增唯一派生规则 `RUN_SEED_DERIVE_XOR=0x2B7F`、`derive_run_seed()`、`reseed_from_run()` |
| `tests/smoke_root.gd` | 三局只设 `forced_run_seed`；删除 `_pin_special_rooms` / `SPECIAL_PIN_XOR` |
| `tests/h5_control_skills_probe_test.gd` | 改设 `forced_run_seed`；删除 `duel.shop_run_seed = s ^ 0x5A17` |
| `tests/i7_full_flow_driver.gd` | 改设 `forced_run_seed`；删除 `_pin_special_rooms`，只读取记录特殊房 |

生产默认（`forced_run_seed=-1`）仍每局取墙钟，跨进程随机；派生规则只存在于产品代码。

### 验收三条

**① 同 `forced_run_seed`，两个独立进程同构筑 → 特殊房 / Draft 候选 / 宝箱逐一相同（PASS）**

`PROBE_SEED=12345`，两个独立进程、各自空 APPDATA：

```text
PROBE|forced=12345|shop_seed=12345
PROBE|SPECIAL|1:chest:res://resources/charms/ward_charm.tres,2:event:blood_pact,3:event:coin_pact
PROBE|DRAFT_SEED|6982
PROBE|DRAFT0|seed_edge_polish,perk_hoard,weapon_acquire_fire_sword
PROBE|DRAFT1|control_slow_ramp,weapon_acquire_fire_sword,sym_effect_axe_slash
PROBE|DRAFT2|perk_regen,sym_effect_axe_slash,control_slow_ramp
```

两次输出逐字相同。

**② 不设（默认）→ 两进程结果不同（PASS）**

两次 `PROBE_SEED=-1`：

```text
# 进程 1
PROBE|forced=-1|shop_seed=3150
PROBE|SPECIAL|1:chest:...acolyte_blade.tres,2:chest:...greater_heal_potion.tres,3:chest:...ice_gun.tres
PROBE|DRAFT_SEED|10033
# 进程 2
PROBE|forced=-1|shop_seed=2985
PROBE|SPECIAL|1:event:coin_pact,2:event:ember_pact,3:chest:...recaster_storm.tres
PROBE|DRAFT_SEED|8406
```

**③ 反向：DraftComposer 改回裸 `randi()` → ① 必红；已还原（PASS）**

临时停用 `reseed_from_run` 调用（DraftComposer 仍是构造期裸 `randi()`）。同 `forced_run_seed=12345` 两进程：

```text
# 进程 1
PROBE|SPECIAL|1:chest:...ward_charm.tres,2:event:blood_pact,3:event:coin_pact
PROBE|DRAFT_SEED|1087210118
PROBE|DRAFT0|sym_weight_iron_slash,control_trash_reroll,perk_spare
# 进程 2
PROBE|SPECIAL|1:chest:...ward_charm.tres,2:event:blood_pact,3:event:coin_pact
PROBE|DRAFT_SEED|93332677
PROBE|DRAFT0|circuit_triple_echo,perk_spare,control_trash_reroll
```

特殊房仍一致（由 `shop_run_seed` 派生），但 Draft 种子与候选逐项漂移 → ① 失败。验证后已还原 `reseed_from_run`。

### 4.4 APPDATA 差异结论

不隔离 APPDATA（读取真实档案副本）单跑 `smoke_root`：

| 档案状态 | checks（判定口径） | 结果 |
|---|---:|---|
| 隔离 / 空档案 | 3476 | PASS |
| 真实档案（含 6 件回路） | 3021 | FAIL（仅覆盖收敛断言） |
| 真实档案但清空 `circuit_inventory` / `circuit_equipped` | 3476 | PASS |

**根因是档案依赖，不是 run_seed 未覆盖**：`CircuitSystem.restore_for_run()` 每局从大厅存档恢复回路，`RewardSystem._owned_reward_ids()` 把已拥有回路计入 Draft 过滤，候选池随档案变化 → 战后成长/物品与回合数变化。已登记进 `docs/H-Step5_数值复核结论_2026-12-03.md` §16.3 与 `smoke_root.gd` 头注释；闸门继续强制隔离 APPDATA，未强行对齐。

---

## ④ 全量验收

命令：

```text
run_smoke.bat --full "D:\Godot\Godot_v4.7-stable_win64.exe\Godot_v4.7-stable_win64_console.exe"
```

原始结尾：

```text
...（步骤 1–49 全部 ok）...
[49/94] Pattern flow baseline: stop-then-settle / no post-settle swap window / single settle entry ...
  ok
[50/94] Pattern sample run: builds x 300 rounds trigger rate / 1000-round composition rate / three enemy tiers ...
（进程在此被系统因内存不足终止）
```

**如实说明**：本轮全量**未跑完**。`run_smoke.bat --full` 已执行到 49/94，全部 `ok`；第 4 步 `smoke_root` 已 PASS（`checks=3476 total_checks=3478 fails=0 skipped=14`），随后在第 50 步（`pattern_sample_run`）被 Claude Code 后台任务管理器因系统内存不足终止。这不是命令失败，也不能据此宣称 `ALL GREEN`。按系统要求未自行重启全量；待用户要求时再跑。

为验证 ②/③ 合并后的最终重构（免检清单抽到 `tests/boss_phase_exempt.gd`），另行单跑 `smoke_root`（隔离 APPDATA）：

```text
PASS  覆盖收敛：checks 恒为 3476（本次 3476）
PASS  合法跳过 = 免检清单长度（14，本次 14；清单外多一条即红）
SMOKE|RESULT PASS (checks=3476 total_checks=3478 fails=0 skipped=14)
EXIT=0
```

---

## 提交清单

1. `docs: 撤销 ember 调整议题（探针元素偏置）与测量缺口登记` — 3 个文档
2. `test(boss): 9 个周期型 BOSS 相位审计与处置` — `tests/boss_phase_exempt.gd` + `tests/smoke_root.gd` 的免检/断言部分
3. `feat(battle): run_seed 入口，Draft RNG 由 run_seed 派生` — `duel_controller.gd` + `draft_composer.gd`
4. `test(probe): 探针改用 forced_run_seed` — `smoke_root.gd` 的 forced 迁移部分（同一个文件，拆成两次提交）+ `h5_control_skills_probe_test.gd` + `i7_full_flow_driver.gd`

说明：`smoke_root.gd` 同时承载 ② 的免检清单与 ③ 的 forced_run_seed 迁移，按 hunk 拆入第 2、4 条；第 2 条提交时刻的树仍用旧的 `_pin_special_rooms`，可独立运行，不引用尚不存在的 `forced_run_seed`。

（按工单要求分开提交；不 push；本回报文档随第 1 条一并提交。）
