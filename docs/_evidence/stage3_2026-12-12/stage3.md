# Stage 3 · 最终 UI + 读档全流程 + 全量回归

- 日期：2026-12-12
- 起点 HEAD：`3bdd1cee`（Stage 2 回报）
- 口径：legacy = `SEEK_DEAD_LEGACY_NODES=1`；node = `run_smoke.bat --release`
- 本段收口，不改怪物/权重/ria/Draft 次数。

## 1. 环境自检

- `run_smoke.bat --core`：ALL GREEN，15 步，`SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)`。
- 起步双口径常量：node `4618 / 28 / 219`；legacy `3738 / 25 / 194`。
- Stage 2 的方向卡确认为最小版，本段替换为最终 UI。

## 2. 最终 UI（37 项）

### 2.1 奖励方向卡（节点 2/3/6）

| # | 项 | 结果 | 证据 |
|---|---|---|---|
| 1 | 只允许「普通战斗」 | PASS | `NODEFORKUI C5 方向卡标题 = 普通战斗` |
| 2 | 方向名：符号改造 | PASS | `C5 方向卡只给方向名与战后偏向` |
| 3 | 方向名：回路 | PASS | 同上 |
| 4 | 方向名：转轮操控 | PASS | 同上 |
| 5 | 方向名：生存资源 | PASS | 同上 |
| 6 | 「本次战后奖励偏向该方向」 | PASS | `C5 方向卡字段仅五项` + desc 精确等值 |
| 7 | 不显示敌人名 | PASS | `C5 方向卡不泄露敌人/品质/概率`（blob 不含「敌人」） |
| 8 | 不显示敌人图 | PASS | 方向卡只含 `index/kind/title/desc/reward_tag`，无 texture |
| 9 | 不显示元素 | PASS | 同上（公开字段白名单） |
| 10 | 不显示血量/攻击 | PASS | blob 不含「血」「攻」 |
| 11 | 不显示行为族/机制 | PASS | 同上（无 `mechanic/behavior` 字段） |
| 12 | 不显示具体奖励/回路/武器 | PASS | 公开字段无奖励 id；`C5 不泄露敌人路径` |
| 13 | 不显示品质/概率/预计收益 | PASS | blob 不含「品质」「%」「概率」 |
| 14 | 不显示推荐/适合/高风险/性价比 | PASS | desc 精确等值，无这些词 |
| 15 | 不显示后续节点/地图；两卡不用颜色暗示 | PASS | `C5 两方向卡不使用颜色暗示优劣`（modulate + font_color 相同） |
| 16 | UI 不展示敌人 | PASS | `NODEFORKUI C5 方向卡不泄露敌人路径` / `NODES N9 方向卡不泄露敌人` |

### 2.2 幕间卡

| # | 项 | 结果 | 证据 |
|---|---|---|---|
| 17 | 商店 = 购买补给 | PASS | `C1 商店卡文案「购买补给」` |
| 18 | 事件 = 未知遭遇 | PASS | `C1 事件卡文案「未知遭遇」` |
| 19 | 宝箱 = 一件未知物品 | PASS | `C1 宝箱卡文案「一件未知物品」` |
| 20 | 不显示事件名/选项 | PASS | `C1 事件不展示选项` + `C1 卡面不泄露冻结事件名/物品` |
| 21 | 不显示宝箱内容/具体奖励 | PASS | `C1 卡面不泄露冻结事件名/物品` |
| 22 | 3/2/1/0 自适应 | PASS | `E6 幕间 3 个候选`、`E6 双候选`、`C2 单候选直接进入`、`N4 零类合法 → 无候选` |
| 23 | 有合法候选必须选 | PASS | `C2 有合法候选时必须选择，不能跳过推进` |
| 24 | 取消只清选择、不推进 | PASS | `C2 取消不推进节点` / `不生成房间` / `仍停留幕间`；`EVENT UI4 取消重置选择留在页` |
| 25 | 不提供跳过 | PASS | `C6 方向卡不提供跳过`；固定节点无单选项 |

### 2.3 固定节点

