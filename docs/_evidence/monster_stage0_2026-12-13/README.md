# 全怪物体系 · 阶段 0 基线冻结（2026-12-13）

本目录是阶段 0 的唯一证据目录。阶段 0 只测量、建夹具、定目标带，
**未修改任何怪物数值/机制，也未修改玩家侧（ria、商店、Boss 遗物单槽、奖励、初始装备、房间数、Draft、治疗、护盾）**。

## 产物

| 文件 | 说明 |
|---|---|
| `manifest.json` | 61 配置唯一索引：房路径、幕、类型、duty、intent_cycle、gimmick、基础/有效 HP·ATK、实际节点×中档 ria、软狂暴、反制标签 |
| `raw/*.json` | 六类冻结构筑 × 双口径的逐场原始（同构筑/同种子/同节点逐场对应） |
| `baseline_61.json` | 61 行基线汇总（击杀侧取旧口径，生存侧取真实 HP 口径） |
| `anomalies.json` | 七类异常登记（只标记，不修复、不给建议值） |
| `report.md` | 人读报告：61 行表、幕×类型×duty 汇总、异常清单、门禁与提交记录 |
| `archive/` | 旧 `w13_band_final.json` / `w13_band_exceptions.json` 归档，不再作为活跃门禁 |

## 口径

- **旧口径（god / 1M HP）**：可读击杀回合，供唯一 W12BAND、击杀侧、软狂暴判定；
  承伤字段 `damage_taken` 只作承伤/护盾对照，**不称为净 HP 损失**。
- **真实口径（real / `BALANCE.player_hp_base`）**：合法玩家 HP，记录入场/出场 HP、
  真实净损失（入场−出场，负值=净恢复）、治疗、护盾吸收、死亡回合与死亡时敌方意图。
- 两口径逐场对应由 `tools/monster_stage0_verify.py` 校验（同构筑/同 config/同 node/同 ria/同 seed）。
- 探针驾驶口径（两口径一致）：每拍按最高伤害符号停轮；玩家 HP<35% 时改停护盾/治疗符号；
  HP<40% 自动喝治疗，存在干扰时自动净化。技能/护符按冻结构筑进入转轮（被动），不额外操作。

## 异常七类（只标记，不修复、不给建议值）

| 类型 | 判定（阶段 0 读数） | 本次 |
|---|---|---|
| 异常血牛 | 基础 HP 在同类前 25%，且 S3 击杀中位高于同类池中位 ≥2 | 0 |
| 一/二回合死亡怪 | S3 旧口径 ≤2 回合被击杀 ≥20% | 23 |
| 零伤害干扰拍 | 循环无直接伤害拍，或过半场次连续 ≥2 拍只干扰不输出 | 5 |
| 核心机制未兑现 | 一次性 trait 全未触发 / `_phase2/_phase3` 全未触发 / 干扰拍在可观测场次全未落地 | 17 |
| 破甲窗口过长 | 带护甲怪物连续 >3 拍无直接攻击（代理读数） | 0 |
| 软狂暴高频 | 击杀回合达到软狂暴起算（普通 7 / 精英 9）≥20% | 4 |
| 只有单一解（迹象） | 需机制级探针；下限构筑按计划允许失败，阶段 0 不据此判定 | 未标记 |

`anomalies.json` 只含已标记条目；`report.md` 逐条给出 config_id、读数与原因。

## 冻结输入

- 中档节点 `ria`：`NODE_RIA_TABLE`（普通 1/2/3/6 节点、精英 4/7、Boss 9、最终 8）。
- 玩家侧：`player_hp_base=110`、商店常驻、Boss 遗物单槽、奖励方向 ×2.5、初始装备、
  房间数量、Draft、治疗与护盾规则全部冻结。
- 种子：S3/S4 每怪 20 个（2001–2020），其余四类每怪 10 个（3001–3010），预注册不增删。

## 生成命令

```bash
python -I tools/monster_stage0_report.py \
  --raw docs/_evidence/monster_stage0_2026-12-13/raw \
  --manifest docs/_evidence/monster_stage0_2026-12-13/manifest.json \
  --evidence docs/_evidence/monster_stage0_2026-12-13 \
  --data tests/data/monster_band_final.json \
  --exceptions tests/data/monster_band_exceptions.json
python -I tools/monster_stage0_verify.py \
  --manifest docs/_evidence/monster_stage0_2026-12-13/manifest.json \
  --raw docs/_evidence/monster_stage0_2026-12-13/raw
```

> 注意：重跑 `monster_stage0_report.py` 会整体覆盖 `report.md`（含人工补充的 A–I 说明）。
> 需要重新生成表格时，先备份 `report.md` 的说明段，或只重跑后从本 README 恢复说明结构。
