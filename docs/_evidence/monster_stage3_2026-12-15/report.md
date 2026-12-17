# 全怪物体系 · 阶段 3 · ACT3 12 普通重做（2026-12-15）

> 起点 `HEAD = 66f62780`；阶段 3 首轮收口见 §8 提交列表。
> 2026-12-16 复核修复（只动 `void_echo` 本只）：虚空回响 ATK 20→10（HP 160 与 `echo_full` 机制不变）；
> 重跑 ACT3 12 只双口径、重钉 W12BAND ACT3 cells（带仍 3–6 / 中位 5.0）、重钉 T3K E1 快照哈希、
> 重跑 legacy full 121；void_echo 真实 110 HP 死亡 90.0%→0.0%，`hard_fail` 全部清零。
> 本单只改 ACT3 普通 12 只；ACT1、ACT2、ACT3 精英、常规 BOSS、最终 BOSS、玩家侧全部冻结。
> 数值一律改 `RoomData` 覆盖值/机制参数，不整体乘 HP/ATK，不乘阶段 0 effective HP。
> 数据/口径声明：`tests/data/act3_stage3_policy.json`（首笔提交 `406edb47`）；
> 实测读数：`tests/data/act3_stage3_measured.json`。

## 0 结论

- ACT3 12 普通 S3 击杀中位全部 **>2**（硬线通过）：旧 3.5–6.0 → 新 **3.0–6.0**；
  其中 8 只 5–6 回合（辉铁 4、深渊 6、熔壳 6、黑曜 6、霜语 5、圣辉 5、毒针 3、诡匠 4、
  湮灭 5、坍缩 6、裂界 3、虚空 6）；方向 5–8 仅作方向不硬卡，4 只落在 3–4 回合。
- 真实 110 HP 口径（2026-12-16 复核修复后）：**12/12 为 0 死亡、0 软狂暴、320/320 通关**；
  虚空回响 ATK 20→10 后 40/40 WON、0 死亡（最小出场 HP 31；净损中位 79 HP / 71.82%），
  原先 90.0% 死亡硬失败已清零，`hard_fail` 无触发项；未改玩家侧、未改其余 11 只。
  12 只真实净损全部高于 8–16% 方向参考带（18.18%–71.82%，记录为「高伤短命/超带」，
  方向性不硬卡；无一只低于 8%）。
- 主动降厚三只（毒针群蝠 900→520 / 霜语术士 550→380 / 裂界游魂 478→360）均落实，
  未追加第二套补偿机制；K 断言以 `target_hp` 硬守住「不得把 HP 加回」。
- ACT3 普通唯一 W12BAND 重钉：按修复后新读数重选后仍为 **3–6 / 中位 5.0**
  （带宽 3 ≤ 3；12/12 落带，±1 覆盖全部 100% ≥ 80%，无新增例外）；
  修复前阶段 3 首轮 ACT3 普通行/带/cells 只读归档在 `archive_act3_bands_pre_voidfix.json`，
  阶段 0 旧 ACT3 普通行/带/cells 只读归档在 `archive_act3_bands.json`，均不并行生效。
  ACT1/ACT2/BOSS 行、带、cells 逐字段不变；例外表仍为 2 条（余烬傀儡、圣盾守关）。
- 12 只逐只机制参数/数值落地，无新增复合声明（ACT3 复合拍 0）；三拍规则 12 只 9 拍运行时全过；
  三列可操作；血锁 lint 硬失败；ACT3 allowlist 放行 0 条。
- 三条必须变红的反例均实测红：加回三只主动降厚 HP → K 红 6 条；
  ACT3 违规 + allowlist 放行 → lint 红 3 条；S3 中位改 1 仍宣称达标 → K 红 1 条。
- 证据：本目录 `raw/`（双口径 6 构筑 × god/real，61 配置；本次按同预注册种子重跑 ACT3
  12 只 S3 双口径，并重跑 `void_echo` 其余 5 构筑双口径后替换对应行）、`baseline_61.json`、
  `anomalies.json`（48 条，新增裂界游魂「核心机制未兑现」1 条）、`manifest.json`、
  `archive_act3_bands.json`、`archive_act3_bands_pre_voidfix.json`、`negative/`、`a2_node/`、`report.md`。