| # | 项 | 结果 | 证据 |
|---|---|---|---|
| 26 | 节点 1/4/7/8/9 直接推进，无单选项 | PASS | `B1 幕 X 节点 Y 固定节点不弹单选项`（15 条）；`N9 固定节点无 reward_tag` |
| 27 | 精英只显示「精英战斗」 | PASS | `NODEFORKUI C5 精英` / node 4/7 固定进入；卡面标题不含身份 |
| 28 | 营地 25%/二选一沿用 | PASS | `CAMP` 契约未改；营地前后读档一致 |
| 29 | Boss 章节头与信息公开沿用 | PASS | `B3 章节头` / `E1 最终 Boss` |
| 30 | 不显示地图/敌人/对策提示 | PASS | 固定节点无卡面；公开字段白名单 |

### 2.4 输入与布局

| # | 项 | 结果 | 证据 |
|---|---|---|---|
| 31 | 数字键 1/2/3 确认 | PASS | `C6 数字键 2 确认第二张` |
| 32 | 方向键移动焦点 + 回车确认 | PASS | `C6 方向键移动焦点`、`C6 方向键+回车确认第二张` |
| 33 | 鼠标同效 | PASS | 卡片 `pressed` → `_on_node_fork_card_pressed`（C2 确认/重复确认） |
| 34 | 焦点可见 | PASS | `C2 卡片可获键盘焦点`、`C2 首张卡默认获得焦点` |
| 35 | 重复点击不重复结算 | PASS | `C6 锁定后数字键不重复结算`、`C2 锁定后重复确认不再生成房间` |
| 36 | 取消不推进 | PASS | `C2` ESC 菜单关闭后 index/ROOMS 不变 |
| 37 | 480×270 / 960×540 / 1440×810 无裁字/遮挡/越界 | PASS | `C6 {480x270,960x540,1440x810} 方向面板不越界`、`卡片在行内`、`文字不裁切`（每分辨率 4 卡 × 2 标签，共 24 条） |

补充：`C6 打开/取消方向卡不消耗节点 RNG`、`C6 UI 不消耗全局 RNG`。

## 3. 读档全流程（7 点，不重掷、不重复结算）

| # | 点位 | 字段 | 证据 |
|---|---|---|---|
| 1 | 节点 2/3/6 战斗后、Draft 领取前 | `node_reward_tag`、当前节点方向、Draft 视图 | `C5 战后 Draft 带 reward_tag`；`C5 读档回到节点 2`；`C5 读档保留节点方向`；`C5 读档不重掷、当前方向不丢` |
| 2 | 幕间选择前 | 候选逐项、ROOMS、节点位置 | `B4 读档后候选逐项一致`；`读档后节点位置不变`；`读档后 ROOMS 数量不变` |
| 2 | 幕间选择后 | 特殊房内容、候选、方向字段 | `L 幕间选择后特殊房内容不重掷`；`候选逐项一致`；`方向字段一致` |
| 3 | 精英战前 | path/kind/enemy/rooms/node/tag | `L 精英战前读档逐字段一致` |
| 3 | 精英战后 | 同上 + hp_max | `L 精英战后读档逐字段一致` |
| 4 | 营地前 | path/kind/rooms/node/tag | `L 营地前读档逐字段一致` |
| 4 | 营地休整后 | path/kind/rooms/node | `L 营地休整后读档逐字段一致` |
| 5 | 幕底 Boss 前 | path/kind/rooms/node/tag | `L 幕底 Boss 前读档逐字段一致` |
| 5 | 幕底 Boss 战后 | 同上 + hp_max | `L 幕底 Boss 战后读档逐字段一致` |
| 6 | 最终 Boss 前 | path/kind/enemy/rooms/node/tag/final_boss | `L 终局 Boss 前读档逐字段一致` |
| 6 | 最终 Boss 战后 | 不写档（通关清档） | `E1 通关最终 Boss 后无存档` |
| 7 | 旧档 v1 | 过期提示、清档、保留大厅/元进度 | `C5b 版本 1 旧局读档被拒`、`给出过期提示`、`存档已清理`、`过期回整备保留大厅/元进度` |

## 4. 测试与反例

### 4.1 新增断言（3.1）

