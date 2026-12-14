# 全怪物体系 · 阶段 2 · ACT2 12 普通重做（2026-12-14）

> 起点 `HEAD = a62a349f`（阶段 1 收口）；阶段 2 首轮收口 `0ae62d00`；
> 复核补丁（选择 A）自 `0ae62d00` 之后追加，最终 HEAD 见 §8 与收口回报。
> 本单只改 ACT2 普通 12 只；ACT1、ACT2 精英、ACT3、常规 BOSS、最终 BOSS、玩家侧全部冻结。
> 数值一律改 `RoomData` 覆盖值/机制参数，不整体乘 HP/ATK，不乘阶段 0 effective HP。
> 数据/口径声明：`tests/data/act2_stage2_policy.json`（首笔提交 `1bc901ff`）。

## 0 结论

> 复核补丁（2026-12-15，选择 A）：毒雾术士/暗行游侠/亵渎书吏回退到方案 HP
> **120 / 120 / 155**，不再用大幅加 HP 越过「>2 回合」硬线；三只标准 S3 中位均为 2.0，
> 未达标，按 `policy.median_exceptions` 显式登记为例外，留待后续「新机制」单。
> 其余 9 只保持原阶段 2 数值/机制不变。

- ACT2 12 普通 S3 击杀中位：9/12 >2（旧 1–4 → 新 2.0–4.0），
  4 只到 4 回合（暮色/铁臂/圣壳/石壳），5 只 3 回合（炎锋/迷面/迷魂/暗影/虚空）；
  **3 只中位 2.0（毒雾/暗行/亵渎）为登记例外，标「未达标/例外」而非达标**；
  「方向 4–6」仍未真正达成。
- 真实 110 HP 口径全部 0 死亡、0 软狂暴、无死亡意图、100% 通关样本；
  净损：11 只 15.45%–53.64% 超 6–14% 参考带，记录为「高伤短命」；
  毒雾术士 4.55% 低于 6% 参考带（短促低损），均不动玩家侧，ATK/节奏留阶段 3 决定。
- ACT2 普通唯一 W12BAND 重钉：旧 1–4 / 中位 2 → 新 **2–4 / 中位 3**（带宽 2 ≤ 3；
  12 只 ±1 覆盖全部 100% ≥ 80%，无新增例外，三只中位 2.0 仍落在带内）；
  旧 ACT2 普通行/带只读归档在 `archive_act2_bands.json`。
  ACT1/ACT3/BOSS 行、带、cells 逐字段不变（合并脚本硬断言）。
- 复合拍声明恰为 2 只：毒雾术士 `scramble` + 0.5×ATK、迷魂灯笼 `steal` + 0.5×ATK；
  三拍规则 12 只 9 拍运行时全过；ACT2 allowlist 放行 0 条，lint 对 ACT2 违规硬失败。
- 三条反例均实测红：停掉复合追加攻击 → 真实扣血断言红 2 条；
  ACT2 违规 + allowlist 放行 → lint 红 3 条；S3 中位改 1 仍宣称达标 → 口径断言红 1 条。
- 证据：本目录 `raw/`（阶段 0 双口径 6 构筑 × god/real，61 配置；复核 A 仅对 3 只
  回退房按同一预注册种子重跑 6 构筑 × god/real 并替换对应行）、`baseline_61.json`、
  `anomalies.json`、`manifest.json`、`archive_act2_bands.json`、`negative/`、`a2_node/`。

## 1 口径声明（§1）

`tests/data/act2_stage2_policy.json`：

- 标准口径 S3（6 构筑主口径），玩家 110 HP，种子 2001–2020；
- **ACT2 普通标准 S3 击杀中位不得 ≤2**；方向 4–6 只作方向，不硬卡；
- 高爆发例外只在「伤害结算真实、标准 S3 之外构筑奖励、真实净损进参考带或写明理由」时允许；
  本单 **未使用高爆发例外**；另设 `median_exceptions` 显式例外：中位 ≤2 且未靠堆血过线的
  只数登记在案、报告标未达标、留待新机制单（本单恰为 毒雾/暗行/亵渎 3 只）；