## 1 口径声明（§1）

`tests/data/act3_stage3_policy.json`：

- 标准口径 S3（6 构筑主口径），玩家 110 HP，种子 2001–2020；
- **ACT3 普通 S3 击杀中位不得 ≤2（硬线）**；方向 5–8 只作方向，不硬卡；
- 高爆发例外只在「击杀来自伤害结算、标准 S3 之外构筑、真实净损进参考带或写明理由」时允许；
  本单未使用高爆发例外；`median_exceptions` 为空（无中位 ≤2 只数）；
- 真实净损参考带 8–16%，仅方向性；死亡 / 无法操作 / 无通关样本写入 `hard_fail`
  （2026-12-16 复核修复后 12 只全部 0 死亡、0 软狂暴、真实通关样本 320/320，`hard_fail` 无触发项；
  修复前的虚空回响 90% 死亡记录见 §2 注 3 与 §7）；
- 禁止：整类乘 HP/ATK 倍数、锁血/复活/伤害上限、换种子/删样本、改玩家侧系统、
  以大幅加 HP 越过中位 ≤2 硬线、给毒针/霜语/裂界追加第二套补偿机制；
- 每只怪物三种杠杆（新增真实机制窗口 / 小幅 HP 护甲调整 / 降 HP 同时提 ATK 或机制）之一，
  落表见 `monsters`；主动降厚名单 `high_hp_thinning.configs` = 毒针/霜语/裂界，
  `target_hp` = 520 / 380 / 360。

## 2 ACT3 12 普通

| config | 怪物 | HP(旧→新) | ATK(旧→新) | 装甲(旧→新) | 机制（阶段 3） | S3中位(旧→新) | ±1覆盖 | 真实净损HP | 净损% | 死亡% | 落带 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| a3_brute_light | 辉铁蛮兵 | 140→161 | 8→8 | 0→0 | 首拍自弱 ×0.5→×0.75；A H A 不变 | 4.0→4.0 | 100.0% | 39.0 | 35.45 | 0.0 | 是 |
| a3_brute_none | 深渊蛮兵 | 115→145 | 8→8 | 20→24 | 入场 24 甲；H A；破甲延后下一次重击一拍 | 6.0→6.0 | 100.0% | 51.0 | 46.36 | 0.0 | 是 |
| a3_bulwark_fire | 熔壳壁垒 | 170→170 | 4→8 | 20→24 | HP×1.00；入场 24 甲；有甲首次受击灼烧 +1，破甲停止 | 6.0→6.0 | 100.0% | 61.0 | 55.45 | 0.0 | 是 |
| a3_bulwark_none | 黑曜壁垒 | 170→170 | 4→8 | 15→20 | HP×1.00；入场 20 甲；每 4 拍补 10 甲；护甲转重击上限 +40%→+50% | 6.0→6.0 | 100.0% | 44.0 | 40.0 | 0.0 | 是 |
| a3_caster_ice | 霜语术士 | 550→380 | 11→11 | 0→0 | 主动降厚；每 3 拍冻结 2 列；下一拍直接攻击 ×1.25 | 5.0→5.0 | 100.0% | 54.0 | 49.09 | 0.0 | 是 |
| a3_striker_light | 圣辉游侠 | 210→190 | 6→9 | 0→0 | 每 3 拍重击；护盾穿透 25%→35% | 5.0→5.0 | 100.0% | 48.0 | 43.64 | 0.0 | 是 |
| a3_swarm_poison | 毒针群蝠 | 900→520 | 3→7 | 0→0 | 主动降厚；双段 60%×2、每段挂毒 1 不变；未追加第二套机制 | 4.0→3.0 | 100.0% | 20.0 | 18.18 | 0.0 | 是 |
| a3_trickster_dark | 深渊诡匠 | 206→190 | 12→12 | 0→0 | 每 3 拍第 1 拍吸能 -2→-3，当拍仍是直接攻击 | 5.0→4.0 | 100.0% | 63.0 | 57.27 | 0.0 | 是 |
| annihilation_apostle | 湮灭使徒 | 175→190 | 10→12 | 0→0 | 每 4 拍 250% 重击与自损 3% 不变；重击真实预告 | 5.0→5.0 | 100.0% | 65.0 | 59.09 | 0.0 | 是 |
| collapsing_core | 坍缩星核 | 195→185 | 7→7 | 0→0 | HP<40% 易伤 2 回合；易伤期攻击 +30%→+40% | 6.0→6.0 | 100.0% | 41.0 | 37.27 | 0.0 | 是 |
| riftsoul_wanderer | 裂界游魂 | 478→360 | 20→20 | 0→0 | 主动降厚；保留同调，宣告拍直接攻击，失败收益无效但不追加重击 | 3.5→3.0 | 100.0% | 46.0 | 41.82 | 0.0 | 是 |
| void_echo | 虚空回响 | 117→160 | 18→20→10 | 0→0 | 每 4 拍完整重复上一拍直接攻击；上一拍非攻击则普攻 | 5.0→6.0 | 100.0% | 79.0 | 71.82 | 0.0 | 是 |