- 节点 1/精英/Boss/商店/事件/宝箱奖励不带 `reward_tag`：`B1 幕 X 节点 Y ... 奖励不带 tag`。
- `reward_tag` 作用于三个槽与重抽：`N9 tag 三槽命中次数 > 基线`（slots 0/1/2）、`N9 重抽保留 tag`。
- 固定节点不出现单选项：`B1 幕 X 节点 Y 固定节点不弹单选项`（每幕 5 条）。
- 方向卡/幕间卡不泄露：`C5` / `C1` / `N9` 白名单与冻结内容比对。
- 3/2/1/0 与「有候选必须选」：`E6`、`C2`、`N4`。
- 事件 seen/used：`N5 未进入事件前不写 seen/used`、`N5 进入事件 → 写 seen`、`N5 进入事件未结算 → 不写 used`、`N5 成功结算 → 写 used`、`L 事件放弃写 seen` / `不写 used`。

### 4.2 反例（注入后必须红，还原后绿）

| 反例 | 注入 | 红结果 | 还原 |
|---|---|---|---|
| 方向卡显示敌人/奖励 | 方向 desc 追加「敌人：裂石像」 | `NODEFORKUI FAIL 4`：`C5 方向卡只给方向名与战后偏向` ×2、`C5 不泄露敌人/品质/概率` ×2（exit 1） | PASS 110 |
| 固定节点也弹单选项 | 固定节点进入后调用 `apply_interroom_entry("cards", ...)` | `NODEFLOW FAIL`：`B1 ... 固定节点不弹单选项` 15 条（exit 1） | PASS 338 |
| 允许 v1 旧档继续 | `save_version` 校验放行 1 | `RUNSAVE FAIL 3`：`C5b 版本 1 旧局读档被拒`、`给出过期提示`、`存档已清理`（exit 1） | PASS 154 |
| 节点 1/精英/Boss 也带 tag | `_make_nodes` 固定节点写入 `reward_tag` | `NODES FAIL 5`：`N9 固定节点 1/4/7/8/9 无 reward_tag`（exit 1） | PASS 251 |
| 去掉读档 tag 恢复 | `run_save` 与 `_node_resume_after_load` 两处 tag 恢复都清空 | `NODEFLOW FAIL 6`：`L 幕间选择后方向字段一致` ×3、`B1 ... 方向战战后 Draft 带同 tag` ×3（exit 1） | PASS 338 |

### 4.3 套件读数（独立进程）

| 套件 | checks | fails |
|---|---|---|
| `run_nodes_contract_test` | 251 | 0 |
| `node_mode_flow_contract_test` | 338 | 0 |
| `node_fork_ui_contract_test` | 110 | 0 |
| `run_save_contract_test` | 154 | 0 |
| `node_shop_room_contract_test` | 33 | 0 |

## 5. 全量门禁

### 5.1 node `--quick`（exit 0）

```
[summary] signature out-of-band count skipped: step 50 did not run in this tier
[logcheck] whitelist scan: only this run's expected step logs, missing log = FAIL ...
LOGCHECK: OK (61 suite logs + 0 assertion steps)
[smoke] RESULT: ALL GREEN
SMOKE|RESULT PASS (checks=4618 total_checks=4620 fails=0 skipped=13)
```

### 5.2 legacy `--quick`（exit 0）

```
LOGCHECK: OK (61 suite logs + 0 assertion steps)
[smoke] RESULT: ALL GREEN
SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)
```

### 5.3 legacy `--full` 121 步（exit 0，单条前台口径，隔离 APPDATA）

跑数 HEAD：**`c691df70`**（含 `1847517d` feat(ui) 与 `7de7711f` test(ui)）。

```
[121/121] 事件 UI 契约：选项/支付/禁用原因 / 目标选择 / 取消 / 放弃 / 旧事件 / 键盘鼠标 / 不耗 RNG ...
  ok
[summary] signature out-of-band count (display only, does not affect exit code) ...
[smoke] DEV: 0 (signature out-of-band + structural exceptions)
[logcheck] whitelist scan: only this run's expected step logs, missing log = FAIL ...
LOGCHECK: OK (120 suite logs + 1 assertion steps)
[smoke] recorded last --full: c691df70 at 2026-12-12T22:28:13
[smoke] RESULT: ALL GREEN
SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)
```

