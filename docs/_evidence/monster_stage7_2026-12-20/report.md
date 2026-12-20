# 阶段 7 · 全量收口（数据一致性 + 61 只最终验收）回报（2026-12-20）

> 范围：本单只做探针隔离修复、唯一 raw/数据一致性清理、测试与最终验收；**不改任何怪物数值/机制、玩家侧、最终 BOSS 策略、0.21 系数、三条和解路径与 P3 血锁**。
> 开工 HEAD：`3289db7e`（阶段 6 收口 docs 提交）；分支 `master`。代码/测试/常量 HEAD：`4bd6f025`；收口 docs 提交为本提交之后的 `docs:` 提交。
> 本报告对应工单 §5 的九项回报；所有数字来自阶段 7 干净探针唯一 raw、活跃 `tests/data/monster_band_final.json` 与收口门禁实际日志。

## 1. 边界、口径与结论

- 生产侧零改动：`git diff --stat 3289db7e..HEAD -- resources scripts` 为空（`resources/`、`scripts/` 均无变更；只允许 tools/tests/data/docs 改动）；`resources/charms`、`resources/weapon_templates`、商店/遗物/奖励/装备/房间/Draft/治疗/护盾未动。
- 口径不变：标准 S3、真实 110 HP、种子 2001–2020；最终 BOSS 只记录不设硬带；A2 只记录不阻塞；最终 BOSS P1/P2/P3 阈值 66%/20%、`P1_P2_DAMAGE_MULT=0.21`、P3 放下武器与三路和解（有效三连 / 任意治疗符号 / 实际消耗 `heal_potion`·`purify_potion`）、1 HP 钳制均保持原样，本阶段未改任何战斗脚本/怪物资源。
- 探针隔离修复后，61 配置双口径 12 raw 为唯一活跃 raw；旧阶段 6 raw 与旧活跃数据/带/例外只读归档，不并行生效。
- 61/61 均有真实 110 HP S3 通关样本、非 100% 死亡、双口径无 CAP；最终 BOSS 真实 9/20 通关（9 场全部 `WON_PEACE` 且进入 P3）；常规 BOSS 12/12 可直接击杀；`KNOWN_DRIFT` 清零。
- 门禁常量未变：legacy **4261 / 25 / 245**、node **6067 / 28 / 275**（旧值与新值相同，无需重钉）；legacy full 121 在代码/测试/常量 HEAD `4bd6f025` 上单条运行通过。

## 2. 探针隔离修复证据（跨配置残留清零）

### 2.1 根因与修复

- 根因：旧 `tools/monster_baseline_probe.gd` 在一次进程内复用同一个 `DuelController` 跨 61 个配置连续测量，前一配置留下的运行态/存档会写入后续配置，导致「同配置单独跑」与「61 全量连续跑」结果不一致（阶段 6 已知的 `hero_shadow` seed 2001 差异即来自此残留，不能用“已知残留”解释后放过）。
- 修复（只改探针隔离/清理，不改种子、不删样本、不改读数逻辑）：
  - `_spawn_duel()`：释放旧 `duel`（`queue_free` + 等 2 帧），调用 `SaveSystem.reset_lobby_data()`，重新 `instantiate` `res://scenes/duel/duel.tscn` 并关闭 demo_config；
  - `_measure_all()`：在第一个配置测量前也调用一次 `_spawn_duel()`；此后每测量一个配置前重新 `_spawn_duel()`，保证每个配置从干净 run 状态起跑；同一配置内多节点/多种子仍保持连续测量语义不变。
- 修复后手工复测（同一种子/构筑，仅换起跑方式）：旧探针单独跑 `hero_shadow` seed 2001 为 `LOST turns=12 net=112 attack`，旧探针在其前一个配置 `grand_inquisitor` 之后跑 hero 为 `LOST turns=10 net=118 heavy`（旧 61 全量 raw 亦为此值）；修复后单独跑 hero、`grand_inquisitor` 后跑 hero、全部 61 配置全量跑，hero seed 2001 均为 `LOST turns=12 net=112 attack`，无 SCRIPT ERROR。

### 2.2 逐配置独立进程验证（732 任务）

- 工具：`tools/monster_stage7_isolation_verify.py`；对 6 构筑 × god/real × 61 配置 = **732 个独立任务**，每个任务使用全新进程 + 独立 APPDATA/TEMP，仅带 `--config=<cid>` 运行探针；将每个任务所有行的 `(node, ria, seed)` 及全部字段（turns/terminal/intent_seq/net_hp_loss/phases 等）与阶段 7 全量唯一 raw 逐字段比较。
- 结果（日志 `logs/isolation_verify.log`，结构化结果 `isolation_verify.json`）：
  - - `STAGE7ISO|RESULT PASS (files=12 configs=61 tasks=732 rows=11680 matched=11680 elapsed=1996s)`：**732/732 任务通过、11680/11680 行逐字段一致、0 mismatch / 0 failed**；
    12 个 raw 文件各自 61 配置全部 `tasks_ok=61`，匹配行数 s3_god/s3_real/s4_god/s4_real 各 1460，initial/burst/defense/floor 的 god/real 各 730（与唯一 raw 行数完全一致）。
- 结论：每个配置单独跑与 61 全量跑逐场逐字段一致，跨配置残留清零；`hero_shadow` seed 2001 的旧全量差异不是被文档化放过，而是由探针隔离修复后在全量与单独跑中一致得到 `t12 LOST net112 attack`。

## 3. 阶段 7 干净 raw 与旧 raw 差异

### 3.1 重跑产出与校验