> 注 1：旧值取 `archive_act3_bands.json` 旧 ACT3 普通行；新值取 `tests/data/monster_band_final.json`
> 本次重钉后的 ACT3 普通行。±1 覆盖 12/12 为 100%；无 median_exceptions。
> 注 2：主动降厚三只 HP 只降不升；毒针/霜语/裂界未追加第二套补偿机制（裂界仅保留既有同调口径，
> 且宣告拍直接攻击/失败不追加重击在 L 组正反例覆盖）。`riftsoul_wanderer` 在 S3 神口径 3 回合被击杀
> （40/40），`anomalies.json` 新增 1 条「核心机制未兑现（循环含干扰拍但 >50% 场次未落地）」——
> 属 S3 杀太快导致 attune 未及执行，非接线缺失（A/B/C/I/L 正反例均覆盖）；只登记不硬删。
> 注 3：真实 110 HP 死亡（2026-12-16 复核修复后）：12/12 为 0.0%、0 软狂暴；
> 虚空回响修复前 90.0% 死亡（旧 77.5%；阶段 3 首轮 ATK 20 时 40 场 4 WON/36 LOST，
> 死亡意图 heavy 33 / attack 3）→ 仅将本只 ATK 20→10（HP 160 与 echo_full 机制不变）后
> 40 场 40 WON/0 LOST、全部 6 回合、最小出场 HP 31、治疗 30；试测 ATK 12/11 仍 30/40 死亡
> （低血改抢防御符号、拖到 7 拍被重击），ATK 10 是实测 0 死亡边界。未改玩家侧/其余 11 只、
> 未加血锁/复活/伤害上限、未加 HP。
> 注 4：净损：12 只 18.18%–71.82%，全部高于 8–16% 方向参考带；记录为「高伤短命/超带」，
> 不硬卡，不改玩家侧。死亡/无法操作/无通关样本中：无「无法操作」；12 只均 0 死亡且有真实
> 通关样本（320/320 通关）；`hard_fail` 无触发项。

机制正/反例（`tests/act3_mechanic_test.gd` A–L 组，**PASS checks=509 fails=0**）：

