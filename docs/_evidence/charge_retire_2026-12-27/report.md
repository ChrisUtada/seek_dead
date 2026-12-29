# 全怪物体系 · 阶段 0 基线（2026-12-13）

参考构筑 `S3`（完整成长异元素双武器）；双口径 = 旧口径（1M HP 可读击杀回合，用于唯一带/击杀侧） + 真实 110 HP 口径（真实净 HP/补血/护盾/死亡）；S3/S4 固定种子 2001–2020，其余构筑 3001–3010。

## 唯一 W12BAND（阶段 0 定稿，旧口径击杀回合）

| 幕 | 类型 | 带 | 实测中位 | 怪物覆盖 | 门槛 |
|---|---|---|---|---|---|
| 1 | normal | 1–4 | 2.00 | 100.0% | 80% |
| 2 | normal | 1–4 | 3.00 | 100.0% | 80% |
| 3 | normal | 2–5 | 4.00 | 83.3% | 80% |
| 1 | elite | 1–3 | 2.00 | 100.0% | 80% |
| 2 | elite | 3–6 | 4.00 | 100.0% | 80% |
| 3 | elite | 6–9 | 8.00 | 75.0% | 80% |
| 1 | boss | 1–3 | 2.00 | 100.0% | 50% |
| 2 | boss | 6–8 | 7.00 | 100.0% | 50% |
| 3 | boss | 14–16 | 15.00 | 66.7% | 50% |

最终 BOSS 不设硬带，只记录。

## 幕 × 类型 × duty 汇总

| 幕 | 类型 | duty | 场次 | 击杀中位 | P25 | P75 | ±1 覆盖 | 软狂暴 | 真实净损中位 | 真实死亡 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | boss | operation | 60 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 21.0 | 0.0% |
| 1 | boss | output | 20 | 3.0 | 3.0 | 3.0 | 100.0% | 0.0% | 48.0 | 0.0% |
| 1 | elite | operation | 40 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 19.0 | 0.0% |
| 1 | elite | output | 40 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 7.0 | 0.0% |
| 1 | normal | base | 240 | 1.0 | 1.0 | 2.25 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | normal | build | 320 | 1.5 | 1.0 | 2.5 | 93.8% | 6.2% | 6.0 | 3.8% |
| 1 | normal | operation | 320 | 2.0 | 1.75 | 2.25 | 100.0% | 0.0% | 7.5 | 0.0% |
| 2 | boss | operation | 60 | 7.0 | 6.0 | 8.0 | 100.0% | 0.0% | 110.0 | 56.7% |
| 2 | boss | output | 40 | 7.0 | 7.0 | 8.0 | 100.0% | 0.0% | 72.0 | 40.0% |
| 2 | elite | operation | 40 | 4.0 | 4.0 | 5.0 | 100.0% | 0.0% | 44.0 | 0.0% |
| 2 | elite | output | 40 | 4.5 | 3.0 | 6.0 | 100.0% | 0.0% | 14.0 | 0.0% |
| 2 | normal | base | 240 | 3.0 | 2.0 | 3.0 | 100.0% | 0.0% | 18.0 | 0.0% |
| 2 | normal | build | 320 | 3.0 | 3.0 | 4.0 | 100.0% | 0.0% | 27.0 | 0.0% |
| 2 | normal | operation | 320 | 2.0 | 2.0 | 2.25 | 100.0% | 0.0% | 10.5 | 0.0% |
| 3 | boss | operation | 40 | 15.5 | 15.0 | 16.0 | 100.0% | 0.0% | 110.0 | 75.0% |
| 3 | boss | output | 20 | 11.0 | 11.0 | 11.0 | 0.0% | 0.0% | 72.0 | 0.0% |
| 3 | elite | operation | 40 | 8.0 | 7.0 | 8.0 | 97.5% | 17.5% | 64.0 | 10.0% |
| 3 | elite | output | 40 | 7.0 | 6.0 | 10.0 | 82.5% | 35.0% | 59.0 | 20.0% |
| 3 | normal | base | 240 | 5.0 | 4.0 | 5.25 | 100.0% | 0.0% | 51.0 | 6.2% |
| 3 | normal | build | 320 | 5.0 | 3.5 | 5.0 | 100.0% | 0.0% | 35.0 | 0.0% |
| 3 | normal | operation | 320 | 2.5 | 2.0 | 4.25 | 100.0% | 0.0% | 27.0 | 0.6% |