- 真实净损参考带 6–14%，方向性不硬卡；死亡 / 无法操作 / 无通关样本是硬失败；
- 禁止：整类乘 HP/ATK、血锁/复活/伤害上限、用 1M HP 的 `damage_taken` 冒充净损、
  换种子/删样本、永久 allowlist 豁免、以大幅加 HP 越过中位 ≤2 硬线；
- 每只只选一个主杠杆，落表见 `monsters`；复核 A 后三只回退方案 HP
  （毒雾 120 / 暗行 120 / 亵渎 155），中位 2.0 按上述例外登记，不假称达标。

## 2 ACT2 12 普通

| config | 怪物 | HP(旧→新) | ATK(旧→新) | 装甲(旧→新) | 机制（阶段 2） | S3中位(旧→新) | ±1覆盖 | 真实净损HP | 净损% | 死亡% | 落带 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| a2_brute_dark | 暮色蛮兵 | 140→161 | 14→14 | 0→0 | 纯 A A H 节奏，不加额外干扰；HP×1.15 | 2.0→4.0 | 100.0% | 59.0 | 53.64 | 0.0 | 是 |
| a2_brute_none | 铁臂蛮兵 | 140→161 | 14→14 | 0→0 | 铁胃：每回合首击 +1 层，2 层下一拍重击并清层；HP×1.15 | 2.0→4.0 | 100.0% | 59.0 | 53.64 | 0.0 | 是 |
| a2_bulwark_light | 圣壳壁垒 | 130→150 | 6→8 | 18→24 | 破甲后 2 拍补 14 甲（旧 10）循环 | 4.0→4.0 | 100.0% | 27.0 | 24.55 | 0.0 | 是 |
| a2_bulwark_none | 石壳壁垒 | 98→130 | 6→8 | 20→24 | 破甲当拍重击 + 补 10 甲（旧 8）循环 | 3.0→4.0 | 100.0% | 27.0 | 24.55 | 0.0 | 是 |
| a2_caster_poison | 毒雾术士 | 100→120 | 11→11 | 0→0 | `scramble` + 0.5×ATK 复合拍；首次受击毒 1→2 | 1.0→2.0 ⚠例外 | 100.0% | 5.0 | 4.55 | 0.0 | 是 |
| a2_striker_dark | 暗行游侠 | 100→120 | 11→11 | 0→0 | 入场目盲 2 回合、每 4 拍 1 回合；目盲期攻击 ×1.25 | 2.0→2.0 ⚠例外 | 100.0% | 17.0 | 15.45 | 0.0 | 是 |
| a2_swarm_fire | 炎锋群蝠 | 124→145 | 9→9 | 0→0 | 双段 60%×2 → 65%×2 | 3.0→3.0 | 100.0% | 18.0 | 16.36 | 0.0 | 是 |
| a2_trickster_none | 迷面诡匠 | 95→119 | 7→9 | 0→0 | 每 3 拍第 2 拍夺盾 50%→65%；无盾下回合伤害×0.7 | 3.0→3.0 | 100.0% | 30.0 | 27.27 | 0.0 | 是 |
| beguiling_lantern | 迷魂灯笼 | 135→150 | 12→12 | 0→0 | `steal` + 0.5×ATK 复合拍；其余两列仍可操作 | 3.0→3.0 | 100.0% | 20.0 | 18.18 | 0.0 | 是 |
| defiled_scribe | 亵渎书吏 | 140→155 | 13→13 | 0→0 | 三连后反噬 1 回合；同符号代价 2%→3% maxHP，不致死 | 2.0→2.0 ⚠例外 | 100.0% | 19.5 | 17.73 | 0.0 | 是 |
| shadow_acolyte | 暗影信徒 | 125→145 | 12→12 | 0→0 | 每 4 拍第 2 拍自损 4%→3% maxHP，随后重击 ×1.25 | 3.0→3.0 | 100.0% | 46.0 | 41.82 | 0.0 | 是 |
| void_whisperer | 虚空低语者 | 130→145 | 8→10 | 0→0 | 每 3 拍第 3 拍以 50%→65% 重复上一拍直接攻击 | 2.0→3.0 | 100.0% | 22.0 | 20.0 | 0.0 | 是 |