| 怪物 | 机制 | 正例 | 反例（主动反制/未满足条件） |
|---|---|---|---|
| 辉铁蛮兵 | 首拍自弱 ×0.75；A H A | B/C 首拍与第二轮首拍 ×0.75 | L 眩晕打断首拍伤害 0；非首拍重击不自弱 |
| 深渊蛮兵 | 24 甲；H A；破甲延后下一次重击 | B/C 破甲后第 3 拍延后、第 4 拍兑现 | L 未破甲第 3 拍重击不延后 |
| 熔壳壁垒 | 24 甲；有甲首次受击灼烧 +1 | B/C 同回合只 +1、下回合再次触发 | L 主动破甲后不再触发灼烧 |
| 黑曜壁垒 | 20 甲；每 4 拍补 10 甲；甲转重击上限 +50% | B/C 25 甲重击 +50%、5/9 拍补甲 | L 主动破甲后重击无护甲加成 |
| 霜语术士 | 每 3 拍冻结 2 列；下一拍直接攻击 ×1.25 | B/C 冻结与下一拍 ×1.25（第一/第二轮） | L 清净解除冻结；非冻结下一拍不追击 |
| 圣辉游侠 | 每 3 拍重击 35% 穿透 | B/C 穿透 0.35 与双扣；L 穿透直击 HP 扣减 | L 普通拍无穿透，由护盾完全吸收 |
| 毒针群蝠 | 双段 60%×2；每段毒 1 | B/C 双段值与 2 层毒；L 双段扣血与 2 层毒 | L 清净清零中毒；非双段拍不附毒 |
| 深渊诡匠 | 每 3 拍第 1 拍吸能 -3，当拍直接攻击 | B/C 5→2→0；L 吸能拍仍攻击并扣血 | L 非吸能拍不扣；提前释放后不为负 |
| 湮灭使徒 | 第 3 拍 250% 重击；自损 3% | B/C 250% 值、自损 30、落地 970 | L 自损不致死（钳 1 HP）；非重击拍不自损 |
| 坍缩星核 | HP<40% 易伤 2 回合、攻击 +40% | B/C 阈值与易伤期重击 ×1.4 | L HP>40% 不触发；易伤结束回基准 |
| 裂界游魂 | A A T；同调宣告拍直接攻击；失败不追加重击 | B/C/I/L 宣告值=ATK、实伤=ATK、挂约束 | L 净化抵消约束；宣告后下一拍普攻不追加重击 |
| 虚空回响 | 第 4 拍完整重复上一拍直接攻击；非攻击则普攻 | B/C/H/L 直接攻击复制与真实扣血 90 | L 上一拍非攻击退化普攻且不落干扰；H 覆盖全部非直接类型 |

## 3 全局规则 / 三拍 / allowlist

- **复合拍**：ACT3 12 只 `compound_intents` 均未声明（J 组实测 0 只）；无新增复合声明。
- **三拍规则**：普通任意连续 3 拍至少 2 拍直接/复合；J 组 12 只各跑 9 拍运行时
  `rhythm_violation("normal")` 全空；静态 lint 全过。
- **三列可操作 / 血锁**：无血锁（`hp_floor=-1`）；无三列同时不可操作违规；
  J 组冻结+注废+锁轮反例与留一列/冻结两列正例通过。
- **allowlist**：`tests/data/monster_rule_allowlist.json` `entries=[]`（ACT3 0 条）；
  `smoke_lint._rule_check` 对 `act>=1 and act<=3` 直接硬失败，不再走放行；
  note 更新为「ACT1/ACT2/ACT3 均不允许放行，阶段 5 保持清空」并保留 JSON schema 校验。

## 4 真实 110 HP 口径 / A2 / Run D

- 真实 110 HP（S3，node 实际节点×中档 ria）12 只共 320 场（2026-12-16 复核修复后全量重跑）：
  **320 WON / 0 LOST**；12 只均 0 死亡、0 软狂暴；虚空回响 40 WON / 0 LOST（40 场全部 6 回合，
  34 场出场 31 HP、6 场出场 76 HP；`softrage_pct` 全 0）。真实净损字段独立命名：
  `net_hp_capped_med` / `net_pct_med`，未用 1M HP `damage_taken` 冒充净损；
  净损 HP 中位 20.0–79.0，净损 18.18%–71.82%，全超 8–16% 方向带（见 §2 注 4）。
- 样本（`raw/s3_real_actall.json`）：
  - `a3_swarm_poison seed=2001 node=2 ria=4`：`entry_hp=110 exit_hp=90 net_hp_loss=20 hp_max=110 turns=3 terminal=WON`；
  - `a3_caster_ice seed=2001 node=3 ria=5`：`entry_hp=110 exit_hp=58 net_hp_loss=52 hp_max=110 turns=5 terminal=WON`；
  - `riftsoul_wanderer seed=2001 node=3 ria=5`：`entry_hp=110 exit_hp=66 net_hp_loss=44 hp_max=110 turns=3 terminal=WON`；
  - `void_echo seed=2002 node=3 ria=5`：`entry_hp=110 exit_hp=31 net_hp_loss=79 hp_max=110 turns=6 terminal=WON`。