- 12 个 raw（6 构筑 `s3/s4/initial/burst/defense/floor` × `god/real`），S3/S4 各 1460 行、其余各 730 行，共 **11680 行 / 5840 对**；种子口径保持预注册（主口径 2001–2020，辅助构筑 3001–3010）；全部 `MATRIX|RESULT PASS`。
- `tools/monster_stage0_verify.py`：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` / `STAGE0VERIFY|RESULT PASS`（`logs/stage0_verify.log`）；manifest 61 PASS（normal 36 / elite 12 / boss 12 / final 1）。
- 新 raw stderr：12 文件合计 **55 条 `ERROR: INTERF|禁搭违规`**（只报不拦 `push_error`），**0 条 SCRIPT ERROR / Parse Error**；条数由阶段 6 的 63 降为 55 是干净轨迹变化所致，不是错误回归。

### 3.2 旧 raw 只读归档与唯一性

- 旧阶段 6 raw 12 文件复制到 `archive_stage6_raw/` 并附 `SHA256SUMS.txt`（只读归档，不覆盖）；旧活跃数据/带/例外快照 `archive_stage6_active.json`。
- 唯一活跃 raw：`docs/_evidence/monster_stage7_2026-12-20/raw`；活跃数据 `monster_band_final.json.active_raw` 与 `final_boss_stage6_measured.json.real_raw`、`monster_stage6_summary.py` 默认 raw、阶段 7 工具默认 raw 全部指向该目录。旧阶段 6 证据目录仅作历史存档保留，不再被任何工具作为活跃来源读取。

### 3.3 旧 raw → 新 raw 差异清单（`raw_diff_stage6_vs_stage7.json` / `logs/raw_diff.log`）

总览：`STAGE7RAWDIFF|rows_new=11680|same=11494|changed=186|only_old=0|only_new=0|configs_changed=10`。

| 文件 | 相同 | 变更 | only_old | only_new |
|---|---:|---:|---:|---:|
| `burst_god` | 730 | 0 | 0 | 0 |
| `burst_real` | 726 | 4 | 0 | 0 |
| `defense_god` | 729 | 1 | 0 | 0 |
| `defense_real` | 689 | 41 | 0 | 0 |
| `floor_god` | 729 | 1 | 0 | 0 |
| `floor_real` | 725 | 5 | 0 | 0 |
| `initial_god` | 729 | 1 | 0 | 0 |
| `initial_real` | 725 | 5 | 0 | 0 |
| `s3_god` | 1459 | 1 | 0 | 0 |
| `s3_real` | 1397 | 63 | 0 | 0 |
| `s4_god` | 1460 | 0 | 0 | 0 |
| `s4_real` | 1396 | 64 | 0 | 0 |

| 配置 | 变更行 | 涉及文件（行数） |
|---|---:|---|
| `a3_elite_warden_light` 圣盾守关 | 5 | s3_real1, s4_real1, initial_real1, defense_real1, floor_real1 |
| `a3_striker_light` 圣辉游侠 | 1 | defense_real1 |
| `abyssal_cantor` 深渊咏者 | 1 | floor_real1 |
| `acid_golem` 锈铁傀儡 | 2 | initial_real1, floor_real1 |
| `hero_shadow` 勇者的阴影 | 18 | s3_real1, s4_real3, initial_real1, burst_real4, defense_real8, floor_real1 |
| `manic_elementalist` 躁怒元素使 | 6 | s3_god1, s3_real1, initial_god1, defense_god1, defense_real1, floor_god1 |
| `maze_whisperer` 迷宫低语者 | 1 | initial_real1 |
| `scale_inquisitor` 天平审判官 | 50 | s3_real20, s4_real20, defense_real10 |
| `shattered_king` 碎裂魔王 | 50 | s3_real20, s4_real20, defense_real10 |
| `whispering_cultist` 呓语教徒 | 52 | s3_real20, s4_real20, initial_real1, defense_real10, floor_real1 |

### 3.4 重点配置前后对比

**`hero_shadow`（最终 BOSS）**

- 旧阶段 6 raw（含跨配置残留）→ stage7 干净 raw：共 18 行变化，集中在 real 口径（s3_real 1 行、s4_real 3 行、burst_real 4 行、defense_real 8 行、initial_real 1 行、floor_real 1 行）。
- S3 real seed 2001（唯一变化的 S3 真实行）：`LOST t10 net118 heavy`（旧）→ **`LOST t12 net112 attack`**（新）；`damage_taken 148→142`、`damage_blocked 64→108`、`exit_hp -8→-2`、`action_counts attack3/heavy4/jam2/rule1 → attack5/heavy5/jam1/rule1`；entry_hp 仍为 110、P2 仍进入、P3 否。
- 活跃行（20 场聚合）：`damage_taken_med 144.0→141.0`、`net_hp_med 114.0→111.0`、`real_death_intent_top [heavy×10, attack×1]→[heavy×9, attack×2]`，`builds` 刷新；真实通关仍 **9/20（45%）**、死亡 **11/20（55%）**、CAP 0，9 场通关仍全 `WON_PEACE` 且进入 P3；通关回合中位 16.0、全部回合中位 15.5、范围 10–22。
- 其余 19 个真实 S3 种子的结果/回合/净损与旧 raw 逐字段一致；单独跑/全量跑一致性见 §2.2。

**`manic_elementalist`（躁怒元素使）**

- 阶段 7 按专用干净 raw 采纳新结果，不再保留阶段 5 旧行或旧 cell（旧 `KNOWN_DRIFT` 技术债清零，见 §5）。
- 旧阶段 6 raw → stage7 干净 raw：共 6 行变化（s3_god1, s3_real1, initial_god1, defense_god1, defense_real1, floor_god1）。S3 real seed 2001：`WON t7 net44`（旧 raw，blocked121/taken44）→ **`LOST t12 net117`**（新 raw，blocked102/taken147，`heal_total 0→30`，`death_intent=""→heavy`，新增 `steal×2`）；S3 real 20 场中 WON 6/14→5/15（25% 通关 / 75% 死亡）。
- 活跃行（相对阶段 6 冻结的旧活跃行）：`near_pct 95.0→100.0`、`turn_max 10→7`、`builds` 刷新（`real_win_pct` 25.0、`death_pct` 75.0、`real_turn_med` 12.0 等标量在新旧活跃行中一致）；同源 cell 变化见 §4.3。
- 该变化是当前生产代码（含阶段 6 `turn_flow.resolve_peaceful_win` 收口修复）在干净隔离探针下重测得到的结果，本阶段按工单采纳，不再用旧行覆盖。

其余 7 个配置的活跃行变化主要是 `builds` 刷新（辅助构筑 s4/burst/defense/floor/initial 读数）与真实聚合字段刷新；逐字段清单见 `stage6_to_stage7_diff.json`。

## 4. 唯一活跃数据一致性（61 行 / 带 / cells / 例外）

### 4.1 活跃数据顶层元数据

- `tests/data/monster_band_final.json`：`stage="stage7_full_closeout"`、`reband_scope="full 61 configs closeout (2026-12-20)"`、`final_boss_scope="final boss hero_shadow records only (no hard band)"`、`stage7_evidence="docs/_evidence/monster_stage7_2026-12-20/"`、`active_raw="docs/_evidence/monster_stage7_2026-12-20/raw"`；保留历史 `stage4/5/6_evidence` 记录。
- 61 行 `measure_source` 全部为 `stage7 god+real s3 seeds 2001-2020`（旧活跃数据中混合的 stage1–stage6 来源全部清除）；`rows=61`、`cells=21`、`bands` 9 个幕/类型带、例外 2 条。

### 4.2 61 行变更摘要（除 measure_source 外共 9 行，`stage6_to_stage7_diff.json`）

| 配置 | 变更字段 | 关键旧→新 |
|---|---|---|
| `a3_elite_warden_light` | builds | 辅助构筑刷新 |
| `abyssal_cantor` | builds | 辅助构筑刷新 |
| `acid_golem` | builds | 辅助构筑刷新 |
| `final_watcher` | builds | 辅助构筑刷新 |
| `hero_shadow` | builds, damage_taken_med, net_hp_med, real_death_intent_top | 144→141；114→111；heavy10/attack1→heavy9/attack2 |
| `manic_elementalist` | builds, near_pct, turn_max | 95→100；10→7 |
| `scale_inquisitor` | builds, blocked_med, damage_taken_med, net_hp_med | 27→51；176→152；146→122 |
| `shattered_king` | builds, blocked_med, damage_taken_med, death_pct, net_hp_med, overkill_pct, real_death_intent_top, real_turn_med, real_win_pct | 39→92；146→159；70→75；116→129；70→75；heavy14→15；9→11；30→25 |
| `whispering_cultist` | builds, blocked_med, damage_taken_med, death_pct, net_hp_med, overkill_pct, real_death_intent_top, real_win_pct | 19→41.5；225→203；95→80；195→173；95→80；heavy19→16；5→20 |

### 4.3 带 / cells / 例外

- **bands 未变**（与阶段 6 完全相同，无需重钉/归档新带）：normal 1–4 / 2–4 / 3–6（中位 2/3/5）；elite 1–3 / 4–6 / 11–14（中位 2/5/11）；boss 1–3 / 6–8 / 10–13（中位 2/7/12）。最终 BOSS `hero_shadow` 仍只记录、不设硬带（`band_ok=false`，class 含“最终”）。
- **21 cells 中 3 个随干净 raw 重算更新**：

| 幕/类型/职责 | 字段旧→新 |
|---|---|
| act2 / boss / operation | `real_death_pct 56.7→51.7` |
| act2 / boss / output | `near_pct 97.5→100.0`；`turn_max 10→8` |
| act3 / boss / output | `real_death_pct 70.0→75.0`；`real_turn_med 9.0→11.0` |

- **例外仍仅 2 条**：`余烬傀儡`（`ember_golem`，ACT1 normal）、`圣盾守关`（`a3_elite_warden_light`，ACT3 elite）；数值与旧例外一致（前者 ±1 覆盖 75.0% < 80%，后者中位 16.0 > 上限 14、±1 覆盖 25.0% < 80%），class 更新为 `未落带（阶段 7 实测）`；无新增例外。
- 合并日志（`logs/stage7_merge.log`）：`STAGE7MERGE|rows=61|old_stage=stage6_final_boss_reband|new_stage=stage7_full_closeout|row_sources=61|rows_changed(excl_source)=9|bands_same=True|cells_same=False|exc_same_numbers=True|exceptions=余烬傀儡,圣盾守关`。
- 现场重算一致性：`tools/monster_stage7_verify.py` 在临时目录重跑 `monster_stage0_report.py`，逐字段核对活跃 61 行（除 `measure_source` 外完全一致）、重算 `baseline_61.json`、bands、21 cells、2 条例外数值与唯一 raw/manifest：`STAGE7VERIFY|checks=668 fails=0|rows=61|all_clear=True|not_100_death=True|no_s3_real_cap=True|hero=9/20,11 death,0 cap|act3_elite=[1, 5]|act3_boss=[4, 6]` / `STAGE7VERIFY|RESULT PASS`（`logs/stage7_verify.log`、`acceptance_summary.json`）。

## 5. KNOWN_DRIFT 清零证据

- `tools/monster_stage6_merge.py` 已移除 `known_drift` / `KNOWN_CELL_DRIFT` 逻辑：非最终 BOSS 行漂移直接 `raise SystemExit("non-final row drifted: ...")`，cell 漂移直接失败，不再保留阶段 5 旧行或 `(2,'boss','output')` 旧 cell；结果行固定输出 `bands_same=true|cells_same=true|exc_same=true`。
- 仓库 `tools/` 下 `KNOWN_DRIFT` 检索为 0 处（`monster_stage6_merge.py` 与新阶段 7 工具均无）；阶段 7 合并走新工具 `tools/monster_stage7_merge.py`，61 行全部来自阶段 7 raw 重算，不做旧行保留。
- 阶段 7 证据日志 `logs/stage7_merge.log`、`logs/stage7_verify.log` 无 `STAGE6MERGE|KNOWN_DRIFT`（`logs/known_drift_zero.log` 记录检索 0 命中）；`manic_elementalist` 行与对应 cell 已按新 raw 正常更新（见 §3.4/§4.3），`stage6_to_stage7_diff.json` 保留差异记录而不是旧值保留逻辑。
- 测试契约：`tests/w12_band_contract_test.gd` 强制 `stage=stage7_full_closeout`、`active_raw=docs/_evidence/monster_stage7_2026-12-20/raw`、`stage7_evidence` 与逐行 `measure_source=="stage7 god+real s3 seeds 2001-2020"`，`W12BAND|RESULT PASS (checks=1331 fails=0)`；旧阶段 6 的 `measure_source` 放行分支已删除。

## 6. 61 只最终验收结果

### 6.1 验收断言与分组

- 全部 61 配置在标准 S3 真实 110 HP 均至少有 1 个通关样本（`all_61_have_real_clear_sample=true`）、均非 100% 死亡（`all_61_not_100pct_death=true`）、S3 真实/旧口径均无 CAP（`all_61_no_s3_real_cap=true`）；有效 HP/ATK 与活跃数据 `hp_eff_by_ria`/`atk_eff_by_ria` 逐行对齐；最终 BOSS 基础值 535/30/40 与 ria8 有效 3033/69 保持。
- S3 真实 110 HP 分组摘要（只读，不做调参；12 个普通配置为 2 节点/双 ria ×20 种子=40 场或单节点 20 场，其余配置 20 场）：

| 分组 | 配置数 | 真实场次 | 通关 | 死亡 | 通关% | 死亡% | 真实净损中位(封顶) |
|---|---:|---:|---:|---:|---:|---:|---:|
| ACT1 normal | 12 | 320 | 320 | 0 | 100.0 | 0.0 | 7.0 |
| ACT1 elite | 4 | 80 | 80 | 0 | 100.0 | 0.0 | 15.0 |
| ACT1 boss | 4 | 80 | 80 | 0 | 100.0 | 0.0 | 35.0 |
| ACT2 normal | 12 | 320 | 320 | 0 | 100.0 | 0.0 | 19.5 |
| ACT2 elite | 4 | 80 | 74 | 6 | 92.5 | 7.5 | 19.0 |
| ACT2 boss | 5 | 100 | 39 | 61 | 39.0 | 61.0 | 110.0 |
| ACT3 normal | 12 | 320 | 320 | 0 | 100.0 | 0.0 | 51.0 |
| ACT3 elite | 4 | 80 | 13 | 67 | 16.25 | 83.75 | 110.0 |
| ACT3 boss | 3 | 60 | 15 | 45 | 25.0 | 75.0 | 110.0 |
| 最终 BOSS | 1 | 20 | 9 | 11 | 45.0 | 55.0 | 110.0 |

- 重点低通关读数（只读记录，不在本单调数值/玩家侧）：
  - **ACT3 精英 1–5/20**：`a3_elite_trickster_dark` 1/20、`final_watcher` 3/20、`a3_elite_warden_light` 4/20、`annihilation_lord` 5/20；合计 13/80（16.25%）。
  - **ACT3 常规 BOSS 4–6/20**：`grand_inquisitor` 4/20、`shattered_king` 5/20、`abyss_watcher` 6/20；合计 15/60（25.0%）。
  - **最终 BOSS 9/20（45%）**；A2 合计死亡 58/60（见 §7.1）。
  - 这些是阶段 7 收口实测的现状记录；本单不改怪物/玩家数值、不改 0.21 系数；如后续需要提高 ACT3 通关率或调整 A2，另开平衡单。

### 6.2 61 只最终验收表

完整表格见同目录 `final_61_table.md`（每行含 `config_id`、名称、幕/类型、duty、基础/有效 HP·ATK、护甲、gimmick、机制说明、S3 旧口径中位、S3 真实中位、真实通关/死亡样本、通关%/死亡%、净损中位封顶/原始、带/例外），并在本报告附录 A 原样附出。核心结论：

- 61/61 均为阶段 7 唯一 raw 重测来源，61/61 在标准 S3 真实 110 HP 有通关样本，61/61 非 100% 死亡，61/61 双口径无 CAP；无不可操作口径失败、无未预告满血一击口径失败（全量套件全绿，见 §8）。
- 带/例外：58 只落入统一 W12BAND 常规/精英/BOSS 带；2 条例外（余烬傀儡、圣盾守关）；最终 BOSS `hero_shadow` 只记录不设硬带。
- 常规 BOSS 12/12 可直接击杀（真实 S3 存在 `WON` 样本且无 CAP）：ACT1 `acid_ghoul` 20/20、`brittle_gargoyle` 20/20、`cocoon_sentinel` 20/20、`frozen_urn` 20/20；ACT2 `maze_whisperer` 20/20、`manic_elementalist` 5/20、`nameless_void` 5/20、`scale_inquisitor` 5/20、`whispering_cultist` 4/20；ACT3 `abyss_watcher` 6/20、`grand_inquisitor` 4/20、`shattered_king` 5/20。12 只常规 BOSS `hp_floor=-1`、无第二血锁、奖励/遗物/主题武器未改（生产侧 0 diff + 既有 W11/W11B/P0FINAL 测试全绿）。

## 7. 只读难度摘要（不调参）

### 7.1 A2 含成长存活（node，20 种子 × 3 幕，真实 110 HP，`--hp=110`）

- 证据：`a2_node/survival_results.json`、`a2_node/a2_node.md`、`a2_node/run.log`；阶段 7 重跑与阶段 6 逐字段一致（60 acts / 433 rows，`old==new True`），只记录不阻塞。
- 合计：死亡 **58/60**；判据 A 0/60；判据 B **23/300（7.7%）**（ACT1 23/100、ACT2 0/100、ACT3 0/100）；三房均不死 45/300；三房均未治疗 180/300；CAP 4；ACT1 死亡 18/20、ACT2 死亡 20/20、ACT3 死亡 20/20（A2 口径的 58/60 与 S3 单怪/A2 分段口径不同，只记录现状）。
- 本单未改 A2 策略/数值/玩家侧；A2 仅作记录，不阻塞收口。

### 7.2 Run D 与常量（门禁实际读数见 §8）

- 常量保持：legacy **4261 / 25 / 245**、node **6067 / 28 / 275**（旧值=新值，未重钉）；legacy quick/full 与 node quick 均无失败套件。
- Run D：legacy rooms=25 / total_turns=245、node rooms=28 / total_turns=275（阶段 7 未改战斗逻辑，与阶段 6 重钉值一致；具体门禁日志见 §8）。

### 7.3 最终 BOSS 真实 110 HP S3（种子 2001–2020）

数据源：阶段 7 唯一 raw `s3_real_actall.json`（`tests/data/final_boss_stage6_measured.json` 已更新；`logs/stage6_summary.log`）。聚合：**9 WON_PEACE / 11 LOST / 0 CAP**；通关回合 14–19（中位 16）；全部回合 10–22（中位 15.5）；净损原始中位 111（封顶 110）；死亡意图 heavy×9、attack×2；9 场通关全部 `WON_PEACE` 且进入 P3；20 场 `entry_hp=hp_max=110`，ria8 有效 3033/69。

| seed | 结果 | 回合 | 净损 | 死亡意图 | P2 | P3 |
|---|---|---|---:|---|---|---|
| 2001 | LOST | 12 | 112 | attack | 是 | 否 |
| 2002 | WON_PEACE | 16 | 0 | — | 是 | 是 |
| 2003 | LOST | 10 | 126 | heavy | 是 | 否 |
| 2004 | LOST | 11 | 110 | heavy | 是 | 否 |
| 2005 | WON_PEACE | 14 | 10 | — | 是 | 是 |
| 2006 | LOST | 19 | 121 | heavy | 是 | 否 |
| 2007 | WON_PEACE | 16 | 0 | — | 是 | 是 |
| 2008 | WON_PEACE | 15 | 93 | — | 是 | 是 |
| 2009 | LOST | 16 | 125 | heavy | 是 | 否 |
| 2010 | LOST | 22 | 126 | attack | 是 | 否 |
| 2011 | LOST | 13 | 123 | heavy | 是 | 否 |
| 2012 | WON_PEACE | 14 | 58 | — | 是 | 是 |
| 2013 | LOST | 18 | 123 | heavy | 是 | 否 |
| 2014 | WON_PEACE | 18 | 66 | — | 是 | 是 |
| 2015 | WON_PEACE | 19 | 47 | — | 是 | 是 |
| 2016 | LOST | 14 | 123 | heavy | 否 | 否 |
| 2017 | WON_PEACE | 14 | 10 | — | 是 | 是 |
| 2018 | WON_PEACE | 16 | 5 | — | 是 | 是 |
| 2019 | LOST | 13 | 125 | heavy | 是 | 否 |
| 2020 | LOST | 16 | 126 | heavy | 是 | 否 |

- 最终 BOSS 机制未改：P2 阈值 66%、P3 阈值 20%、`P1_P2_DAMAGE_MULT=0.21`、P3 放下武器（和平 `none`，无攻击/强控）、1 HP 钳制唯一血锁、三路和解（有效三连 / 任意 `heal` 符号 / 实际消耗 `heal_potion`·`purify_potion`）保持；`hero_shadow` seed 2001 现为干净 raw 的 `t12 LOST net112 attack`（旧残留值 `t10 LOST net118 heavy` 已随隔离修复消除，聚合仍 9/20 通关）。
- 常规 BOSS 12/12 可击杀、`hp_floor=-1`、无第二血锁、奖励/遗物/主题武器未改；玩家侧 `resources/`/`scripts/` 零 diff。

## 8. 收口门禁（定向测试 + 双 quick + legacy full 121）

### 8.1 定向测试（最终工作树/测试 HEAD，隔离 APPDATA/TEMP，legacy 环境）

所有日志位于 `logs/targeted/`，均为真实 `.tscn` 场景运行；无 SCRIPT ERROR / Parse Error：

| 测试 | 结果 |
|---|---|
| `tests/w12_band_contract_test.gd` | `W12BAND\|RESULT PASS (checks=1331 fails=0)` |
| `tests/w11_final_boss_test.gd` | `W11F\|RESULT PASS (checks=244 fails=0)` |
| `tests/p0_final_lethal_intercept_test.gd` | `P0FINAL\|RESULT PASS (checks=61 fails=0)` |
| `tests/boss_rhythm_test.gd` | `PASSED 182 / FAILED 0` |
| `tests/stage6_flow_test.gd` | `STAGE6\|RESULT PASS (checks=43 fails=0)` |
| `tests/w11b_f6_acceptance_test.gd` | `F6A\|RESULT PASS (checks=35 fails=0)` |
| `tests/t3k_intent_profile_test.gd` | `T3K\|RESULT PASS (checks=27 fails=0)`（快照 `8522297f…447a`，rooms 61 / archetypes 21 / probes 75 / chars 28348） |

另：`tools/monster_stage0_verify.py` = `STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0` PASS；`tools/monster_stage7_verify.py` = `STAGE7VERIFY|checks=668 fails=0` PASS；manifest = `MONSTERMANIFEST|RESULT PASS (total=61 normal=36 elite=12 boss=12 final=1 fails=0)`。

### 8.2 双口径 quick

- **legacy quick** `run_smoke.bat --quick`（隔离 APPDATA/TEMP，EXIT=0，外层日志 `logs/quick_legacy_outer.log`）：
  `SMOKE|RESULT PASS (checks=4261 total_checks=4263 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  Run D（内部 `smoke_full.log`）：房数常量=实测 **25**、回合常量=实测 **245**（`logs/quick_legacy_rund.txt`）。
- **node quick** `run_smoke.bat --quick --release`（隔离 APPDATA/TEMP，EXIT=0，外层日志 `logs/quick_node_outer.log`）：
  `SMOKE|RESULT PASS (checks=6067 total_checks=6069 fails=0 skipped=13)` / `LOGCHECK: OK (61 suite logs + 0 assertion steps)` / `[smoke] RESULT: ALL GREEN`；
  Run D：房数常量=实测 **28**、回合常量=实测 **275**（`logs/quick_node_rund.txt`）。

### 8.3 legacy full 121（代码/测试/常量 HEAD `4bd6f025` 单条运行）

- 单条运行（隔离 APPDATA/TEMP，EXIT=0，外层日志 `logs/full_legacy_outer.log`，`2026-12-20T18:17:19` 完成）：
  - 步骤 4：`SMOKE|RESULT PASS (checks=4261 total_checks=4263 fails=0 skipped=13)`；
  - `LOGCHECK: OK (120 suite logs + 1 assertion steps)`；
  - `[smoke] recorded last --full: 4bd6f025 at 2026-12-20T18:17:19`；
  - `[smoke] RESULT: ALL GREEN`；无失败套件。
  - Run D（内部 `smoke_full.log`）：房数常量=实测 **25**、回合常量=实测 **245**（`logs/full_legacy_rund.txt`）。

### 8.4 常量与新 raw 口径核对

- 旧常量（阶段 6 已钉）：legacy 4261 / 25 / 245、node 6067 / 28 / 275；本阶段生产代码/测试/常量无变更，双 quick 与 legacy full 读数与旧值一致（旧→新：**4261→4261 / 245→245，6067→6067 / 275→275**），故未重钉常量、无需二次重钉读数。
- 双口径 raw：阶段 7 唯一 raw 为 12 文件 / 11680 行；旧 raw 只读归档在 `archive_stage6_raw/`；`recorded last --full` 指向代码/测试/常量 HEAD `4bd6f025`（见 §8.3）。

## 9. 提交列表与证据索引

```text
3289db7e 开工 HEAD（阶段 6 最终BOSS 回报/证据/交接/台账）
0bcdf728 test(tools): 探针隔离修复 + 阶段 7 raw 重跑/汇总
1ac53898 data: 61 行/cells/唯一 raw 更新；旧 raw/旧带归档
4bd6f025 test: 去掉 KNOWN_DRIFT + 数据一致/最终验收断言（代码/测试/常量 HEAD）
docs(monster): 阶段 7 全量收口回报 + 交接/台账（本提交）
```

- 提交顺序遵循工单 §3：探针隔离/clean raw/工具 → 活跃数据/归档 → 去 KNOWN_DRIFT/验收断言 → docs；未 push。
- 证据索引（`docs/_evidence/monster_stage7_2026-12-20/`）：
  - `report.md`（本文）、`final_61_table.md`、`acceptance_summary.json`
  - `raw/`（阶段 7 唯一 12 JSON）、`archive_stage6_raw/`（旧 raw 只读 + `SHA256SUMS.txt`）、`archive_stage6_active.json`
  - `manifest.json`、`baseline_61.json`、`anomalies.json`（48 条）、`raw_diff_stage6_vs_stage7.json`、`stage6_to_stage7_diff.json`
  - `logs/`：`isolation_verify.log`、`stage0_verify.log`、`stage0_report.log`、`raw_diff.log`、`stage7_merge.log`、`stage6_summary.log`、`stage7_verify.log`、`known_drift_zero.log`、`targeted_summary.txt`、`targeted/*.log`、`quick_legacy_outer.log`、`quick_node_outer.log`、`full_legacy_outer.log`、`quick_legacy_rund.txt`、`quick_node_rund.txt`、`full_legacy_rund.txt`
  - `isolation_verify.json`（732 任务逐配置隔离验证）
  - `a2_node/`（阶段 7 A2 复核：`survival_results.json`、`a2_node.md`、`run.log`）
- 关键文件：`tools/monster_baseline_probe.gd`、`tools/monster_stage7_merge.py`、`tools/monster_stage7_verify.py`、`tools/monster_stage7_isolation_verify.py`、`tools/monster_stage7_raw_diff.py`、`tools/monster_stage6_merge.py`、`tools/monster_stage6_summary.py`、`tests/w12_band_contract_test.gd`、`tests/data/monster_band_final.json`、`tests/data/monster_band_exceptions.json`、`tests/data/final_boss_stage6_measured.json`。

## 附录 A：61 只最终验收表（与 `final_61_table.md` 一致）

| config_id | 怪物 | 幕/类型 | duty | HP base/eff | ATK base/eff | 甲 | 机制(gimmick) | 机制说明 | S3 中位(旧口径) | S3 真实中位 | 真实通关/死亡 | 通关% | 死亡% | 净损中位(封顶/原始) | 带/例外 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `a1_brute_none` | 重锤蛮兵 | 1/normal | base | 144/168 | 16/17 | 0 | normal_trait_gimmick | 首拍重击 / 之后每3拍一次重击 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 42.0 / 42.0 | 带 1–4 |
| `a1_bulwark_poison` | 毒壳壁垒 | 1/normal | base | 141/164 | 12/13 | 0 | normal_trait_gimmick | 入场24护甲 / 破甲后只跳过下一次攻击 / 每3拍补甲至24 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `a1_elite_brute_ice` | 寒铁精英 | 1/elite | output | 150/204 | 20/23 | 0 | w9_elite_gimmick | 锁轮拍叠甲+冻结1列 → 下一拍强化攻击×1.6必兑现 → 重击；破甲解冻并把强化攻击延后1拍；2层甲封顶后循环继续。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–3 |
| `a1_elite_caster_poison` | 毒疫术士 | 1/elite | operation | 184/250 | 17/20 | 0 | w9_elite_gimmick | 攻击挂毒+1、毒雾每回合+1（双路）；8层爆炸-30；爆炸前1拍公开层数，爆炸后停毒1拍。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 22.0 / 22.0 | 带 1–3 |
| `a1_hexer_none` | 窃语咒师 | 1/normal | operation | 108/147 | 12/14 | 0 | normal_trait_gimmick | 每3拍第1拍注废1列+0.5×攻击 / 目标列宣告时确定 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 7.0 / 7.0 | 带 1–4 |
| `a1_striker_light` | 辉光游侠 | 1/normal | build | 120/140 | 13/14 | 0 | normal_trait_gimmick | 每3拍第2拍架16甲 / 当拍未破则下拍重击×1.5 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 14.0 / 14.0 | 带 1–4 |
| `a1_swarm_ice` | 冰锋群蝠 | 1/normal | base | 85/99 | 10/11 | 0 | normal_trait_gimmick | 首拍冻结1列 / HP≤50%后每3拍双段60%×2 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 11.0 / 11.0 | 带 1–4 |
| `a1_trickster_dark` | 暗影诡匠 | 1/normal | operation | 114/155 | 14/16 | 0 | normal_trait_gimmick | 每3拍第1拍锁1列+0.5×攻击 / 目标列宣告时确定 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 8.0 / 8.0 | 带 1–4 |
| `a2_brute_dark` | 暮色蛮兵 | 2/normal | base | 161/355 | 14/20 | 0 | normal_trait_gimmick | 每3回合重击，意图可预告。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 59.0 / 59.0 | 带 2–4 |
| `a2_brute_none` | 铁臂蛮兵 | 2/normal | base | 161/355 | 14/20 | 0 | normal_trait_gimmick | 每回合首次受击+1铁胃（上限2） / 满2层下一拍改为重击并清层 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 59.0 / 59.0 | 带 2–4 |
| `a2_bulwark_light` | 圣壳壁垒 | 2/normal | build | 150/331 | 8/12 | 24 | normal_trait_gimmick | 入场24护甲 / 破甲后2拍补回14护甲（可循环，补甲拍仍攻击） | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 27.0 / 27.0 | 带 2–4 |
| `a2_bulwark_none` | 石壳壁垒 | 2/normal | build | 130/287 | 8/12 | 24 | normal_trait_gimmick | 入场24护甲 / 每次破壳本拍改为重击，随后补回10护甲 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 27.0 / 27.0 | 带 2–4 |
| `a2_caster_poison` | 毒雾术士 | 2/normal | operation | 120/309 | 11/17 | 0 | normal_trait_gimmick | 每3拍第1拍乱权（本回合带被污染），追加0.5×攻击 / 首次受击使你中毒2层 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 5.0 / 5.0 | 带 2–4 |
| `a2_elite_hexer_dark` | 深渊咒师 | 2/elite | operation | 173/445 | 13/21 | 0 | w9_elite_gimmick | 锁轮拍锁1列并向该列注1废铁；锁后强化攻击×1.45必兑现 → 恢复拍。 | 5.0 | 5.0 | 14/20 / 6/20 | 70.0 | 30.0 | 61.0 / 61.0 | 带 4–6 |
| `a2_elite_swarmking_fire` | 炎爆群王 | 2/elite | output | 260/669 | 6/9 | 0 | w9_elite_gimmick | P1每3拍自损3%（不致死）；HP<45%切冰、补甲28、循环改为 A H A，直伤×0.90但重击更密。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 17.0 / 17.0 | 带 4–6 |
| `a2_striker_dark` | 暗行游侠 | 2/normal | operation | 120/309 | 11/17 | 0 | normal_trait_gimmick | 入场目盲2回合（只藏预览，当前格仍可见） / 此后每4拍短目盲1回合；目盲期攻击×1.25 | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 17.0 / 17.0 | 带 2–4 |
| `a2_swarm_fire` | 炎锋群蝠 | 2/normal | base | 145/320 | 9/13 | 0 | normal_trait_gimmick | 每3拍第3拍双段攻击（65%×2） | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 18.0 / 18.0 | 带 2–4 |
| `a2_trickster_none` | 迷面诡匠 | 2/normal | build | 119/262 | 9/13 | 0 | normal_trait_gimmick | 每3拍第2拍夺盾：你65%护盾→自身护甲 / 无盾则你下回合伤害×0.7 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 30.0 / 30.0 | 带 2–4 |
| `a3_brute_light` | 辉铁蛮兵 | 3/normal | base | 161/671 | 8/16 | 0 | normal_trait_gimmick | 每3拍第1拍自身攻击×0.75，其余拍正常重击循环。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 39.0 / 39.0 | 带 3–6 |
| `a3_brute_none` | 深渊蛮兵 | 3/normal | base | 145/604 | 8/16 | 24 | normal_trait_gimmick | 入场24甲；每2拍第1拍重击；破甲让下一次重击延后1拍。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 51.0 / 51.0 | 带 3–6 |
| `a3_bulwark_fire` | 熔壳壁垒 | 3/normal | build | 170/708 | 8/16 | 24 | normal_trait_gimmick | 入场24甲；有甲时每回合首次受击使你灼烧+1；破甲后不再触发。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 61.0 / 61.0 | 带 3–6 |
| `a3_bulwark_none` | 黑曜壁垒 | 3/normal | build | 170/708 | 8/16 | 20 | normal_trait_gimmick | 入场20甲；每4拍第1拍补10甲；当前护甲每点使重击+2%（上限+50%）。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 44.0 / 44.0 | 带 3–6 |
| `a3_caster_ice` | 霜语术士 | 3/normal | operation | 380/1847 | 11/24 | 0 | normal_trait_gimmick | 每3拍第3拍冻结2列；下一拍直接攻击×1.25。 | 5.0 | 5.0 | 40/40 / 0/40 | 100.0 | 0.0 | 54.0 / 54.0 | 带 3–6 |
| `a3_elite_trickster_dark` | 终末庄家 | 3/elite | operation | 178/865 | 15/32 | 0 | w9_elite_gimmick | 发牌（注废1列+反噬2回合，每次3% maxHP）→ 跟注（玩家决定换不换符号）→ 收注（重击×1.25）。 | 13.5 | 6.0 | 1/20 / 19/20 | 5.0 | 95.0 | 110.0 / 152.0 | 带 11–14 |
| `a3_elite_warden_light` | 圣盾守关 | 3/elite | output | 190/923 | 14/30 | 0 | w9_elite_gimmick | 锁轮拍补甲并锁1列 → 真实攻击必兑现 → 强化重击×1.65；破甲取消强化攻击并开1拍恢复窗。 | 16.0 | 6.0 | 4/20 / 16/20 | 20.0 | 80.0 | 110.0 / 174.5 | 例外 |
| `a3_striker_light` | 圣辉游侠 | 3/normal | base | 190/792 | 9/18 | 0 | normal_trait_gimmick | 每3拍第3拍重击，其中35%伤害穿透护盾。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 48.0 / 48.0 | 带 3–6 |
| `a3_swarm_poison` | 毒针群蝠 | 3/normal | build | 520/2167 | 7/14 | 0 | normal_trait_gimmick | 每3拍第3拍双段攻击（60%×2），每段各附1层毒。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 20.0 / 20.0 | 带 3–6 |
| `a3_trickster_dark` | 深渊诡匠 | 3/normal | operation | 190/923 | 12/26 | 0 | normal_trait_gimmick | 每3拍第1拍吸能-3（当拍仍是直接攻击）。 | 4.0 | 4.0 | 40/40 / 0/40 | 100.0 | 0.0 | 63.0 / 63.0 | 带 3–6 |
| `abyssal_cantor` | 深渊咏者 | 2/elite | operation | 225/579 | 18/28 | 28 | w9_elite_gimmick | 固定锁同一列并咏唱（被打断后下一轮仍可再次咏唱）→ 下一拍重击；用另外两列满足「对子或同元素」即打断、清空护甲并退化为普通攻击。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 44.0 / 44.0 | 带 4–6 |
| `acid_golem` | 锈铁傀儡 | 1/elite | output | 175/238 | 12/14 | 26 | w9_elite_gimmick | 攻击拍补甲 → 锁轮拍冻结1列并附加腐蚀（护盾收益-35%）→ 重击；破甲解腐蚀并把重击延后1拍。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 14.0 / 14.0 | 带 1–3 |
| `annihilation_apostle` | 湮灭使徒 | 3/normal | base | 190/792 | 12/24 | 0 | normal_trait_gimmick | 每4拍第3拍250%重击，之后自损3%（不致死）。 | 5.0 | 5.0 | 20/20 / 0/20 | 100.0 | 0.0 | 65.0 / 65.0 | 带 3–6 |
| `annihilation_lord` | 湮灭领主 | 3/elite | output | 360/1750 | 10/21 | 0 | w9_elite_gimmick | 高倍率重击（每循环+10%，上限+40%，行动后自损6%不致死）→ 虚弱拍×0.8不追加干扰 → 普通攻击。 | 11.0 | 7.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 123.0 | 带 11–14 |
| `beguiling_lantern` | 迷魂灯笼 | 2/normal | operation | 150/386 | 12/19 | 0 | normal_trait_gimmick | 每3拍第1拍夺轮1列（宣告定列，短预警），追加0.5×攻击 / 其余两列仍可控 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 20.0 / 20.0 | 带 2–4 |
| `blasphemy_priest` | 邪颂祭司 | 2/elite | output | 270/694 | 6/9 | 0 | w9_elite_gimmick | 每4拍第2拍自损4%（不致死）→ 玩家+3毒 → 本次重击×1.5（真实预告）。 | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 19.0 / 19.0 | 带 4–6 |
| `collapsing_core` | 坍缩星核 | 3/normal | build | 185/771 | 7/14 | 0 | normal_trait_gimmick | HP首次低于40%时易伤2回合，易伤期间攻击+40%（只触发一次）。 | 6.0 | 6.0 | 20/20 / 0/20 | 100.0 | 0.0 | 41.0 / 41.0 | 带 3–6 |
| `corrupted_slime` | 腐化史莱姆 | 1/normal | base | 110/128 | 13/14 | 14 | normal_trait_gimmick | 每3拍第3拍为毒液攻击 / 伤害并附中毒1层 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `cracked_statue` | 裂石像 | 1/normal | operation | 120/163 | 12/14 | 20 | normal_trait_gimmick | 每3拍第2拍重击 / 首次破甲后下一拍行动失效 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 30.0 / 30.0 | 带 1–4 |
| `defiled_scribe` | 亵渎书吏 | 2/normal | operation | 155/399 | 13/21 | 0 | normal_trait_gimmick | 每次三连后下一拍反噬1回合 / 反噬期间重复同符号可付3% maxHP换符号（不致死） | 2.0 | 2.0 | 40/40 / 0/40 | 100.0 | 0.0 | 19.5 / 19.5 | 带 2–4 |
| `ember_golem` | 余烬傀儡 | 1/normal | build | 110/128 | 11/12 | 0 | normal_trait_gimmick | 每回合首次受火伤回8HP / 非火伤害后失衡2回合（承伤+30%） | 4.0 | 4.0 | 20/20 / 0/20 | 100.0 | 0.0 | 39.0 / 39.0 | 例外 |
| `final_watcher` | 终焉守望 | 3/elite | operation | 285/1385 | 10/21 | 32 | w9_elite_gimmick | 目盲拍只普通攻击 → 锁1列 → 锁轮后接重击（附加20%护盾穿透）；不再出现目盲回合重击/夺轮/乱权。 | 11.0 | 9.0 | 3/20 / 17/20 | 15.0 | 85.0 | 110.0 / 128.0 | 带 11–14 |
| `frost_bat` | 寒鳞蝠 | 1/normal | build | 105/122 | 10/11 | 0 | normal_trait_gimmick | 每次受击+1霜（上限5） / 满3层本拍改重击并清霜 | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `humus_worm` | 腐殖巨蠕 | 1/elite | operation | 167/227 | 13/15 | 0 | w9_elite_gimmick | 持续毒压；每4拍第4拍预告目标增益类别，下一拍剥离（可提前用掉）。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 16.0 / 16.0 | 带 1–3 |
| `riftsoul_wanderer` | 裂界游魂 | 3/normal | operation | 360/1750 | 20/43 | 0 | normal_trait_gimmick | 每3拍第3拍宣告同调（宣告拍同时造成直接伤害）；同调失败则本轮收益全无效（不追加重击）。 | 3.0 | 3.0 | 40/40 / 0/40 | 100.0 | 0.0 | 46.0 / 46.0 | 带 3–6 |
| `rust_blind_bat` | 锈盲蝠 | 1/normal | operation | 105/143 | 10/12 | 0 | normal_trait_gimmick | 首次受击后下一拍注废1列 / 此后每4拍第4拍注废+0.5×攻击（不叠加） | 1.0 | 1.0 | 40/40 / 0/40 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `shadow_acolyte` | 暗影信徒 | 2/normal | base | 145/320 | 12/18 | 0 | normal_trait_gimmick | 每4拍第2拍自损3% maxHP后重击×1.25 / 自损不致死 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 46.0 / 46.0 | 带 2–4 |
| `toxin_spore` | 毒孢菌 | 1/normal | build | 110/128 | 12/13 | 14 | normal_trait_gimmick | 入场10护甲 / HP首次<50%与<25%各放一次毒孢（毒+2） | 1.0 | 1.0 | 20/20 / 0/20 | 100.0 | 0.0 | 0.0 / 0.0 | 带 1–4 |
| `void_echo` | 虚空回响 | 3/normal | operation | 160/778 | 10/21 | 0 | normal_trait_gimmick | 每4拍第4拍完整重复上一拍直接攻击；上一拍非攻击则改为普攻。 | 6.0 | 6.0 | 40/40 / 0/40 | 100.0 | 0.0 | 79.0 / 79.0 | 带 3–6 |
| `void_whisperer` | 虚空低语者 | 2/normal | build | 145/320 | 10/15 | 0 | normal_trait_gimmick | 每3拍第3拍以65%重复上一拍直接攻击 / 上一拍非攻击则改为普通攻击 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 22.0 / 22.0 | 带 2–4 |
| `abyss_watcher` | 深渊监视者 | 3/boss | operation | 480/2519 | 7/16 | 35 | abyss_erosion_gimmick | 循环 A A H，每回合注废（宣告期定列）；P2<66% 每3拍预告、下拍停轮强制重转，注废×1.5、护甲40；P3<33% 注废×2、攻击×1.4、护甲45；强制重转/吞噬后一回合不追加注废。净化、留攻击列、空档爆发。 | 13.0 | 11.0 | 6/20 / 14/20 | 30.0 | 70.0 | 110.0 / 111.0 | 带 10–13 |
| `acid_ghoul` | 酸蚀恶鬼 | 1/boss | operation | 220/323 | 15/18 | 10 | acid_bomb_gimmick | 毒液攻击挂2毒、纯毒拍只挂毒；10层爆炸-30（提前1拍公开），爆炸后毒囊暴露1拍仍会攻击。清净、暴露窗爆发。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 20.0 / 20.0 | 带 1–3 |
| `brittle_gargoyle` | 碎裂石像鬼 | 1/boss | operation | 270/397 | 25/30 | 8 | glass_cannon_gimmick | 石壳/石翼固定轮换：奇数拍反弹石屑（击杀一击不反弹），偶数拍展开不反弹并改多段小攻击。护盾挡反弹、展开窗爆发。 | 2.0 | 2.0 | 20/20 / 0/20 | 100.0 | 0.0 | 35.0 / 35.0 | 带 1–3 |
| `cocoon_sentinel` | 茧居石雕 | 1/boss | output | 205/301 | 16/19 | 50 | cocoon_cycle_gimmick | 4拍开合：闭合3拍补甲50+回血4+注废；开合1拍甲0并强制重击。主动破甲可让闭合期缩短1拍。攒资源进开合爆发。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 48.0 / 48.0 | 带 1–3 |
| `frozen_urn` | 冰封铁瓮 | 1/boss | operation | 220/323 | 17/21 | 24 | rust_armor_gimmick | 每3拍第1拍叠甲+10并冻结1列；HP<50%冻结2列并提前1拍预告；特殊三连破甲=解冻+取消下一次强化重击。破甲、清净。 | 3.0 | 3.0 | 20/20 / 0/20 | 100.0 | 0.0 | 38.0 / 38.0 | 带 1–3 |
| `grand_inquisitor` | 耻辱审判官 | 3/boss | operation | 430/2257 | 7/16 | 25 | shame_counter_gimmick | 循环 A H A；罪业只记空转与重复同符号（攻击×(1+罪业×0.10)）；P2<66% 提前1拍预告、下回合剥盾，剥盾后一回合不剥盾（攻击×0.9）；P3<33% 罪业归零、低血伤害×2、攻击不停。少空转、避重复、抓间隙输出。 | 12.0 | 8.0 | 4/20 / 16/20 | 20.0 | 80.0 | 110.0 / 135.0 | 带 10–13 |
| `hero_shadow` | 勇者的阴影 | 3/boss（最终） | none | 535/3033 | 30/69 | 40 | shadow_projection_gimmick | P1每2回合复刻前8个BOSS机制之一；P2<66%追加Act3机制并回敬符号；P3<20%放下武器，无法击杀——任意三连/治疗符号/恢复净化消耗品即和解通关。 | 15.0 | 15.5 | 9/20 / 11/20 | 45.0 | 55.0 | 110.0 / 111.0 | 只记录（不设硬带） |
| `manic_elementalist` | 躁怒元素使 | 2/boss | output | 325/903 | 8/13 | 15 | bipolar_phase_gimmick | P1 攻击×2、每3拍自损4%（不致死）；HP<50%切冰、补甲45、攻击×0.90并引入夺轮（循环 A S H）。P1抢攻，P2换火系/破甲。 | 7.0 | 12.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 112.5 | 带 6–8 |
| `maze_whisperer` | 迷宫低语者 | 2/boss | operation | 330/916 | 18/30 | 25 | whisper_lock_gimmick | 6拍轮转：注废→攻击→锁轮→强化攻击×1.5→乱权→攻击，每次干扰后必接直接攻击；HP<50%用混乱替换注废，无隐性随机乱权。净化、锁后强化拍防御、间隙输出。 | 7.0 | 7.0 | 20/20 / 0/20 | 100.0 | 0.0 | 51.0 / 51.0 | 带 6–8 |
| `nameless_void` | 无名虚空 | 2/boss | output | 300/833 | 18/30 | 20 | emotional_vacuum_gimmick | 每3拍封锁1拍（提前1拍预告、到期自动恢复）：封锁拍攻击×0.8，P1封护符、P2封锁升级为护符/技能交替。依靠武器/消耗品与集中输出。 | 7.0 | 6.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 138.0 | 带 6–8 |
| `scale_inquisitor` | 天平审判官 | 2/boss | operation | 285/791 | 17/28 | 25 | compulsion_rule_gimmick | 循环 律法→攻击→重击：宣告拍同时0.5×攻击，按真实带选可达律法；达成下次攻击×0.5，违逆重击×2（只乘一次）；HP<50%补甲并锁消耗品槽。遵律、换符号、防御。 | 8.0 | 6.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 122.0 | 带 6–8 |
| `shattered_king` | 碎裂魔王 | 3/boss | output | 600/3149 | 7/16 | 20 | split_ego_gimmick | P1 循环 A A H、火属性高攻；P2<66% 切冰、循环 A H A、每回合叠甲+8（上限45）；P3<33% 切毒、循环 A A H、每回合挂毒2层；切换拍僵直不叠甲、不挂新毒，切换拍仍攻击。按阶段换元素、破甲、清净。 | 10.0 | 11.0 | 5/20 / 15/20 | 25.0 | 75.0 | 110.0 / 129.0 | 带 10–13 |
| `whispering_cultist` | 呓语教徒 | 2/boss | operation | 300/833 | 20/33 | 25 | whisper_lock_gimmick | 固定循环 锁轮→强化攻击×1.6（必兑现）→普通攻击；锁后不追加干扰。锁轮拍锁1列（宣告期定列），净化、利用锁符、间隙输出。 | 7.0 | 5.0 | 4/20 / 16/20 | 20.0 | 80.0 | 110.0 / 173.0 | 带 6–8 |