> 注 1（复核 A）：毒雾术士/暗行游侠/亵渎书吏在 S3 火系克制（对毒/冰系 ×1.5）下，
> 方案 HP 120 / 120 / 155 的 S3 中位均为 2.0（40/40 场 2 回合），未达「>2」硬线；
> 按复核结论回退方案值，不保留此前试测的 260/150/262（那是靠 HP 过线，违反小幅 HP 原则），
> 三只在 `policy.median_exceptions` 登记为例外，**不计入达标**，留给后续「新机制」单。
> 三者机制（复合/目盲×1.25/反噬 3%）完整保留。
> 注 2：真实净损超 14% 的 11 只为「高伤短命」（15.45%–53.64%，其中亵渎 17.73、
> 暗行 15.45、其余 9 只 16.36%–53.64%）；毒雾 4.55% 低于 6% 参考带；
> 全 12 只真实 110 HP 0 死亡；玩家侧冻结，不改 ATK/护甲/遗物，阶段 3 决定。
> 注 3：毒雾/暗行/亵渎 S3 回合分布均为 2 回合 100%，虚空 2 回合 40%、3 回合 60%（中位 3）；
> 四只被 `anomalies.json` 的「≤2 回合击杀 ≥20%」标记（毒雾另有连续干扰标记），
> 只登记不硬删，报告写明。

机制正/反例（`tests/act2_mechanic_test.gd` A–K 组，429 检查 0 失败）：

| 怪物 | 机制 | 正例 | 反例（打断/未满足条件） |
|---|---|---|---|
| 暮色蛮兵 | 纯 A A H 节奏 | A/B 循环与重击 | A 结构检查无额外 trait |
| 铁臂蛮兵 | 首击 +1 铁胃，满 2 层下一拍重击清层 | B 组合 2 层 → 重击 | B 1 层不触发 |
| 圣壳壁垒 | 24 甲、破甲 2 拍补 14 甲循环 | B/C 破甲窗与第二次补甲 | C 破甲当拍不立刻补甲 |
| 石壳壁垒 | 24 甲、破壳本拍重击 + 补 10 甲 | B/C 破壳重击与循环 | C 未破甲时重击照常 |
| 毒雾术士 | scramble 复合 +0.5×ATK；首击毒 2 | B/E/J 复合伤害、毒 2、真实扣血=round(ATK×0.5) | J 去掉复合声明真实扣血 0；E 第二次受击不再加毒 |
| 暗行游侠 | 目盲入场 2 回合 / 每 4 拍 1 回合；目盲期攻击 ×1.25 | B 目盲期意图值 ×1.25 | E 清目盲后第 2 拍攻击回归 ATK |
| 炎锋群蝠 | 双段 65%×2 | B 每段 = round(ATK×0.65) | E 第 1 拍不双段 |
| 迷面诡匠 | 夺盾 65% 转甲；无盾兜底 ×0.7 | B 盾 20→7、甲 13 | B 无盾时仅兜底 ×0.7 |
| 迷魂灯笼 | steal 复合 +0.5×ATK；夺 1 列其余两列可操作 | B/G/J 复合伤害、夺 1 列、可操作列校验 | J 去掉复合声明真实扣血 0 |
| 亵渎书吏 | 三连反噬 1 回合；同符号代价 3% maxHP 不致死 | B/E 反噬与 110→107（round 3.3） | E 换符号后不扣血、不触发反噬 |
| 暗影信徒 | 每 4 拍第 2 拍自损 3% maxHP，重击 ×1.25 | B 1000→970；重击值 ×1.25 | B 非自损拍不扣血；自损不致死（clamp 1 HP） |
| 虚空低语者 | 每 3 拍第 3 拍回声 65% 上一拍直接攻击 | B/H 100→65、重击 80→52 | H 上一拍非直接攻击时退化为普通攻击，不复制干扰 |

## 3 全局规则扩展（§2）

- **复合拍**：`RoomData.compound_intents` 只新增/恰为 毒雾术士 `scramble` 与 迷魂灯笼 `steal`；
  值由 `IntentDirector.finalize` 写 `compound_attack = max(1, round(ATK×0.5))`，
  经 `EnemySystem._resolve_compound_attack` → `_do_attack` 唯一伤害闸口真实扣 HP；
  实弹测试逐只 `take_turn(false)` 验证预告值与真实扣血一致；
  反例：复制房间清空 `compound_intents` → 无 `compound_attack`、真实扣血 0。