- A2 含成长存活（`a2_node/`，20 种子 × 3 幕、node、110 HP、固定策略，一次进程）：
  合计死亡 58/60、A 0/60、B 23/300（7.7%）、三房均不死 47/300、三房均未治疗 178/300
  （阶段 2 为 176/300）、CAP 5；ACT2/ACT3 死亡均 20/20。**A2 仍为预期红，只记录不阻塞**；
  与阶段 2 逐项对照见 `a2_node/a2_node.md`。本次复核修复只改 `void_echo` ATK，未重跑 A2，
  `a2_node/` 保留阶段 3 首轮读数（不阻塞；后续如需 A2 逐项对齐可单独重采）。
- Run D（legacy seed=404，rooms=25，`terminal=WON_GAME`，`total_turns=230`；
  node seed=404，rooms=28，`total_turns=284`）：真实非作弊通关样本存在，无僵持/无法操作/无法死亡；
  原始读数见 `raw/` 与 `run_smoke.bat --quick` 的 smoke_root 输出（`res://tests/smoke_root.tscn`）。

## 5 双口径重测 / W12BAND（§4）

- 夹具：阶段 0 `monster_manifest.tscn` 生成 `manifest.json`（61 PASS，`MONSTERMANIFEST|RESULT PASS
  (total=61 normal=36 elite=12 boss=12 final=1 fails=0)`）；`monster_baseline_probe.tscn`
  跑 6 构筑 × god/real 共 12 个 raw JSON；S3/S4 种子 2001–2020、其余 3001–3010 预注册，不增删。
- 汇总：`python -I -X utf8 tools/monster_stage0_report.py ...`；
  `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0`，
  `STAGE0VERIFY|RESULT PASS`（与阶段 0/1/2 同一夹具 12 个 JSON）；
  `baseline_61.json` / `anomalies.json` 48 条（阶段 2 为 47；新增 `riftsoul_wanderer`
  核心机制未兑现 1 条，见 §2 注 2）；无新增零伤害干扰/软狂暴/异常血牛。
- W12BAND 重钉（只 ACT3 普通；2026-12-16 复核修复后二次重钉）：
  - ACT3 normal 修复前带 3–6 / 中位 5.0 → 按修复后新读数重选后仍为 **3–6 / 中位 5.0**
    （带宽 3 ≤ 3，12/12 怪物落带，±1 覆盖 100% ≥ 80%），**无新增例外**；
    `tests/data/monster_band_exceptions.json` 仍为 2 条（余烬傀儡、圣盾守关），非本单范围未动；
  - ACT3 新 cells：base 中位 5.0 / 净损 43.64% / 死亡 0%；build 中位 6.0 / 37.27% / 0%；
    operation 中位 5.0 / 净损 50.91% / 死亡 0%（真实击杀中位 5.0）；
    修复前 operation cells（51.82% / 死亡 22.5% / 真实中位 4.0）随旧行/cells 只读归档；
  - 合并工具 `tools/monster_stage3_merge.py`：硬断言非 ACT3 普通的行/带/cells/例外逐字段不变，
    修复前阶段 3 首轮 ACT3 普通行/带/cells 只读归档 `archive_act3_bands_pre_voidfix.json`，
    阶段 0 旧归档仍保留在 `archive_act3_bands.json`，输出 `STAGE3MERGE|RESULT PASS`；
  - 活跃唯一数据 `tests/data/monster_band_final.json`；`tests/data/act3_stage3_measured.json`
    由 `tools/monster_stage3_summary.py` 抽取（按 `policy.median_exceptions` 盖章
    `median_exception/exception_reason`，并检查主动降厚 target_hp），供 K 组读取。

## 6 测试与反例（§5）

- `tests/act3_mechanic_test.tscn`：**PASS checks=509 fails=0**（A–L；J 复合/三拍/allowlist，
  K 口径/实测读数/12 行/主动降厚目标 HP/中位硬线/真实通关样本，L 12 只正反例）；
- `tests/normal_trait_test.tscn`：PASSED 418 / FAILED 0（辉铁 ×0.75、黑曜 25 甲 +50%、
  霜语冻结后下一拍 ×1.25、圣辉 35% 穿透、诡匠 -3、坍缩 +40%）；
- `tests/w12_band_contract_test.tscn`：PASS（checks=1328 fails=0；measure_source 接受 stage3）；
- `tests/act1_mechanic_test.tscn`：PASS 335/0；`tests/act2_mechanic_test.tscn`：PASS 429/0；
  `tests/smoke_lint.gd`：PASSED 1662 / FAILED 0；
