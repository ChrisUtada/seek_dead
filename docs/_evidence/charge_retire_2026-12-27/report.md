# 全怪物体系 · 阶段 0 基线（2026-12-13）

参考构筑 `S3`（完整成长异元素双武器）；双口径 = 旧口径（1M HP 可读击杀回合，用于唯一带/击杀侧） + 真实 110 HP 口径（真实净 HP/补血/护盾/死亡）；S3/S4 固定种子 2001–2020，其余构筑 3001–3010。

## 唯一 W12BAND（阶段 0 定稿，旧口径击杀回合）

| 幕 | 类型 | 带 | 实测中位 | 怪物覆盖 | 门槛 |
|---|---|---|---|---|---|
| 1 | normal | 1–3 | 1.00 | 100.0% | 80% |
| 2 | normal | 3–5 | 4.00 | 100.0% | 80% |
| 3 | normal | 2–5 | 4.00 | 91.7% | 80% |
| 1 | elite | 1–3 | 1.00 | 100.0% | 80% |
| 2 | elite | 2–4 | 3.00 | 100.0% | 80% |
| 3 | elite | 7–10 | 7.00 | 75.0% | 80% |
| 1 | boss | 1–3 | 2.00 | 100.0% | 50% |
| 2 | boss | 3–5 | 4.00 | 100.0% | 50% |
| 3 | boss | 7–10 | 9.00 | 100.0% | 50% |

最终 BOSS 不设硬带，只记录。

## 幕 × 类型 × duty 汇总

| 幕 | 类型 | duty | 场次 | 击杀中位 | P25 | P75 | ±1 覆盖 | 软狂暴 | 真实净损中位 | 真实死亡 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | boss | operation | 60 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 21.0 | 0.0% |
| 1 | boss | output | 20 | 1.0 | 1.0 | 1.0 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | elite | operation | 40 | 1.0 | 1.0 | 1.0 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | elite | output | 40 | 1.0 | 1.0 | 2.0 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | normal | base | 240 | 1.5 | 1.0 | 2.0 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | normal | build | 320 | 1.5 | 1.0 | 2.0 | 100.0% | 0.0% | 6.0 | 0.0% |
| 1 | normal | operation | 320 | 1.0 | 1.0 | 1.0 | 100.0% | 0.0% | 0.0 | 0.0% |
| 2 | boss | operation | 60 | 4.0 | 4.0 | 4.0 | 100.0% | 0.0% | 38.0 | 0.0% |
| 2 | boss | output | 40 | 4.0 | 4.0 | 4.0 | 100.0% | 0.0% | 43.5 | 0.0% |
| 2 | elite | operation | 40 | 3.0 | 3.0 | 3.0 | 100.0% | 0.0% | 20.0 | 0.0% |
| 2 | elite | output | 40 | 3.0 | 3.0 | 3.0 | 100.0% | 0.0% | 10.0 | 0.0% |
| 2 | normal | base | 240 | 4.0 | 4.0 | 4.0 | 100.0% | 0.0% | 59.0 | 0.0% |
| 2 | normal | build | 320 | 4.0 | 4.0 | 4.0 | 100.0% | 0.0% | 29.0 | 0.0% |
| 2 | normal | operation | 320 | 3.0 | 3.0 | 4.0 | 100.0% | 0.0% | 25.5 | 0.0% |
| 3 | boss | operation | 40 | 9.0 | 9.0 | 9.0 | 100.0% | 0.0% | 103.0 | 42.5% |
| 3 | boss | output | 20 | 7.0 | 7.0 | 7.0 | 100.0% | 0.0% | 59.0 | 0.0% |
| 3 | elite | operation | 40 | 7.0 | 7.0 | 8.0 | 95.0% | 20.0% | 62.0 | 10.0% |
| 3 | elite | output | 40 | 6.5 | 5.0 | 10.0 | 47.5% | 37.5% | 56.0 | 25.0% |
| 3 | normal | base | 240 | 4.0 | 4.0 | 5.25 | 100.0% | 0.0% | 43.0 | 0.0% |
| 3 | normal | build | 320 | 4.0 | 2.75 | 4.0 | 100.0% | 0.0% | 33.0 | 0.0% |
| 3 | normal | operation | 320 | 3.0 | 2.0 | 5.0 | 100.0% | 0.0% | 29.0 | 0.6% |

