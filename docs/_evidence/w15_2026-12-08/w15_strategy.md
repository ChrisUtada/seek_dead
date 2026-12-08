# W15 · A2 含成长存活探针 · 策略先写死（跑前冻结）

日期：2026-12-08
状态：**本文件在第一次正式跑之前写定；跑完后不因读数调整策略。**

## 夹具

- 每幕独立起局：真实 `player_hp_base`（100，按当前 `BALANCE` 取值），尺子 B 初始构筑不变
  （ACT1 B1 / ACT2 B2 / ACT3 B3，与 W13 相同）。
- 真实 `duel.ROOMS` 房序（每幕 8 房：3 普通 + 2 精英 + 1 宝箱/事件 + 1 营地 + 1 BOSS）；
  本次把 W13 跳过的宝箱/事件/商店/战后奖励全部接回。
- 种子 2001–2020，20 种子 × 3 幕 = 60 幕跑。每房战斗前用
  `seed(seed*131 + idx*977 + act*7919)` 重钉随机流；奖励/商店另用派生种子，
  保证同种子跨进程可复现。房与房之间的连续性由 HP / 消耗品 / 金币 / 成长状态承担。
- 战斗 bot 与 W13 相同：完美停轮；HP<40% 喝治疗；有 jam/lock/chaos/auto_stop 时净化；
  HP<35% 优先抢 shield/heal 符号。TURN_CAP=120，`CAP` 单独记录，不算死亡、不算 B 通过。

## 非战斗房（全部“拾取”）

- **宝箱**：一律开启并领取（真实 `_linear_chest_open`）。
- **事件**：优先选第 1 个交易选项；仅当当前 HP 不足以支付 `give=hp`（要求支付后 HP>0）
  或金币不足以支付 `give=gold` 时，改为“放弃事件”。不选“拒绝交易”作为主动策略。
- **营地**：一律“休整”（+25% 最大 HP），不整理。

## 战后确定性选择（普通/精英 Draft 三选一）

按以下优先级，命中即结算；同级按候选展示顺序取第一个：

1. **HP < 60% 最大 HP**：取第一张 `effect_id` 为 `heal` 或 `shield_next_battle` 的卡
   （治疗/护盾/最大生命类生存候选）。本作 Draft 池没有独立 `maxhp` 卡，最大生命只来自事件。
2. 否则取**最高稀有度**的伤害/技能卡：`effect_id ∈ {run_power_bonus, run_symbol_bonus,
   symbol_effect_bonus, pick_perk, flame_affinity, learn_signature}`；稀有度
   epic > rare > uncommon > common，同稀有度按展示顺序。
3. 武器卡（`weapon_acquire / weapon_swap / weapon_replace`）只有一条合法条件：
   来武器 `base_power` **严格高于当前装备中最低的一把** `base_power`。合法时：
   - 武器槽未满 → 直接获得并装备；
   - 槽满 → 替换最低 `base_power` 的那把（走 `_apply_reward_weapon_replace`）。
   不合法（不高于最低值）→ 不选。
4. 以上都不合法 → 跳过本次战利品（不重抽）。

**BOSS 战利品**：BOSS 是本幕最后一战，奖励不再进入后续战斗，故一律跳过并记录；
它不影响 A/B/C 读数。跳过用真实 `_on_reward_skip_pressed`。

## 商店

每场战斗胜利/事件/营地后进入房间歇态时：

- 若 HP < 60% 最大 HP：在当期货架里买**第一件** `kind=="active"` 且消耗品
  `effect=="heal"`、价格 ≤ 当前金币、腰带未满的治疗品；买到即停。
- 否则直接离开。不重抽、不卖、不买武器/护符/技能。

## 读数

- A：每幕结束 HP / 当前最大 HP ≥ 60% 的幕跑数。
- B：同一幕连续 3 个战斗房窗口，三房都不死且三房 `heal_total` 合计为 0；
  分母固定，死亡后剩余战斗房以 `SKIP_DEAD` 占位。
- C：尺子 B 被打死（LOST）次数，要求 0。
- 附加记录：每房奖励选择、商店花费、消耗品使用、死亡点、CAP、幕终 HP 中位。
