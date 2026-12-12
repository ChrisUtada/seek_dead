# 常驻商店库存（组合 A）· 回报证据

> 工单：2026-12-12 组合 A。范围只动商店；事件/宝箱内容、UI、结算、曝光队列均未改。
> 完成日：2026-12-13。运行：Godot 4.7 headless，隔离 APPDATA。

## 1. 库存模型

- 每幕 2 次库存，均走既有 `shop_system.roll_shop()`（同槽位/价格/品质/排除规则）。
- 库存 1：`ensure_node_stock(act)` 在本幕第一次呈现节点（进入节点 1 前）生成。
- 库存 2：精英 1（节点 4）战斗与 Draft 完全结算后，`_node_advance_and_present()` 调
  `refresh_node_stock_after_elite1(act)` 刷新一次；`node_stock_refreshed` 防重复。
- 生成后冻结：打开/关闭/反复点击/读档都不重掷；付费重抽沿用既有递增价与上限，
  `reroll_used` 按库存重置（库存 1/2 各自从 0 起，不跨库存累计）。
- 售罄格保留 `sold`；入口仍可打开，不自动补货；下一幕回到库存 1。
- 未新增货币/物品/折扣/免费重抽，未改价格公式。

## 2. 常驻入口与节点 5

- HUD TopBar 新增「商店」按钮（`ShopBtn`），仅在节点模式歇页、无覆盖层、无章节头挂起时可见。
- 战斗/奖励/事件/宝箱覆盖层期间隐藏并禁用；打开商店会收起岔路卡/下一房按钮；
  商店界面开启时其它歇页入口不可点。
- 离开/ESC 只关商店回歇页，不推进节点、不结算战斗（不走旧 `_linear_shop_leave`）。
- 打开、离开、购买、重抽后都写存档。
- 节点 5：`_interlude_candidates()` 只生成 event→chest（合法 2/1/0）；零候选时直接跳过节点 6，
  不发补偿；节点类型仍是 interlude；不再出现单选项画面。旧 shop 房分支保留给 legacy。

## 3. 存档字段

- `node_shop = {act, gen, refreshed, reroll_used, offers}`，`offers` 保留
  path/kind/price/sold/tier 等既有字段。
- `SAVE_VERSION` 保持 2，未抬版本。
- v2 旧档无 `node_shop`：按当前幕与节点位置重建一次（节点 4 之后为库存 2），之后正常写回。

## 4. 测试读数（独立进程，隔离 APPDATA）

| 套件 | 结果 |
|---|---|
| NODESHOP（新增/重写） | `NODESHOP\|RESULT PASS (checks=67 fails=0)` |
| NODES | `NODES\|RESULT PASS (checks=251 fails=0)` |
| NODEFLOW | `NODEFLOW\|RESULT PASS (checks=349 fails=0)` |
| NODEFORKUI | `NODEFORKUI\|RESULT PASS (checks=105 fails=0)` |
| RUNSAVE | `RUNSAVE\|RESULT PASS (checks=154 fails=0)` |
| EVENTUI | `EVENTUI RESULT: 40 checks, 0 fails` |
| SHELF（legacy 商店） | `SHELF\|RESULT PASS (checks=57 fails=0)` |
| SHOPTOOLTIP（legacy） | `SHOPTOOLTIP\|RESULT PASS (checks=35 fails=0)` |
| F09（legacy 价格） | `F09 RESULT: 24 checks, 0 fails` |
| T15QUOTA（legacy 武器配额） | `T15QUOTA RESULT: 20 checks, 0 fails` |
| CHESTREVEAL | `CHESTREVEAL\|RESULT PASS (checks=12 fails=0)` |

NODESHOP 覆盖：入口可见/战斗与覆盖层挡住、打开与离开/ESC 不推进、库存 1→2、
打开/关闭/读档不重掷、售罄可开不补货、重抽递增价+上限、下一幕库存 1、
购买只扣金且不触发战斗/精通/Draft 配额、节点 5 只含 event/chest、v2 旧档无字段重建并写回。

## 5. 三条反例（注入后必须红，还原后绿）

| # | 注入 | 红读数 | 还原 |
|---|---|---|---|
| 1 | `ensure_node_stock` 去掉同幕早退，每次进入都重掷 | `NODESHOP\|RESULT FAIL (checks=51 fails=4)`：打开商店不重掷 / 重开保留 sold / 关闭重开不重掷 / 读档保留售罄 | 62 PASS |
| 2 | 节点 5 候选重新塞回 shop | `NODESHOP FAIL (54 checks, 9 fails)`「不含 shop / 最多 2 张 / 只有 event/chest」；`NODES FAIL (251 checks, 5 fails)` N2/N4 | 两边回绿 |
| 3 | 离开商店时先选卡再 `advance()` | `NODESHOP FAIL (51 checks, 3 fails)`：离开不推进 / ESC 不推进 / 库存 2 新货架 | 62 PASS |