## 61 行基线

| id | 怪物 | 幕 | 类型 | duty | HP(ria max) | ATK | S3 击杀中位 | 真实净损 HP 中位* | 真实死亡% | 落带 |
|---|---|---|---|---|---|---|---|---|---|---|
| a1_brute_none | 重锤蛮兵 | 1 | normal | base | 151 | 18 | 2.0 | 25.0 | 0.0 | 是 |
| a1_bulwark_poison | 毒壳壁垒 | 1 | normal | base | 271 | 13 | 1.0 | 0.0 | 0.0 | 是 |
| a1_elite_brute_ice | 寒铁精英 | 1 | elite | output | 169 | 14 | 2.0 | 0.0 | 0.0 | 是 |
| a1_elite_caster_poison | 毒疫术士 | 1 | elite | operation | 250 | 20 | 1.0 | 0.0 | 0.0 | 是 |
| a1_hexer_none | 窃语咒师 | 1 | normal | operation | 147 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| a1_striker_light | 辉光游侠 | 1 | normal | build | 252 | 15 | 2.0 | 17.0 | 0.0 | 是 |
| a1_swarm_ice | 冰锋群蝠 | 1 | normal | base | 183 | 11 | 2.0 | 11.0 | 0.0 | 是 |
| a1_trickster_dark | 暗影诡匠 | 1 | normal | operation | 155 | 16 | 1.0 | 0.0 | 0.0 | 是 |
| a2_brute_dark | 暮色蛮兵 | 2 | normal | base | 857 | 21 | 4.0 | 59.0 | 0.0 | 是 |
| a2_brute_none | 铁臂蛮兵 | 2 | normal | base | 857 | 21 | 4.0 | 59.0 | 0.0 | 是 |
| a2_bulwark_light | 圣壳壁垒 | 2 | normal | build | 849 | 13 | 4.0 | 29.0 | 0.0 | 是 |
| a2_bulwark_none | 石壳壁垒 | 2 | normal | build | 643 | 13 | 4.0 | 27.0 | 0.0 | 是 |
| a2_caster_poison | 毒雾术士 | 2 | normal | operation | 1646 | 17 | 3.0 | 17.0 | 0.0 | 是 |
| a2_elite_hexer_dark | 深渊咒师 | 2 | elite | operation | 445 | 21 | 3.0 | 44.0 | 0.0 | 是 |
| a2_elite_swarmking_fire | 炎爆群王 | 2 | elite | output | 669 | 9 | 3.0 | 10.0 | 0.0 | 是 |
| a2_striker_dark | 暗行游侠 | 2 | normal | operation | 977 | 17 | 3.5 | 41.0 | 0.0 | 是 |
| a2_swarm_fire | 炎锋群蝠 | 2 | normal | base | 952 | 14 | 4.0 | 30.0 | 0.0 | 是 |
| a2_trickster_none | 迷面诡匠 | 2 | normal | build | 720 | 14 | 4.0 | 39.0 | 0.0 | 是 |
| a3_brute_light | 辉铁蛮兵 | 3 | normal | base | 1575 | 16 | 6.0 | 40.0 | 0.0 | 否 |
| a3_brute_none | 深渊蛮兵 | 3 | normal | base | 652 | 16 | 4.0 | 50.0 | 0.0 | 是 |
| a3_bulwark_fire | 熔壳壁垒 | 3 | normal | build | 739 | 17 | 4.0 | 33.0 | 0.0 | 是 |
| a3_bulwark_none | 黑曜壁垒 | 3 | normal | build | 1239 | 17 | 4.0 | 43.0 | 0.0 | 是 |
| a3_caster_ice | 霜语术士 | 3 | normal | operation | 802 | 24 | 2.0 | 18.5 | 0.0 | 是 |
| a3_elite_trickster_dark | 终末庄家 | 3 | elite | operation | 816 | 26 | 8.0 | 64.0 | 20.0 | 是 |
| a3_elite_warden_light | 圣盾守关 | 3 | elite | output | 816 | 19 | 10.0 | 99.5 | 50.0 | 是 |
| a3_striker_light | 圣辉游侠 | 3 | normal | base | 1350 | 19 | 4.0 | 45.0 | 0.0 | 是 |
| a3_swarm_poison | 毒针群蝠 | 3 | normal | build | 850 | 15 | 2.0 | 10.0 | 0.0 | 是 |
| a3_trickster_dark | 深渊诡匠 | 3 | normal | operation | 1871 | 26 | 4.5 | 54.0 | 0.0 | 是 |
| abyssal_cantor | 深渊咏者 | 2 | elite | operation | 579 | 28 | 3.0 | 20.0 | 0.0 | 是 |
| acid_golem | 锈铁傀儡 | 1 | elite | output | 238 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| annihilation_apostle | 湮灭使徒 | 3 | normal | base | 1192 | 25 | 4.0 | 44.5 | 0.0 | 是 |
| annihilation_lord | 湮灭领主 | 3 | elite | output | 1361 | 21 | 5.0 | 56.0 | 0.0 | 否 |
| beguiling_lantern | 迷魂灯笼 | 2 | normal | operation | 1029 | 19 | 4.0 | 33.0 | 0.0 | 是 |
| blasphemy_priest | 邪颂祭司 | 2 | elite | output | 694 | 9 | 3.0 | 11.0 | 0.0 | 是 |
| collapsing_core | 坍缩星核 | 3 | normal | build | 1531 | 15 | 5.0 | 35.0 | 0.0 | 是 |
| corrupted_slime | 腐化史莱姆 | 1 | normal | base | 265 | 15 | 1.0 | 0.0 | 0.0 | 是 |
| cracked_statue | 裂石像 | 1 | normal | operation | 163 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| defiled_scribe | 亵渎书吏 | 2 | normal | operation | 1337 | 21 | 3.0 | 17.5 | 0.0 | 是 |
| ember_golem | 余烬傀儡 | 1 | normal | build | 150 | 13 | 2.0 | 12.0 | 0.0 | 是 |
| final_watcher | 终焉守望 | 3 | elite | operation | 1302 | 19 | 7.0 | 61.0 | 0.0 | 是 |
| frost_bat | 寒鳞蝠 | 1 | normal | build | 272 | 12 | 1.0 | 0.0 | 0.0 | 是 |
| humus_worm | 腐殖巨蠕 | 1 | elite | operation | 227 | 15 | 1.0 | 0.0 | 0.0 | 是 |
| riftsoul_wanderer | 裂界游魂 | 3 | normal | operation | 875 | 30 | 2.0 | 24.5 | 0.0 | 是 |
| rust_blind_bat | 锈盲蝠 | 1 | normal | operation | 272 | 12 | 1.0 | 0.0 | 0.0 | 是 |
| shadow_acolyte | 暗影信徒 | 2 | normal | base | 690 | 18 | 4.0 | 60.0 | 0.0 | 是 |
| toxin_spore | 毒孢菌 | 1 | normal | build | 279 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| void_echo | 虚空回响 | 3 | normal | operation | 1312 | 21 | 5.0 | 56.0 | 2.5 | 是 |
| void_whisperer | 虚空低语者 | 2 | normal | build | 1054 | 16 | 4.0 | 28.0 | 0.0 | 是 |
| abyss_watcher | 深渊监视者 | 3 | boss | operation | 2519 | 16 | 9.0 | 82.0 | 5.0 | 是 |
| acid_ghoul | 酸蚀恶鬼 | 1 | boss | operation | 323 | 18 | 2.0 | 20.0 | 0.0 | 是 |
| brittle_gargoyle | 碎裂石像鬼 | 1 | boss | operation | 397 | 30 | 2.0 | 35.0 | 0.0 | 是 |
| cocoon_sentinel | 茧居石雕 | 1 | boss | output | 301 | 19 | 1.0 | 0.0 | 0.0 | 是 |
| frozen_urn | 冰封铁瓮 | 1 | boss | operation | 323 | 21 | 2.0 | 21.0 | 0.0 | 是 |
| grand_inquisitor | 耻辱审判官 | 3 | boss | operation | 2257 | 16 | 9.0 | 110.0 | 80.0 | 是 |
| hero_shadow | 勇者的阴影 | 3 | boss | none | 3033 | 69 | 11.5 | 89.5 | 45.0 | — |
| manic_elementalist | 躁怒元素使 | 2 | boss | output | 903 | 13 | 4.0 | 40.0 | 0.0 | 是 |
| maze_whisperer | 迷宫低语者 | 2 | boss | operation | 916 | 30 | 4.0 | 22.0 | 0.0 | 是 |
| nameless_void | 无名虚空 | 2 | boss | output | 833 | 30 | 4.0 | 56.0 | 0.0 | 是 |
| scale_inquisitor | 天平审判官 | 2 | boss | operation | 791 | 28 | 4.0 | 38.0 | 0.0 | 是 |
| shattered_king | 碎裂魔王 | 3 | boss | output | 3149 | 16 | 7.0 | 59.0 | 0.0 | 是 |
| whispering_cultist | 呓语教徒 | 2 | boss | operation | 833 | 21 | 4.0 | 61.0 | 0.0 | 是 |