- 121/121 步 `ok`，0 FAIL。
- release full 的 3 个 LOGCHECK 噪声未复跑；正式 full 仍走 legacy，沿用既有说明。

### 5.4 作废读数

首次 full 记录为 `3bdd1cee at 2026-12-12T20:52:46`：当时 Stage 3 变更只在工作树、尚未提交，
`recorded last --full` 的哈希早于 `1847517d/7de7711f`，不能作为 Stage 3 收口证据。
该读数已作废，以 §5.3 的 `c691df70` 重跑为准。

## 6. 常量（旧 → 新）

| 常量 | 旧 | 新 | 说明 |
|---|---|---|---|
| `EXPECTED_CHECKS_NODE` | 4618 | 4618 | 两次独立 node 读数均为 4618/4620/0/13 |
| `EXPECTED_CHECKS` | 3738 | 3738 | legacy quick + full 均 3738/3740/0/13 |
| `RUN_D_EXPECT_ROOMS_NODE` | 28 | 28 | `max_room` 语义不变 |
| `RUN_D_EXPECT_TOTAL_TURNS_NODE` | 219 | 219 | seed 404 两次独立读数一致 |
| `RUN_D_EXPECT_ROOMS_TOTAL` | 25 | 25 | legacy 未变 |
| `RUN_D_EXPECT_TOTAL_TURNS` | 194 | 194 | legacy 未变 |

两次独立 node 读数（独立进程、隔离 APPDATA）：

```
SMOKE|RESULT PASS (checks=4618 total_checks=4620 fails=0 skipped=13)
SMOKE|RESULT PASS (checks=4618 total_checks=4620 fails=0 skipped=13)
```

Stage 3 只改 UI 卡面/键盘焦点，不触碰战斗随机流；`C6 UI 不消耗节点/全局 RNG` 是常量不漂移的直接原因。

## 7. A2 / Run D / 生存分布（只记录，不调参）

### 7.1 Run D

- seed 404，node：房数 28，`max_room` 28，总回合 219（常量断言 PASS）。
- seed 404，legacy：房数 25，总回合 194（常量断言 PASS）。
- 相对 Stage 2：无变化。

### 7.2 A2 含成长存活（node，20 seeds × 3 幕）

原始读数：`a2_node/survival_results.json`（454 行 / 60 幕跑，elapsed 223.9s）。
汇总：`a2_node/a2_node.md`。

| 幕 | 幕跑 | 死亡 | 幕终 HP≥60% | 幕终 HP 中位 |
|---|---|---|---|---|
| ACT1 | 20 | 17 | 1/20 | 0.000 |
| ACT2 | 20 | 20 | 0/20 | 0.000 |
| ACT3 | 20 | 20 | 0/20 | 0.000 |
| 合计 | 60 | 57 | 1/60 | 0.000 |

- 指标 B（连续 3 房不治疗不死）：41/300 = 13.7%（ACT1 32.0% / ACT2 9.0% / ACT3 0.0%）。
- 三房均不死：100/300（33.3%）；三房均未治疗：151/300（50.3%）。
- 与 `w21_a2_2026-12-12/a2_node.md` 逐项一致：死亡 57、≥60% 1/60、B 41/300、Top 死亡位置同表。
- 只记录，不调怪物/权重/ria。

## 8. 提交清单

| # | 提交 | 内容 |
|---|---|---|
| 1 | `1847517d` | feat(ui)：方向/幕间卡定稿文案与方向键焦点 |
| 2 | `7de7711f` | test(ui)：最终 UI 37 项、读档 7 点与五条反例护栏 |
| 3 | `cfa2f2a0` | docs：Stage 3 收口回报与交接/台账更新 |
| 4 | `1cbf8925` | docs：Stage 4 只读观测读数 |

说明：本段常量未漂移（node 4618/28/219、legacy 3738/25/194），`tests/smoke_root.gd`
无需改动，因此没有独立的 `test(smoke)` 提交；门禁读数直接来自现有 smoke。