- `tests/t3k_intent_profile_test.tscn`：PASS 27/0，E1 快照重钉
  `168a2c9e...f7cfa` → `04ce810f...c514`（2026-12-16 因 `void_echo` ATK 20→10 重钉；
  rooms 61 / archetypes 21 / probes 75 / chars 28280；两次独立进程读数一致）；
- 三条必须变红的反例（日志在 `negative/`）：
  1. `1_hp_restore_thinning.log`：临时把毒针/霜语/裂界三只 `.tres` 的 HP 加回旧值
     900/550/478（模拟“加 HP 过 >2 线”）→ K 读数与资源不一致与「主动降厚不得加回 HP」
     各 3 条，`ACT3M|RESULT FAIL (checks=509 fails=6)`；已还原；
  2. `2_act3_allowlist.log` + `.err`：临时把辉铁循环改成 `jam,lock,attack` 并写入 allowlist →
     `FAIL ACT3 不允许放行：每三拍直接攻击规则`、`循环无连续强控`、
     `放行清单条目已过期/未命中`，`PASSED 1661 / FAILED 3`；已还原；
  3. `3_policy_median_1.log`：临时把毒针群蝠 `turn_med` 改 1.0 仍标达标 →
     `FAIL K 毒针群蝠 标准 S3 中位 >2（实测 1.00，例外=false）`，
     `ACT3M|RESULT FAIL (checks=509 fails=1)`；已还原。