## 6. 门禁

双 quick（隔离 APPDATA，run_smoke.bat）：

```
# node quick 读数 1/2（常量尚未重钉，唯一红就是常量本身）
FAIL  覆盖收敛：checks 恒为 4618（本次 4681）
SMOKE|RESULT FAIL (checks=4681 total_checks=4683 fails=1 skipped=13)

# node quick 终验（常量重钉为 4681 后）
SMOKE|RESULT PASS (checks=4681 total_checks=4683 fails=0 skipped=13)
LOGCHECK: OK (61 suite logs + 0 assertion steps)

# legacy quick 终验
SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)
LOGCHECK: OK (61 suite logs + 0 assertion steps)
```

常量（旧 → 新）：

| 常量 | 旧 | 新 | 说明 |
|---|---|---|---|
| `EXPECTED_CHECKS_NODE` | 4618 | 4681 | 两次独立读数一致；库存 roll 消耗奖励随机流改变固定种子轨迹 |
| `RUN_D_EXPECT_ROOMS_NODE` | 28 | 28 | 未漂移 |
| `RUN_D_EXPECT_TOTAL_TURNS_NODE` | 219 | 219 | 未漂移（两次读数均 PASS） |
| legacy `3738 / 25 / 194` | — | 不变 | legacy 未受影响 |

legacy full 121 步（单条、隔离 APPDATA、代码 HEAD `e006c294`）：

```
[121/121] 事件 UI 契约：选项/支付/禁用原因 / 目标选择 / 取消 / 放弃 / 旧事件 / 键盘鼠标 / 不耗 RNG ...
SMOKE|RESULT PASS (checks=3738 total_checks=3740 fails=0 skipped=13)
[smoke] DEV: 0 (signature out-of-band + structural exceptions)
LOGCHECK: OK (120 suite logs + 1 assertion steps)
[smoke] recorded last --full: e006c294 at 2026-12-13T02:28:17
[smoke] RESULT: ALL GREEN
```

说明：先在未提交工作树跑出同一读数（`ALL GREEN`、3738/3740/0/13），提交代码/测试后又在该 HEAD
`e006c294` 单条重跑一次，本段引用提交后的读数。

## 7. A2 / Run D / 商店购买（只记录）

- Run D（seed 404，node）：rooms 28，`max_room` ≥24 判定 PASS，total_turns 219；两次 quick 独立读数一致，未漂移。
- A2（node，20 seeds × 3 幕，`--node=1`，原始读数 `a2_node/survival_results.json`，453 行，elapsed 123.5s）：

| 幕 | 幕跑 | 死亡 | 幕终 HP≥60% | 幕终 HP 中位 |
|---|---|---|---|---|
| ACT1 | 20 | 17 | 1/20 | 0.000 |
| ACT2 | 20 | 20 | 0/20 | 0.000 |
| ACT3 | 20 | 20 | 0/20 | 0.000 |
| 合计 | 60 | 57 | 1/60 | 0.000 |

- 指标 B：41/300 = 13.7%（ACT1 32/100、ACT2 9/100、ACT3 0/100）。
- 三房均不死 98/300（32.7%）；三房均未治疗 154/300（51.3%）。
- 商店购买：2 件，总花费 10 金（W21：4 件 / 20 金）。
- 结论：死亡、≥60%、指标 B 与 W21/Stage 3 一致，稳定补给没有把 A2 变简单；不调数值，另开平衡单处理。
- 只记录，不调 W12BAND、不调 ria/怪物。

## 8. 提交清单

| # | 提交 | 内容 |
|---|---|---|
| 1 | `3bb2e844` | feat(shop)：每幕两库存的常驻商店入口与冻结货架 |
| 2 | `adad1d71` | feat(nodes)：节点模式接入商店库存并移除节点 5 商店卡 |
| 3 | `62ee0652` | test(shop)：常驻商店入口/库存/读档契约与三条反例护栏 |
| 4 | `e006c294` | test(smoke)：重钉节点常量与节点流程库存断言 |
| 5 | 本文件所在 docs 提交 | docs：组合 A 回报、交接与台账更新 |

- 开工 HEAD：`5a73ebd7`（工作树含本单未提交改动）
- 代码/测试 HEAD：`e006c294`（legacy full 在此 HEAD 单条重跑）