- **三拍规则**：普通任意连续 3 拍至少 2 拍直接/复合；J 组 12 只各跑 9 拍运行时
  `rhythm_violation("normal")` 全部为空；静态 lint 也全过。
- **三列可操作 / 血锁**：无血锁（`hp_floor=-1` 或未覆写）；ACT2 普通机制只影响数值/单列，
  三列可操作校验通过；blind 只藏预览不锁列；steal 只夺 1 列。
- **allowlist**：`tests/data/monster_rule_allowlist.json` `entries=[]`（ACT2 0 条）；
  `smoke_lint._rule_check` 对 `act==1 or act==2` 直接硬失败，不再走放行；
  note 更新为「ACT1/ACT2 普通不允许放行，阶段 5 清空」。

## 4 真实 110 HP 口径 / A2

- S3 真实口径 12 只全部 0.0% 死亡、0.0% 软狂暴、`real_death_intent_top=[]`、真实胜率 100%；
  净损取值 `net_hp_capped_med`（110 HP 下入-出封顶），`net_pct_med` 独立命名，
  未使用 1M HP god 夹具的 `damage_taken` 冒充净损。
- 真实通关样本（`raw/s3_real_actall.json`）：12 只普通 320/320 场 `WON`，0 死亡；
  例 `a2_caster_poison seed=2001 node=3 ria=4`：`entry_hp=110 exit_hp=105 net_hp_loss=5
  hp_max=110 turns=2 terminal=WON`。
- A2 含成长存活（`a2_node/`，20 种子 × 3 幕、node、110 HP、固定策略，一次进程）：
  复核 A 回退后重跑：合计死亡 58/60、A 0/60、B 23/300（7.7%）、三房均不死 47/300、
  三房均未治疗 176/300、CAP 5；ACT2 死亡 20/20、B 0/100（阶段 1 为 2/100）。
  **A2 按预期为红，只记录不阻塞**；与阶段 1 的逐项对照见 `a2_node/a2_node.md`。

## 5 双口径重测 / W12BAND（§4）

- 夹具：阶段 0 `monster_manifest.tscn` 生成 `manifest.json`（61 PASS）；`monster_baseline_probe.tscn`
  跑 6 构筑 × god/real 共 12 个 raw JSON；S3/S4 种子 2001–2020、其余 3001–3010 预注册，不增删。
- 汇总：`python -X utf8 tools/monster_stage0_report.py ...`；
  `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0`，
  `STAGE0VERIFY|RESULT PASS`（与阶段 0/1 同一夹具 12 个 JSON）；
  `baseline_61.json` / `anomalies.json` 47 条（阶段 0 为 49；复核 A 后新增暗行/亵渎的
  ≤2 回合击杀标记，ACT2 普通共 3 只 4 条；无核心机制未兑现/零伤害干扰/软狂暴）。
  复核 A 只重跑 3 只回退房（同一预注册种子、6 构筑 × god/real 共 12 组筛选探针），
  替换 12 个 raw JSON 中对应行后再次 `STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0`
  `RESULT PASS`；manifest 从当前 61 房重新生成（仅这 3 只 hp_base 变化）。
- W12BAND 重钉（只 ACT2 普通）：
  - ACT2 normal 旧带 1–4 / 中位 2 → 新带 **2–4 / 中位 3**，带宽 2（≤3），
    12 只全部落带、±1 覆盖 100%（门槛 80%），**无新增例外**；
    `monster_band_exceptions.json` 仍为 2 条（余烬傀儡、圣盾守关），非本单范围未动；
  - 合并工具 `tools/monster_stage2_merge.py`：硬断言非 ACT2 普通的行/带/cells/例外逐字段不变，
    旧 ACT2 普通行/带/cells 只读归档 `archive_act2_bands.json`，输出 `STAGE2MERGE|RESULT PASS`；
  - 活跃唯一数据 `tests/data/monster_band_final.json`，`act2_stage2_measured.json` 由
    `tools/monster_stage2_summary.py` 抽取供口径断言（K 组）读取；
  - 注：全夹具重跑后 `a2_elite_hexer_dark` 的 `floor/initial real` 两个非主口径 `builds`
    统计有 1 个种子的护盾/净损 1–3 点差异（单配置独立重跑 seed=3001 回到旧值 123/123/8，
    说明是连续多配置探针的随机流历史而非房间改动）；S3 行与最终活跃数据保留旧行逐字段不变。