- 全量 smoke（隔离 APPDATA，`run_smoke.bat`，2026-12-16 复核修复后）：
  - `--quick`（legacy）：`SMOKE|RESULT PASS (checks=4240 total_checks=4242 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - `--quick --release`（node）：`SMOKE|RESULT PASS (checks=5892 total_checks=5894 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - `--full`（legacy 121）：在文档 HEAD `09aa9d51`（代码/测试含 `0899ad1c` + `a8ed38af`）前台单条
    重跑（2026-12-17T19:49:18）：
    `SMOKE|RESULT PASS (checks=4240 total_checks=4242 fails=0 skipped=13)` /
    `LOGCHECK: OK (120 suite logs + 1 assertion steps)` /
    `[smoke] recorded last --full: 09aa9d51 at 2026-12-17T19:49:18` /
    `[smoke] RESULT: ALL GREEN`；原始结尾见 §9 补记；其后仅追加 full 哈希补记文档，不改代码/测试。
- 常量（修复后先读旧常量，未漂移，未改值）：
  - legacy `EXPECTED_CHECKS=4240`、`RUN_D_EXPECT_TOTAL_TURNS=230`、rooms=25 原样；首次读数
    `4240/4242 fails=0`（0 条红），两次独立读数（quick + 独立 `smoke_root`）一致；
  - node `EXPECTED_CHECKS_NODE=5892`、`RUN_D_EXPECT_TOTAL_TURNS_NODE=284`、rooms=28 原样；首次读数
    `5892/5894 fails=0`（0 条红），两次独立读数一致；
  - Run D 硬门禁：`Rooms=25/28`、`terminal=WON_GAME`、`total_turns=230/284`，真实通关样本见 §4。

## 7 每只可回退 / 未做

- 12 只各一笔 `.tres` 提交，可单独 revert；机制参数默认值保留旧语义或仅在对应房显式配置
  （`weak_mult` 默认 0.5、`armor_cap` 默认 0.4、`pierce_pct` 默认 0.25、`drain_amount` 默认 2、
  `atk_boost` 默认 1.3、`followup_mult` 默认 1.0）；无新增文件式房/行为族；
- 未改：ACT1、ACT2、ACT3 精英、常规 BOSS、最终 BOSS、玩家侧（ria/商店/遗物/奖励/装备/房间/
  Draft/治疗/护盾）、宝箱/事件数值；未加血锁/复活/伤害上限；未换种子/删样本；
- 未做/风险：
  * 虚空回响真实 110 HP 死亡：阶段 3 首轮 ATK 20 时 90.0% 死亡，属 `hard_fail`；2026-12-16 仅将
    本只 ATK 20→10（HP 160 与机制不变）后重跑 40/40 WON、0 死亡、0 软狂暴（最小出场 HP 31），
    `hard_fail` 已清零；试测 ATK 12/11 仍 30/40 死亡；未改玩家侧/其余 11 只、未加血锁/复活/上限/HP；
  * 方向 5–8 未强制：8/12 在 5–6，4 只 3–4（毒针/裂界 3，辉铁/诡匠 4）；12/12 达标在唯一带内；
  * 12/12 真实净损高于 8–16% 方向带（18.18%–71.82%），记录为「高伤短命/超带」；
  * 裂界游魂新增 1 条切面异常「核心机制未兑现」（S3 3 回合速杀，attune 未及执行）；
  * A2 预期红：合计死亡 58/60、B 23/300、ACT2/ACT3 死亡 20/20，只记录未强行拉绿
    （本次修复未重跑 A2，`a2_node/` 保留阶段 3 首轮读数）。

## 8 提交列表

- `406edb47` data(monster): 阶段3 ACT3 口径声明（主动降厚 vs 真实压力）
- `0d64c514` test(monster): ACT3 复合拍/三拍/lint 扩展与机制参数化
- `22f1bbcb` feat(monster): ACT3 毒针群蝠 主动降厚提压
- `8cb2734b` feat(monster): ACT3 霜语术士 冻结后下一拍追击
- `cbcf728c` feat(monster): ACT3 裂界游魂 主动降厚保留同调
- `cc610d04` feat(monster): ACT3 辉铁蛮兵 显式 161 HP 与首拍自弱 0.75
- `f282a4f4` feat(monster): ACT3 深渊蛮兵 145 HP 与 24 甲
- `b27b14c4` feat(monster): ACT3 熔壳壁垒 8 ATK 与 24 甲
- `61c5d51a` feat(monster): ACT3 黑曜壁垒 8 ATK 与护甲重击上限 50%
- `01f7b44e` feat(monster): ACT3 圣辉游侠 190 HP 9 ATK 与 35% 穿透
- `daab61d4` feat(monster): ACT3 深渊诡匠 190 HP 与吸能 -3
- `cb66eb5a` feat(monster): ACT3 湮灭使徒 190 HP 与 12 ATK
- `a739e662` feat(monster): ACT3 坍缩星核 185 HP 与易伤攻击 +40%
- `35a93beb` feat(monster): ACT3 虚空回响 160 HP 与 20 ATK
- `7a8ea17e` test(monster): 阶段3 ACT3 正反例 + W12BAND ACT3 重钉 + 常量/反例
- `36b7b799` docs(monster): 阶段 3 ACT3 回报、证据与交接/台账
- `2642a8af` docs: 补阶段3 full 36b7b799 哈希与交接
- 2026-12-16 复核修复（仅 `void_echo`）：
  - `0899ad1c` fix(monster): 虚空回响 ATK 20→10（标准 S3 真实 110 HP 死亡清零）
  - `a8ed38af` test(monster): 阶段3 复核修复重钉 W12BAND ACT3 cells、实测与 T3K 快照
  - `09aa9d51` docs(monster): 阶段 3 复核修复回报/交接/台账
  - docs: 补阶段3 复核修复 legacy full 原始结尾与哈希（仅文档，不改代码/测试）

## 9 legacy full 121 原始结尾补记（2026-12-17）

在 `09aa9d51`（代码/测试 `0899ad1c` + `a8ed38af`）前台单条重跑，`EXIT=0`，原始结尾：

```text
[121/121] 事件 UI 契约：选项/支付/禁用原因 / 目标选择 / 取消 / 放弃 / 旧事件 / 键盘鼠标 / 不耗 RNG ...
  ok
[summary] signature out-of-band count (display only, does not affect exit code) ...
[smoke] DEV: 0 (signature out-of-band + structural exceptions)
[logcheck] whitelist scan: only this run's expected step logs, missing log = FAIL ...
LOGCHECK: OK (120 suite logs + 1 assertion steps)
[smoke] recorded last --full: 09aa9d51 at 2026-12-17T19:49:18
[smoke] RESULT: ALL GREEN
```

同次日志内 `SMOKE|RESULT PASS (checks=4240 total_checks=4242 fails=0 skipped=13)`（step 4）。