## 61 行基线

| id | 怪物 | 幕 | 类型 | duty | HP(ria max) | ATK | S3 击杀中位 | 真实净损 HP 中位* | 真实死亡% | 落带 |
|---|---|---|---|---|---|---|---|---|---|---|
| a1_brute_none | 重锤蛮兵 | 1 | normal | base | 151 | 18 | 3.0 | 42.0 | 0.0 | 是 |
| a1_bulwark_poison | 毒壳壁垒 | 1 | normal | base | 178 | 13 | 1.0 | 0.0 | 0.0 | 是 |
| a1_elite_brute_ice | 寒铁精英 | 1 | elite | output | 169 | 20 | 2.0 | 0.0 | 0.0 | 是 |
| a1_elite_caster_poison | 毒疫术士 | 1 | elite | operation | 250 | 20 | 2.0 | 22.0 | 0.0 | 是 |
| a1_hexer_none | 窃语咒师 | 1 | normal | operation | 147 | 14 | 2.0 | 7.0 | 0.0 | 是 |
| a1_striker_light | 辉光游侠 | 1 | normal | build | 199 | 15 | 2.0 | 17.0 | 0.0 | 是 |
| a1_swarm_ice | 冰锋群蝠 | 1 | normal | base | 107 | 11 | 2.0 | 11.0 | 0.0 | 是 |
| a1_trickster_dark | 暗影诡匠 | 1 | normal | operation | 155 | 16 | 2.0 | 8.0 | 0.0 | 是 |
| a2_brute_dark | 暮色蛮兵 | 2 | normal | base | 383 | 21 | 2.0 | 16.0 | 0.0 | 是 |
| a2_brute_none | 铁臂蛮兵 | 2 | normal | base | 383 | 21 | 2.0 | 16.0 | 0.0 | 是 |
| a2_bulwark_light | 圣壳壁垒 | 2 | normal | build | 386 | 13 | 4.0 | 29.0 | 0.0 | 是 |
| a2_bulwark_none | 石壳壁垒 | 2 | normal | build | 334 | 13 | 3.0 | 19.0 | 0.0 | 是 |
| a2_caster_poison | 毒雾术士 | 2 | normal | operation | 309 | 17 | 1.0 | 0.0 | 0.0 | 是 |
| a2_elite_hexer_dark | 深渊咒师 | 2 | elite | operation | 445 | 21 | 4.0 | 61.0 | 0.0 | 是 |
| a2_elite_swarmking_fire | 炎爆群王 | 2 | elite | output | 669 | 9 | 6.0 | 17.0 | 0.0 | 是 |
| a2_striker_dark | 暗行游侠 | 2 | normal | operation | 309 | 17 | 2.0 | 16.5 | 0.0 | 是 |
| a2_swarm_fire | 炎锋群蝠 | 2 | normal | base | 345 | 14 | 3.0 | 18.0 | 0.0 | 是 |
| a2_trickster_none | 迷面诡匠 | 2 | normal | build | 306 | 14 | 3.0 | 30.0 | 0.0 | 是 |
| a3_brute_light | 辉铁蛮兵 | 3 | normal | base | 724 | 16 | 4.0 | 43.0 | 0.0 | 是 |
| a3_brute_none | 深渊蛮兵 | 3 | normal | base | 652 | 16 | 6.0 | 51.0 | 0.0 | 否 |
| a3_bulwark_fire | 熔壳壁垒 | 3 | normal | build | 739 | 17 | 5.0 | 49.0 | 0.0 | 是 |
| a3_bulwark_none | 黑曜壁垒 | 3 | normal | build | 826 | 17 | 6.0 | 44.0 | 0.0 | 否 |
| a3_caster_ice | 霜语术士 | 3 | normal | operation | 802 | 24 | 2.0 | 18.5 | 0.0 | 是 |
| a3_elite_trickster_dark | 终末庄家 | 3 | elite | operation | 544 | 26 | 8.0 | 64.0 | 20.0 | 是 |
| a3_elite_warden_light | 圣盾守关 | 3 | elite | output | 510 | 19 | 10.0 | 44.0 | 40.0 | 否 |
| a3_striker_light | 圣辉游侠 | 3 | normal | base | 855 | 19 | 5.0 | 52.0 | 0.0 | 是 |
| a3_swarm_poison | 毒针群蝠 | 3 | normal | build | 850 | 15 | 2.0 | 10.0 | 0.0 | 是 |
| a3_trickster_dark | 深渊诡匠 | 3 | normal | operation | 923 | 26 | 4.0 | 49.5 | 0.0 | 是 |
| abyssal_cantor | 深渊咏者 | 2 | elite | operation | 579 | 28 | 5.0 | 44.0 | 0.0 | 是 |
| acid_golem | 锈铁傀儡 | 1 | elite | output | 238 | 14 | 2.0 | 14.0 | 0.0 | 是 |
| annihilation_apostle | 湮灭使徒 | 3 | normal | base | 855 | 25 | 5.0 | 69.0 | 25.0 | 是 |
| annihilation_lord | 湮灭领主 | 3 | elite | output | 1361 | 21 | 6.0 | 59.0 | 0.0 | 是 |
| beguiling_lantern | 迷魂灯笼 | 2 | normal | operation | 386 | 19 | 3.0 | 19.0 | 0.0 | 是 |
| blasphemy_priest | 邪颂祭司 | 2 | elite | output | 694 | 9 | 3.0 | 14.0 | 0.0 | 是 |
| collapsing_core | 坍缩星核 | 3 | normal | build | 899 | 15 | 4.0 | 35.0 | 0.0 | 是 |
| corrupted_slime | 腐化史莱姆 | 1 | normal | base | 171 | 15 | 1.0 | 0.0 | 0.0 | 是 |
| cracked_statue | 裂石像 | 1 | normal | operation | 163 | 14 | 3.0 | 30.0 | 0.0 | 是 |
| defiled_scribe | 亵渎书吏 | 2 | normal | operation | 399 | 21 | 2.0 | 0.0 | 0.0 | 是 |
| ember_golem | 余烬傀儡 | 1 | normal | build | 150 | 13 | 4.0 | 39.0 | 15.0 | 否 |
| final_watcher | 终焉守望 | 3 | elite | operation | 1021 | 19 | 8.0 | 62.0 | 0.0 | 是 |
| frost_bat | 寒鳞蝠 | 1 | normal | build | 180 | 12 | 1.0 | 0.0 | 0.0 | 是 |
| humus_worm | 腐殖巨蠕 | 1 | elite | operation | 227 | 15 | 2.0 | 16.0 | 0.0 | 是 |
| riftsoul_wanderer | 裂界游魂 | 3 | normal | operation | 875 | 30 | 2.0 | 24.5 | 0.0 | 是 |
| rust_blind_bat | 锈盲蝠 | 1 | normal | operation | 180 | 12 | 1.0 | 0.0 | 0.0 | 是 |
| shadow_acolyte | 暗影信徒 | 2 | normal | base | 345 | 18 | 3.0 | 46.0 | 0.0 | 是 |
| toxin_spore | 毒孢菌 | 1 | normal | build | 182 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| void_echo | 虚空回响 | 3 | normal | operation | 778 | 21 | 5.0 | 56.0 | 2.5 | 是 |
| void_whisperer | 虚空低语者 | 2 | normal | build | 373 | 16 | 2.0 | 11.0 | 0.0 | 是 |
| abyss_watcher | 深渊监视者 | 3 | boss | operation | 2519 | 16 | 16.0 | 110.0 | 70.0 | 是 |
| acid_ghoul | 酸蚀恶鬼 | 1 | boss | operation | 323 | 18 | 2.0 | 20.0 | 0.0 | 是 |
| brittle_gargoyle | 碎裂石像鬼 | 1 | boss | operation | 397 | 30 | 2.0 | 35.0 | 0.0 | 是 |
| cocoon_sentinel | 茧居石雕 | 1 | boss | output | 301 | 19 | 3.0 | 48.0 | 0.0 | 是 |
| frozen_urn | 冰封铁瓮 | 1 | boss | operation | 323 | 21 | 2.0 | 21.0 | 0.0 | 是 |
| grand_inquisitor | 耻辱审判官 | 3 | boss | operation | 2257 | 16 | 15.0 | 110.0 | 80.0 | 是 |
| hero_shadow | 勇者的阴影 | 3 | boss | none | 3033 | 69 | 20.5 | 110.0 | 65.0 | — |
| manic_elementalist | 躁怒元素使 | 2 | boss | output | 903 | 13 | 7.0 | 49.0 | 0.0 | 是 |
| maze_whisperer | 迷宫低语者 | 2 | boss | operation | 916 | 30 | 6.0 | 59.0 | 0.0 | 是 |
| nameless_void | 无名虚空 | 2 | boss | output | 833 | 30 | 8.0 | 110.0 | 80.0 | 是 |
| scale_inquisitor | 天平审判官 | 2 | boss | operation | 791 | 28 | 8.0 | 110.0 | 75.0 | 是 |
| shattered_king | 碎裂魔王 | 3 | boss | output | 3149 | 16 | 11.0 | 72.0 | 0.0 | 否 |
| whispering_cultist | 呓语教徒 | 2 | boss | operation | 833 | 33 | 7.0 | 110.0 | 95.0 | 是 |