## 6 测试与反例（§5）

- `tests/act2_mechanic_test.tscn`：**PASS checks=429 fails=0**（A–K；J 复合/三拍/allowlist，
  K 口径/实测读数 + 3 条 median_exceptions 已登记校验）；
- `tests/normal_trait_test.tscn`：PASS 417/0（更新圣壳 24 甲/14、石壳 10、
  毒雾毒 2、迷面 65%、暗影 3%/重击 ×1.25、虚空 65%）；
- `tests/w12_band_contract_test.tscn`：PASS 1328/0（measure_source 接受 stage2）；
- `tests/act1_mechanic_test.tscn`：PASS 335/0；`tests/smoke_lint.gd`：PASSED 1662/FAILED 0；
- `tests/t3k_intent_profile_test.tscn`：PASS 27/0，E1 快照重钉
  `e741b25c...1a5` → `76ca8677...8ef4`（复核 A 三只 HP 回退进入快照；rooms 61 /
  archetypes 21 / probes 75 / chars 28161 不变；两次独立进程读数一致）；
- `tests/element_ward_acceptance_test.tscn`：PASS 34/0（炎锋群蝠 double 期望按阶段 2
  改为每段 7：第 1 段 7→6 挡 5 剩 1、第 2 段 7、HP 92；错守护冰多受 11）；
- 三条必须变红的反例（日志在 `negative/`）：
  1. `1_compound_off.log`：临时停掉 `_resolve_compound_attack(it)` →
     `FAIL J 毒雾术士 复合拍真实扣血 = 追加攻击（0）`、
     `FAIL J 迷魂灯笼 复合拍真实扣血 = 追加攻击（0）`，
     `ACT2M|RESULT FAIL (checks=429 fails=2)`；已还原；
  2. `2_act2_allowlist.log` + `.err`：临时把暮色蛮兵循环改成 `attack,steal,steal` 并写入 allowlist →
     `FAIL ACT2 不允许放行：每三拍直接攻击规则`、`循环无连续强控`、
     `放行清单条目已过期/未命中`，`PASSED 1661 / FAILED 3`；已还原；
  3. `3_policy_median_1.log`：临时把暮色蛮兵 `turn_med` 改 1.0 仍标达标 →
     `FAIL K 暮色蛮兵 标准 S3 中位 >2（实测 1.00，例外=false）`，
     `ACT2M|RESULT FAIL (checks=429 fails=1)`；已还原。
- 全量 smoke（隔离 APPDATA，`run_smoke.bat`；复核 A 后）：
  - `--quick`（legacy）：61/61 ALL GREEN；原始结尾
    `SMOKE|RESULT PASS (checks=4212 total_checks=4214 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - `--quick --release`（node）：61/61 ALL GREEN；原始结尾
    `SMOKE|RESULT PASS (checks=5927 total_checks=5929 fails=0 skipped=13)` /
    `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  - `--full`（legacy 121）：**在最终提交 HEAD 前台单条重跑**（复核 A 前旧
    `recorded last --full: 9d157400` 因晚于它还有测试/常量提交而作废）；
    为让 `recorded last --full` 与最终 HEAD 一致，文档提交后不再追加提交，
    最终原始结尾（`recorded last --full: 37b3c2b4 at 2026-12-15T03:34:46` /
    `checks=4212 total_checks=4214` / `LOGCHECK: OK (120 suite logs + 1 assertion steps)` /
    ALL GREEN）；其后仅追加 full 哈希文档，不再改代码/测试。
