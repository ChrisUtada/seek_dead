# 幕间锻魂二选一 · 两路线只读读数（2026-12-09）

口径：W17-A2（尺子 B、真实 ROOMS、每幕独立起幕 HP=110、20 个种子 2001–2020、每房派生种子重钉）。
本工单只读，不改任何数值；路线注入用 `tools/w15_survival_probe.gd --boon=`（新增只读开关）。

## 运行命令

```
godot --headless --fixed-fps 60 --path . res://tools/w15_survival_probe.tscn -- \
  --out=res://docs/_evidence/act_boon_choice_2026-12-09/power --boon=power
godot --headless --fixed-fps 60 --path . res://tools/w15_survival_probe.tscn -- \
  --out=res://docs/_evidence/act_boon_choice_2026-12-09/hp --boon=hp
```

- 输出：各目录下 `survival_results.json`（acts / rows 全量）。
- 路线注入按真实顺序：ACT2 前发放 ACT2 锻魂，ACT3 前发放 ACT3 锻魂（`grant_act_boon`，只读探针内调用）。
- 输出路线 = `power/power`（ACT2+ACT3 淬锋，共 +16 符号伤害）；生存路线 = `hp/hp`（ACT2+ACT3 磐岩，共 +30 最大生命并每次回复 15）。
- ACT1 不发放（与游戏一致），因此两路线 ACT1 读数应完全一致。

## 汇总（每幕 20 种子）

| 路线 | 幕 | 死亡 | 幕终 HP 中位 | 存活者幕终比例中位 | 承伤合计 | 死亡点 idx 中位 |
|---|---|---:|---:|---:|---:|---:|
| power | ACT1 | 15/20 | 0 | 0.283 | 3643 | 5 |
| power | ACT2 | 19/20 | 0 | 0.627（仅 1 人存活） | 3642 | 13 |
| power | ACT3 | 20/20 | 0 | — | 3339 | 19 |
| hp | ACT1 | 15/20 | 0 | 0.283 | 3704 | 5 |
| hp | ACT2 | 17/20 | 0 | 0.224（3 人存活） | 3920 | 13 |
| hp | ACT3 | 20/20 | 0 | — | 4329 | 19 |

- 最大生命：power 路线 ACT3 中位 118（仅奖励叠加）；hp 路线 ACT2 中位 135、ACT3 中位 148（110 + 15×幕数 + 奖励），证明路线确实生效。
- ACT1 两路线一致（15/20 死亡，比例中位 0.283），说明开关只影响 ACT2/ACT3。
- ACT3 两路线均 20/20 死亡，死亡点集中在 idx 19（Boss/精英段）；hp 路线承伤合计更高是因为存活更久、打了更多房间（SKIP_DEAD 房记 0 承伤）。
- 本 fixture 的整体致死率偏高（ACT1 即 15/20），属 W17-A2 既有基线表现，本工单不据此改任何怪物/幕曲线。

## 结论

生存路线幕终 HP **没有**明显高于 60%：hp 路线 ACT2 存活者幕终比例中位 0.224，ACT3 20/20 死亡，幕终 HP 中位为 0。
因此**不建议**下调 `BOON_HP`；本单保持 +15 不变。两路线都未出现“磐岩过量续航”迹象，+15 在当前 fixture 下偏保守而非偏强。