\* 真实净损按 `入场−出场` 记录；表中为按 maxHP 封顶后的生存读数，原始公式值见 `baseline_61.json` 的 `net_hp_med`，斩杀溢出比例见 `overkill_pct`。

## 异常清单（47 条）

- `a1_brute_none` 重锤蛮兵（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 151，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_bulwark_poison` 毒壳壁垒（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 271，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 250，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 1.0，HP 250，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_hexer_none` 窃语咒师（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 147，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_striker_light` 辉光游侠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 252，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_swarm_ice` 冰锋群蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 183，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_trickster_dark` 暗影诡匠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 155，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 3.0，HP 445，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 3.0，HP 445，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a3_brute_light` 辉铁蛮兵（act3 normal）：基础 HP 位于同类前 25%，且 S3 中位击杀回合高于同类中位 ≥2；中位 6.0，HP 1575，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a3_caster_ice` 霜语术士（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 802，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 8.0，HP 816，≤2 回合击杀 0.0%，软狂暴 40.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 8.0，HP 816，≤2 回合击杀 0.0%，软狂暴 40.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 8.0，HP 816，≤2 回合击杀 0.0%，软狂暴 40.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 10.0，HP 816，≤2 回合击杀 0.0%，软狂暴 75.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 10.0，HP 816，≤2 回合击杀 0.0%，软狂暴 75.0%。
- `a3_swarm_poison` 毒针群蝠（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 850，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 3.0，HP 579，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 3.0，HP 579，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 238，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 1.0，HP 238，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `annihilation_lord` 湮灭领主（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 5.0，HP 1361，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `blasphemy_priest` 邪颂祭司（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 3.0，HP 694，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `corrupted_slime` 腐化史莱姆（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 265，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cracked_statue` 裂石像（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 163，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cracked_statue` 裂石像（act1 normal）：一次性 trait「break_skip」在所有场次均未触发（_done=false）；中位 1.0，HP 163，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `defiled_scribe` 亵渎书吏（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 3.0，HP 1337，≤2 回合击杀 32.5%，软狂暴 0.0%。
- `ember_golem` 余烬傀儡（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 150，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `final_watcher` 终焉守望（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 7.0，HP 1302，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `frost_bat` 寒鳞蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 272，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 227，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 1.0，HP 227，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `riftsoul_wanderer` 裂界游魂（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 875，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `riftsoul_wanderer` 裂界游魂（act3 normal）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 2.0，HP 875，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `rust_blind_bat` 锈盲蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 272，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `toxin_spore` 毒孢菌（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 279，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_ghoul` 酸蚀恶鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 323，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `brittle_gargoyle` 碎裂石像鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 397，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cocoon_sentinel` 茧居石雕（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 301，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `frozen_urn` 冰封铁瓮（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 323，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `manic_elementalist` 躁怒元素使（act2 boss）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 4.0，HP 903，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `maze_whisperer` 迷宫低语者（act2 boss）：过半场次出现连续 ≥2 拍只干扰不输出；中位 4.0，HP 916，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `whispering_cultist` 呓语教徒（act2 boss）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 4.0，HP 833，≤2 回合击杀 0.0%，软狂暴 0.0%。
