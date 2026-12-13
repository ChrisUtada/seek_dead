# 战前单卡确认 + 歇页回归 · 实施与验收（2026-12-13）

> 工单：战前单卡确认 + 歇页回归。只改节点进入交互与固定节点公开卡面，
> 不改商店库存/货架、不改敌人/ria/难度、不伪造三选一或多按钮。
> 起步 HEAD：`bd9a6943`。

## 1. 流程（改后）

| 位置 | 行为 |
|---|---|
| 节点 1（每幕固定普通战） | 章节头确认后直接开打；不进歇页、不显示战前商店按钮 |
| 固定节点 4/7 精英、8 营地、9 Boss、后续固定普通 | 歇页只出一张确认卡：`普通战斗 / 精英战斗 / 营地 / 挑战首领`；只公开类型与通用说明，不泄露敌人身份/属性/机制 |
| 单候选（幕间/方向战） | 只出一张卡；点击才进入（不再自动 `node_choose(0)`） |
| 多候选 | 2/3 张卡，按合法数自适应；点击才进入 |
| 商店按钮 | 歇页常驻，固定卡/候选卡旁可见；打开不推进、不重掷；关闭/ESC 回同一张卡 |
| 宝箱/事件结算 | 仍用「继续」按钮；营地结算后直接推进到节点 9 并出「挑战首领」卡 |

## 2. 代码

- `run_nodes.gd`
  - 节点字典新增 `entered`（`_make_nodes`），随 `_serialize_node` / `from_dict` 入档；
    读档只恢复当前节点的 `entered`，旧档无字段时由控制器按本幕已生成房数兜底推断。
  - 新增 `fixed_node_view()`：按节点 kind 走 `_public_view`，产出固定节点确认卡；
    `reward_battle` 零合法方向也返回「普通战斗」确认卡，不泄露敌人。
- `battle_hud.gd`
  - 新增 `node_fixed_confirmed` 信号；`show_node_fork(views, fixed, title)` 支持固定卡模式，
    单张卡也抓键盘焦点（回车可确认）；`apply_interroom_entry` 透传 `fixed/title`。
  - 固定卡点击只发 `node_fixed_confirmed`，不携带 index；原岔路卡仍发 `node_choice_confirmed(index)`。
- `duel_controller.gd`
  - `_node_present_current`：节点 1 直接 `_node_enter_current`；固定节点出卡等待；
    单/多候选统一出卡，删除单候选自动进入与固定节点自动进入。
  - 新增 `_on_node_fixed_confirmed` 与 `_node_entered`，点击前/读档后重复进入一律被拒绝。
  - `_node_advance_and_present`：固定节点未点卡时任何“推进”只恢复确认卡并保持 `in_interroom`。
  - `_node_resume_after_load`：固定节点未进入 → 回到同一张卡，不自动开战。
  - `_refresh_interroom_entry`：固定节点/零合法方向出单张确认卡；已选定的 choice 节点仍走
    宝箱/事件「继续」或营地「挑战首领」按钮。
  - `_linear_camp_settle`：营地结算即收起弹层，随后推进到节点 9 确认卡；商店入口不推进。
- `tests/smoke_root.gd`：节点 bot 新增固定卡点击与零合法方向确认卡点击；其余战斗/特殊房路径不变。

## 3. 测试

### 3.1 定向套件

| 套件 | 结果 | 覆盖 |
|---|---|---|
| `node_fork_ui_contract_test` | `PASS checks=150` | 单候选一张卡点击、4/7/8/9 固定确认卡（不泄露敌人）、营地→节点 9 卡、首领卡存档/读档/商店开关、事件/宝箱「继续」 |
| `node_mode_flow_contract_test` | `PASS checks=383` | 节点 1 直接开打且无商店按钮、固定卡点击进入、单方向/零方向确认卡、三幕全流程与常量 |
| `node_shop_room_contract_test` | `PASS checks=67` | 常驻商店入口可见性、打开不推进、关闭恢复岔路卡 |
| `run_save_contract_test` | `PASS checks=154` | 节点存档/读档与候选恢复 |

工单 §4 对应：1 节点 1 直接/无商店；2 精英 4/7 单卡点击；3 营地 8 / Boss 9 单卡点击；
4 单候选一张卡点击；5 多候选 2/3 张点击；6 商店可见且离开不推进；7 读档回同一张卡、不自动开战。

### 3.2 三条反例（临时改坏 → 必红，已还原并复绿）

| 反例 | 注入 | 红证 |
|---|---|---|
| A 固定节点自动进入 | `_node_present_current` 固定分支直接 `_node_enter_current()` | `NODEFORKUI|RESULT FAIL (checks=150 fails=9)`：营地后无「挑战首领」卡、首领卡存档/商店/点击全红 |
| B 单候选自动进入 | 候选只有一个时自动 `node_choose(0)` | `NODEFORKUI|RESULT FAIL (checks=150 fails=4)`：`C2 单候选点击前不选定/显示一张确认卡/只有一张卡/不生成房间` |
| C 节点 1 进歇页 | 节点 1 不直接开打，改为 `in_interroom=true` | `NODEFLOW|RESULT FAIL (checks=30 fails=2)`：`B1 确认后直接进节点 1 普通战`、`B1 节点 1 战前不显示商店按钮`，随后流程无法推进 |

## 4. 存档语义

- 固定节点歇页时 `entered=false` 入档；读档回到同一张卡（`in_interroom=true`），不生成 Boss/精英房。
- 点击确认卡才 `materialize_node` → `entered=true` → 追加一间房；重复点击/重复读档不重复结算。
- 商店打开只改 `_node_shop_overlay` 与 UI，不改 `run_nodes.index`/`ROOMS`；关闭恢复卡片。
- `SAVE_VERSION` 仍为 2；旧 v2 档无 `entered` 字段时按本幕已生成房数推断，不影响旧档读取。

## 5. 闸门

| 口径 | 结果 |
|---|---|
| node quick 第 1 次（`--release --quick`） | `SMOKE|RESULT PASS (checks=4933 total_checks=4935 fails=0 skipped=13)`，`[smoke] RESULT: ALL GREEN` |
| node quick 第 2 次（独立进程） | 同读数 `4933/4935/0/13`，`ALL GREEN` |
| legacy quick（干净串行） | `SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)`，`LOGCHECK: OK (61 suite logs)` |
| legacy full 121 | `LOGCHECK: OK (120 suite logs + 1 assertion steps)`，`[smoke] RESULT: ALL GREEN` |

- 常量未漂移：node `EXPECTED_CHECKS_NODE=4933`、`RUN_D_EXPECT_ROOMS_NODE=28`、
  `RUN_D_EXPECT_TOTAL_TURNS_NODE=215`；legacy `3738 / 25 / 194`。
- 收尾清理 HUD 未引用的成员字段后，node quick 与 legacy quick 在最终代码上复跑，
  读数同上且 `ALL GREEN`；legacy full 121 在该清理前一次 `ALL GREEN`（清理仅删除未引用变量）。
- 说明：第一次 legacy quick 与 node quick 有重叠，后启动的 smoke 清掉了前者
  `%TEMP%\smoke_*.log`，导致 44 条 `missing expected log`（套件本身全 PASS）。
  该次不作为验收读数；其后所有闸门严格串行，legacy quick 复跑 `LOGCHECK: OK`。