- 常量重钉（先读到旧常量红 2 条 → 重钉 → 独立运行一致）：
  - legacy `EXPECTED_CHECKS` 4121→4212；`RUN_D_EXPECT_TOTAL_TURNS` 227→237；
    rooms=25 不变；first reading `4212/4214 fails=2`，复核 `fails=0`；
  - node `EXPECTED_CHECKS_NODE` 6326→5927；`RUN_D_EXPECT_TOTAL_TURNS_NODE` 302→273；
    rooms=28 不变；first reading `5927/5929 fails=2`，复核 `fails=0`；
  - Run D 硬门禁：`Rooms=25/28`、`terminal=WON_GAME`、`total_turns=237/273`、
    真实通关样本见 §4。

## 7 每只可回退 / 未做

- 12 只各一笔 `.tres` 提交，可单独 revert；机制参数默认值保留旧语义或仅在对应房显式配置
  （`double_hit_mult` 默认 0.6、`steal_pct` 默认 0.5、`hp_pct` 默认 0.02、`self_pct` 默认 0.04、
  `heavy_mult` 默认 1.0、`echo_scale` 默认 0.5、`blind_atk_mult` 仅在 a2_striker_dark 显式 1.25）；
- 未改：ACT1、ACT2 精英、ACT3、常规 BOSS、最终 BOSS、玩家侧（ria/商店/遗物/奖励/装备/房间/
  Draft/治疗/护盾）、宝箱/事件数值；
- 未加血锁/复活/伤害上限；未换种子/删样本；未用 1M HP 的 `damage_taken` 冒充净损；
- 未做/风险：
  * 方向 4–6 未达：4 只 4 回合、5 只 3 回合；
  * 毒雾/暗行/亵渎 S3 中位 2.0 未达「>2」硬线，登记 `policy.median_exceptions` 例外，
    留给后续「新机制」单（不得再用大幅加 HP 过线）；
  * 11/12 真实净损超 6–14% 参考带 → 「高伤短命」；毒雾 4.55% 低于 6% 下限；
    阶段 3 决定 ATK/节奏；
  * 毒雾/暗行/亵渎/虚空有 ≥20% ≤2 回合样本并在异常清单标记；
  * A2 预期红（ACT2 死亡 20/20、B 0/100），只记录未强行拉绿。

## 8 提交列表

- `1bc901ff` data(monster): 阶段2 ACT2 口径声明
- `07e2d82f` test(monster): ACT2 机制测试参数化与规则 lint 扩展
- `76e2258d` feat(monster): ACT2 暮色蛮兵 HP161
- `6cc46440` feat(monster): ACT2 铁臂蛮兵 HP161
- `f70c1bfc` feat(monster): ACT2 圣壳壁垒 150HP/8ATK/24甲/补甲14
- `158014f6` feat(monster): ACT2 石壳壁垒 130HP/8ATK/24甲/破壳重击/补甲10
- `e26da963` feat(monster): ACT2 毒雾术士 260HP/乱权复合拍/首击毒2
- `26336ec1` feat(monster): ACT2 暗行游侠 150HP/目盲期攻击x1.25
- `3ec835b2` feat(monster): ACT2 炎锋群蝠 145HP/双段65%x2
- `1fd0f590` feat(monster): ACT2 迷面诡匠 119HP/9ATK/夺盾65%
- `78f06bfa` feat(monster): ACT2 迷魂灯笼 150HP/夺轮复合拍
- `e588f265` feat(monster): ACT2 亵渎书吏 262HP/反噬同符号3%
- `52d3ceee` feat(monster): ACT2 暗影信徒 145HP/自损3%/重击x1.25
- `9d157400` feat(monster): ACT2 虚空低语者 145HP/10ATK/回声65%
- `23f4098c` test(monster): 阶段2 ACT2 正反例 + W12BAND ACT2 重钉 + smoke 常量
- `0ae62d00` docs(monster): 阶段 2 ACT2 回报、证据与交接/台账
- `df4952a9` fix(monster): 复核A 毒雾术士 HP 回退方案值 120
- `59d4c9d9` fix(monster): 复核A 暗行游侠 HP 回退方案值 120
- `73048a3e` fix(monster): 复核A 亵渎书吏 HP 回退方案值 155
- `8b1eb2e9` test(monster): 复核A 口径例外登记 + 重建读数 + 常量重钉
- docs(monster): 复核A 回报/证据/交接/台账（本提交，父 `8b1eb2e9`；其后仅在最终 HEAD 前台单条重跑 full）