\* 真实净损按 `入场−出场` 记录；表中为按 maxHP 封顶后的生存读数，原始公式值见 `baseline_61.json` 的 `net_hp_med`，斩杀溢出比例见 `overkill_pct`。

## 异常清单（54 条）

- `a1_bulwark_poison` 毒壳壁垒（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 178，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 169，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 250，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 250，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_hexer_none` 窃语咒师（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 147，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_hexer_none` 窃语咒师（act1 normal）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 147，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_striker_light` 辉光游侠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 199，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_swarm_ice` 冰锋群蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 107，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_trickster_dark` 暗影诡匠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 155，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_trickster_dark` 暗影诡匠（act1 normal）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 155，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_brute_dark` 暮色蛮兵（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 383，≤2 回合击杀 66.7%，软狂暴 0.0%。
- `a2_brute_none` 铁臂蛮兵（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 383，≤2 回合击杀 66.7%，软狂暴 0.0%。
- `a2_caster_poison` 毒雾术士（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 309，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 4.0，HP 445，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 4.0，HP 445，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a2_striker_dark` 暗行游侠（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 309，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a3_caster_ice` 霜语术士（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 802，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 8.0，HP 544，≤2 回合击杀 0.0%，软狂暴 35.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 8.0，HP 544，≤2 回合击杀 0.0%，软狂暴 35.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 8.0，HP 544，≤2 回合击杀 0.0%，软狂暴 35.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 10.0，HP 510，≤2 回合击杀 0.0%，软狂暴 70.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 10.0，HP 510，≤2 回合击杀 0.0%，软狂暴 70.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 10.0，HP 510，≤2 回合击杀 0.0%，软狂暴 70.0%。
- `a3_swarm_poison` 毒针群蝠（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 850，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 5.0，HP 579，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 5.0，HP 579，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 238，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 238，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 2.0，HP 238，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `annihilation_lord` 湮灭领主（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 6.0，HP 1361，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `blasphemy_priest` 邪颂祭司（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 3.0，HP 694，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `corrupted_slime` 腐化史莱姆（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 171，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cracked_statue` 裂石像（act1 normal）：一次性 trait「break_skip」在所有场次均未触发（_done=false）；中位 3.0，HP 163，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `defiled_scribe` 亵渎书吏（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 399，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `defiled_scribe` 亵渎书吏（act2 normal）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 399，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `ember_golem` 余烬傀儡（act1 normal）：达到软狂暴起算回合比例 ≥20%；中位 4.0，HP 150，≤2 回合击杀 0.0%，软狂暴 25.0%。
- `final_watcher` 终焉守望（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 8.0，HP 1021，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `frost_bat` 寒鳞蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 180，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 227，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 227，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `riftsoul_wanderer` 裂界游魂（act3 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 875，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `riftsoul_wanderer` 裂界游魂（act3 normal）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 2.0，HP 875，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `rust_blind_bat` 锈盲蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 180，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `toxin_spore` 毒孢菌（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 182，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `void_whisperer` 虚空低语者（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 373，≤2 回合击杀 75.0%，软狂暴 0.0%。
- `acid_ghoul` 酸蚀恶鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 323，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `brittle_gargoyle` 碎裂石像鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 397，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cocoon_sentinel` 茧居石雕（act1 boss）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 3.0，HP 301，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `frozen_urn` 冰封铁瓮（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 323，≤2 回合击杀 80.0%，软狂暴 0.0%。
- `maze_whisperer` 迷宫低语者（act2 boss）：过半场次出现连续 ≥2 拍只干扰不输出；中位 6.0，HP 916，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `scale_inquisitor` 天平审判官（act2 boss）：过半场次出现连续 ≥2 拍只干扰不输出；中位 8.0，HP 791，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `whispering_cultist` 呓语教徒（act2 boss）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 7.0，HP 833，≤2 回合击杀 0.0%，软狂暴 0.0%。
