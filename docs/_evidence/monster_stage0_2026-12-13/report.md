# 全怪物体系 · 阶段 0 基线（2026-12-13）

参考构筑 `S3`（完整成长异元素双武器）；双口径 = 旧口径（1M HP 可读击杀回合，用于唯一带/击杀侧） + 真实 110 HP 口径（真实净 HP/补血/护盾/死亡）；S3/S4 固定种子 2001–2020，其余构筑 3001–3010。

## 唯一 W12BAND（阶段 0 定稿，旧口径击杀回合）

| 幕 | 类型 | 带 | 实测中位 | 怪物覆盖 | 门槛 |
|---|---|---|---|---|---|
| 1 | normal | 1–4 | 2.00 | 100.0% | 80% |
| 2 | normal | 1–4 | 2.00 | 100.0% | 80% |
| 3 | normal | 3–6 | 5.00 | 100.0% | 80% |
| 1 | elite | 1–3 | 2.00 | 100.0% | 80% |
| 2 | elite | 3–6 | 4.00 | 100.0% | 80% |
| 3 | elite | 9–12 | 10.00 | 75.0% | 80% |
| 1 | boss | 1–3 | 2.00 | 100.0% | 50% |
| 2 | boss | 6–8 | 7.00 | 100.0% | 50% |
| 3 | boss | 10–13 | 12.00 | 100.0% | 50% |

最终 BOSS 不设硬带，只记录。

## 幕 × 类型 × duty 汇总

| 幕 | 类型 | duty | 场次 | 击杀中位 | P25 | P75 | ±1 覆盖 | 软狂暴 | 真实净损中位 | 真实死亡 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | boss | operation | 60 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 21.0 | 0.0% |
| 1 | boss | output | 20 | 3.0 | 3.0 | 3.0 | 100.0% | 0.0% | 45.0 | 0.0% |
| 1 | elite | operation | 40 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 19.0 | 0.0% |
| 1 | elite | output | 40 | 2.0 | 2.0 | 2.0 | 100.0% | 0.0% | 7.0 | 0.0% |
| 1 | normal | base | 80 | 1.0 | 1.0 | 2.25 | 100.0% | 0.0% | 0.0 | 0.0% |
| 1 | normal | build | 80 | 1.5 | 1.0 | 2.5 | 92.5% | 1.2% | 6.0 | 0.0% |
| 1 | normal | operation | 160 | 2.0 | 1.75 | 2.25 | 100.0% | 0.0% | 0.0 | 0.0% |
| 2 | boss | operation | 60 | 7.0 | 7.0 | 8.0 | 100.0% | 0.0% | 110.0 | 56.7% |
| 2 | boss | output | 40 | 7.0 | 7.0 | 7.0 | 100.0% | 0.0% | 110.0 | 87.5% |
| 2 | elite | operation | 40 | 4.0 | 4.0 | 5.0 | 100.0% | 0.0% | 44.0 | 0.0% |
| 2 | elite | output | 40 | 4.5 | 3.0 | 6.0 | 100.0% | 0.0% | 14.0 | 0.0% |
| 2 | normal | base | 80 | 2.0 | 2.0 | 3.0 | 100.0% | 0.0% | 16.0 | 0.0% |
| 2 | normal | build | 80 | 3.0 | 2.75 | 3.0 | 100.0% | 0.0% | 10.0 | 0.0% |
| 2 | normal | operation | 160 | 2.0 | 1.75 | 2.25 | 100.0% | 0.0% | 12.0 | 0.0% |
| 3 | boss | operation | 40 | 12.5 | 12.0 | 13.0 | 97.5% | 0.0% | 110.0 | 100.0% |
| 3 | boss | output | 20 | 10.0 | 10.0 | 10.0 | 100.0% | 0.0% | 110.0 | 100.0% |
| 3 | elite | operation | 40 | 10.0 | 10.0 | 11.0 | 100.0% | 95.0% | 110.0 | 87.5% |
| 3 | elite | output | 40 | 11.0 | 9.75 | 13.0 | 87.5% | 100.0% | 110.0 | 90.0% |
| 3 | normal | base | 80 | 5.0 | 4.75 | 5.25 | 100.0% | 0.0% | 41.0 | 0.0% |
| 3 | normal | build | 80 | 6.0 | 5.5 | 6.0 | 100.0% | 0.0% | 16.0 | 0.0% |
| 3 | normal | operation | 160 | 5.0 | 4.0 | 5.0 | 100.0% | 0.0% | 54.0 | 25.6% |

## 61 行基线

| id | 怪物 | 幕 | 类型 | duty | HP(ria max) | ATK | S3 击杀中位 | 真实净损 HP 中位* | 真实死亡% | 落带 |
|---|---|---|---|---|---|---|---|---|---|---|
| a1_brute_none | 重锤蛮兵 | 1 | normal | base | 140 | 17 | 3.0 | 42.0 | 0.0 | 是 |
| a1_bulwark_poison | 毒壳壁垒 | 1 | normal | base | 149 | 13 | 1.0 | 0.0 | 0.0 | 是 |
| a1_elite_brute_ice | 寒铁精英 | 1 | elite | output | 139 | 23 | 2.0 | 0.0 | 0.0 | 是 |
| a1_elite_caster_poison | 毒疫术士 | 1 | elite | operation | 218 | 20 | 2.0 | 22.0 | 0.0 | 是 |
| a1_hexer_none | 窃语咒师 | 1 | normal | operation | 122 | 14 | 2.0 | 0.0 | 0.0 | 是 |
| a1_striker_light | 辉光游侠 | 1 | normal | build | 117 | 14 | 2.0 | 14.0 | 0.0 | 是 |
| a1_swarm_ice | 冰锋群蝠 | 1 | normal | base | 64 | 11 | 2.0 | 11.0 | 0.0 | 是 |
| a1_trickster_dark | 暗影诡匠 | 1 | normal | operation | 129 | 16 | 2.0 | 0.0 | 0.0 | 是 |
| a2_brute_dark | 暮色蛮兵 | 2 | normal | base | 309 | 20 | 2.0 | 16.0 | 0.0 | 是 |
| a2_brute_none | 铁臂蛮兵 | 2 | normal | base | 309 | 20 | 2.0 | 16.0 | 0.0 | 是 |
| a2_bulwark_light | 圣壳壁垒 | 2 | normal | build | 287 | 9 | 4.0 | 15.0 | 0.0 | 是 |
| a2_bulwark_none | 石壳壁垒 | 2 | normal | build | 216 | 9 | 3.0 | 10.0 | 0.0 | 是 |
| a2_caster_poison | 毒雾术士 | 2 | normal | operation | 257 | 17 | 1.0 | 0.0 | 0.0 | 是 |
| a2_elite_hexer_dark | 深渊咒师 | 2 | elite | operation | 386 | 21 | 4.0 | 55.0 | 0.0 | 是 |
| a2_elite_swarmking_fire | 炎爆群王 | 2 | elite | output | 627 | 9 | 6.0 | 17.0 | 0.0 | 是 |
| a2_striker_dark | 暗行游侠 | 2 | normal | operation | 257 | 17 | 2.0 | 13.0 | 0.0 | 是 |
| a2_swarm_fire | 炎锋群蝠 | 2 | normal | base | 273 | 13 | 3.0 | 18.0 | 0.0 | 是 |
| a2_trickster_none | 迷面诡匠 | 2 | normal | build | 209 | 10 | 3.0 | 20.0 | 0.0 | 是 |
| a3_brute_light | 辉铁蛮兵 | 3 | normal | base | 583 | 16 | 4.0 | 35.0 | 0.0 | 是 |
| a3_brute_none | 深渊蛮兵 | 3 | normal | base | 479 | 16 | 6.0 | 51.0 | 0.0 | 是 |
| a3_bulwark_fire | 熔壳壁垒 | 3 | normal | build | 708 | 8 | 6.0 | 16.0 | 0.0 | 是 |
| a3_bulwark_none | 黑曜壁垒 | 3 | normal | build | 708 | 8 | 6.0 | 18.0 | 0.0 | 是 |
| a3_caster_ice | 霜语术士 | 3 | normal | operation | 2673 | 24 | 5.0 | 48.0 | 0.0 | 是 |
| a3_elite_trickster_dark | 终末庄家 | 3 | elite | operation | 753 | 32 | 11.0 | 110.0 | 75.0 | 是 |
| a3_elite_warden_light | 圣盾守关 | 3 | elite | output | 680 | 30 | 13.0 | 110.0 | 80.0 | 否 |
| a3_striker_light | 圣辉游侠 | 3 | normal | base | 875 | 12 | 5.0 | 41.0 | 0.0 | 是 |
| a3_swarm_poison | 毒针群蝠 | 3 | normal | build | 3750 | 6 | 4.0 | 12.0 | 0.0 | 是 |
| a3_trickster_dark | 深渊诡匠 | 3 | normal | operation | 1001 | 26 | 5.0 | 58.0 | 0.0 | 是 |
| abyssal_cantor | 深渊咏者 | 2 | elite | operation | 527 | 28 | 5.0 | 44.0 | 0.0 | 是 |
| acid_golem | 锈铁傀儡 | 1 | elite | output | 211 | 14 | 2.0 | 14.0 | 0.0 | 是 |
| annihilation_apostle | 湮灭使徒 | 3 | normal | base | 729 | 20 | 5.0 | 45.0 | 0.0 | 是 |
| annihilation_lord | 湮灭领主 | 3 | elite | output | 1920 | 56 | 9.5 | 110.0 | 100.0 | 是 |
| beguiling_lantern | 迷魂灯笼 | 2 | normal | operation | 347 | 19 | 3.0 | 10.5 | 0.0 | 是 |
| blasphemy_priest | 邪颂祭司 | 2 | elite | output | 656 | 9 | 3.0 | 14.0 | 0.0 | 是 |
| collapsing_core | 坍缩星核 | 3 | normal | build | 812 | 14 | 6.0 | 38.0 | 0.0 | 是 |
| corrupted_slime | 腐化史莱姆 | 1 | normal | base | 105 | 14 | 1.0 | 0.0 | 0.0 | 是 |
| cracked_statue | 裂石像 | 1 | normal | operation | 129 | 14 | 3.0 | 30.0 | 0.0 | 是 |
| defiled_scribe | 亵渎书吏 | 2 | normal | operation | 360 | 21 | 2.0 | 18.5 | 0.0 | 是 |
| ember_golem | 余烬傀儡 | 1 | normal | build | 99 | 12 | 4.0 | 39.0 | 0.0 | 否 |
| final_watcher | 终焉守望 | 3 | elite | operation | 1215 | 51 | 10.0 | 110.0 | 100.0 | 是 |
| frost_bat | 寒鳞蝠 | 1 | normal | build | 93 | 11 | 1.0 | 0.0 | 0.0 | 是 |
| humus_worm | 腐殖巨蠕 | 1 | elite | operation | 197 | 15 | 2.0 | 16.0 | 0.0 | 是 |
| riftsoul_wanderer | 裂界游魂 | 3 | normal | operation | 2323 | 43 | 3.5 | 65.5 | 25.0 | 是 |
| rust_blind_bat | 锈盲蝠 | 1 | normal | operation | 102 | 12 | 1.0 | 0.0 | 0.0 | 是 |
| shadow_acolyte | 暗影信徒 | 2 | normal | base | 276 | 18 | 3.0 | 37.0 | 0.0 | 是 |
| toxin_spore | 毒孢菌 | 1 | normal | build | 93 | 13 | 1.0 | 0.0 | 0.0 | 是 |
| void_echo | 虚空回响 | 3 | normal | operation | 569 | 38 | 5.0 | 110.0 | 77.5 | 是 |
| void_whisperer | 虚空低语者 | 2 | normal | build | 287 | 12 | 2.0 | 8.0 | 0.0 | 是 |
| abyss_watcher | 深渊监视者 | 3 | boss | operation | 2414 | 60 | 13.0 | 110.0 | 100.0 | 是 |
| acid_ghoul | 酸蚀恶鬼 | 1 | boss | operation | 300 | 17 | 2.0 | 19.0 | 0.0 | 是 |
| brittle_gargoyle | 碎裂石像鬼 | 1 | boss | operation | 425 | 30 | 2.0 | 35.0 | 0.0 | 是 |
| cocoon_sentinel | 茧居石雕 | 1 | boss | output | 272 | 18 | 3.0 | 45.0 | 0.0 | 是 |
| frozen_urn | 冰封铁瓮 | 1 | boss | operation | 272 | 21 | 2.0 | 21.0 | 0.0 | 是 |
| grand_inquisitor | 耻辱审判官 | 3 | boss | operation | 2362 | 58 | 12.0 | 110.0 | 100.0 | 是 |
| hero_shadow | 勇者的阴影 | 3 | boss | none | 2919 | 69 | 16.0 | 110.0 | 100.0 | — |
| manic_elementalist | 躁怒元素使 | 2 | boss | output | 903 | 30 | 7.0 | 110.0 | 100.0 | 是 |
| maze_whisperer | 迷宫低语者 | 2 | boss | operation | 958 | 26 | 7.0 | 37.0 | 0.0 | 是 |
| nameless_void | 无名虚空 | 2 | boss | output | 778 | 30 | 7.0 | 110.0 | 75.0 | 是 |
| scale_inquisitor | 天平审判官 | 2 | boss | operation | 736 | 28 | 8.0 | 110.0 | 75.0 | 是 |
| shattered_king | 碎裂魔王 | 3 | boss | output | 3506 | 53 | 10.0 | 110.0 | 100.0 | 是 |
| whispering_cultist | 呓语教徒 | 2 | boss | operation | 805 | 33 | 7.0 | 110.0 | 95.0 | 是 |

\* 真实净损按 `入场−出场` 记录；表中为按 maxHP 封顶后的生存读数，原始公式值见 `baseline_61.json` 的 `net_hp_med`，斩杀溢出比例见 `overkill_pct`。

## 异常清单（49 条）

- `a1_bulwark_poison` 毒壳壁垒（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 149，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 139，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 139，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_brute_ice` 寒铁精英（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 139，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 218，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_elite_caster_poison` 毒疫术士（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 218，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_hexer_none` 窃语咒师（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 122，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_hexer_none` 窃语咒师（act1 normal）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 122，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_striker_light` 辉光游侠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 117，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_swarm_ice` 冰锋群蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 64，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_trickster_dark` 暗影诡匠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 129，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a1_trickster_dark` 暗影诡匠（act1 normal）：过半场次出现连续 ≥2 拍只干扰不输出；中位 2.0，HP 129，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_brute_dark` 暮色蛮兵（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 309，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_brute_none` 铁臂蛮兵（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 309，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_caster_poison` 毒雾术士（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 257，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 4.0，HP 386，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a2_elite_hexer_dark` 深渊咒师（act2 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 4.0，HP 386，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `a2_striker_dark` 暗行游侠（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 257，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `a2_swarm_fire` 炎锋群蝠（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 3.0，HP 273，≤2 回合击杀 40.0%，软狂暴 0.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 11.0，HP 753，≤2 回合击杀 0.0%，软狂暴 95.0%。
- `a3_elite_trickster_dark` 终末庄家（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 11.0，HP 753，≤2 回合击杀 0.0%，软狂暴 95.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 13.0，HP 680，≤2 回合击杀 0.0%，软狂暴 100.0%。
- `a3_elite_warden_light` 圣盾守关（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 13.0，HP 680，≤2 回合击杀 0.0%，软狂暴 100.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：过半场次出现连续 ≥2 拍只干扰不输出；中位 5.0，HP 527，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `abyssal_cantor` 深渊咏者（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 5.0，HP 527，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 211，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 211，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_golem` 锈铁傀儡（act1 elite）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 2.0，HP 211，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `annihilation_lord` 湮灭领主（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 9.5，HP 1920，≤2 回合击杀 0.0%，软狂暴 100.0%。
- `annihilation_lord` 湮灭领主（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 9.5，HP 1920，≤2 回合击杀 0.0%，软狂暴 100.0%。
- `blasphemy_priest` 邪颂祭司（act2 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 3.0，HP 656，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `corrupted_slime` 腐化史莱姆（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 105，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cracked_statue` 裂石像（act1 normal）：一次性 trait「break_skip」在所有场次均未触发（_done=false）；中位 3.0，HP 129，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `defiled_scribe` 亵渎书吏（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 360，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `final_watcher` 终焉守望（act3 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 10.0，HP 1215，≤2 回合击杀 0.0%，软狂暴 95.0%。
- `final_watcher` 终焉守望（act3 elite）：达到软狂暴起算回合比例 ≥20%；中位 10.0，HP 1215，≤2 回合击杀 0.0%，软狂暴 95.0%。
- `frost_bat` 寒鳞蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 93，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 197，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `humus_worm` 腐殖巨蠕（act1 elite）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 2.0，HP 197，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `rust_blind_bat` 锈盲蝠（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 102，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `toxin_spore` 毒孢菌（act1 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 1.0，HP 93，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `void_whisperer` 虚空低语者（act2 normal）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 287，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `acid_ghoul` 酸蚀恶鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 300，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `brittle_gargoyle` 碎裂石像鬼（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 425，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `cocoon_sentinel` 茧居石雕（act1 boss）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 3.0，HP 272，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `frozen_urn` 冰封铁瓮（act1 boss）：S3 旧口径 ≤2 回合被击杀比例 ≥20%；中位 2.0，HP 272，≤2 回合击杀 100.0%，软狂暴 0.0%。
- `manic_elementalist` 躁怒元素使（act2 boss）：循环含干扰拍但 >50% 可观测场次一次未落地；中位 7.0，HP 903，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `scale_inquisitor` 天平审判官（act2 boss）：过半场次出现连续 ≥2 拍只干扰不输出；中位 8.0，HP 736，≤2 回合击杀 0.0%，软狂暴 0.0%。
- `whispering_cultist` 呓语教徒（act2 boss）：阶段标记 _phase2/_phase3 在所有场次均未触发；中位 7.0，HP 805，≤2 回合击杀 0.0%，软狂暴 0.0%。

---

# 阶段 0 说明与验收

## 0. 起步与收尾

- 起步 HEAD：`195d596a`（选房无默认高亮 + Boss 遗物单槽之后）。
- 收尾 HEAD：提交 4（`docs`，最终 HEAD；完整哈希见交付回报）。
- 工作区：本单只改 `tools/`、`tests/`、`tests/data/`、`docs/_evidence/` 与交接/台账文档；
  `scripts/`、`resources/` 无改动（见 §H）。仓库里另有历史未跟踪美术/文档产物，不属于本单。

## A. 边界与冻结输入

- 本单只测量、建夹具、定目标带；**未修改任何怪物 HP/ATK/意图/机制/资源，也未修改玩家侧**
  （ria 表、商店、Boss 遗物单槽、奖励 ×2.5、初始装备、房间数量、Draft、治疗、护盾）。
- 中档节点 `ria`：`NODE_RIA_TABLE`（普通节点 1/2/3/6、精英 4/7、Boss 9、最终 8）。
- 玩家 HP 基数：`BALANCE.player_hp_base = 110`；真实口径即按此值，不锁血、不自动回血。

## B. 六类冻结构筑 × 双口径矩阵

| 构筑 | 武器 | 成长/锻魂 | 技能/护符/消耗 | 种子 | 旧口径 | 真实口径 |
|---|---|---|---|---|---|---|
| S3 完整成长异元素 | fire_sword + ice_staff | growth+mastery，ACT2/3 各 +8 符号伤害 | 按幕 guard/aegis + 护符 + 治疗/净化 | 2001–2020 | 1460 | 1460 |
| S4 完整成长同元素 | fire_sword + flame_staff | 同 S3 | 同 S3 | 2001–2020 | 1460 | 1460 |
| 初始合法 | iron_sword + fire_sword | 关闭 | guard；治疗/净化 | 3001–3010 | 730 | 730 |
| 同元素爆发 | fire_sword + flame_staff | growth+mastery | meteor_judgment + ember_spark；rage/sharp；治疗/净化 | 3001–3010 | 730 | 730 |
| 防御/恢复 | iron_sword + fire_sword | growth+mastery | aegis + guard；guard/regen；治疗/大治疗 | 3001–3010 | 730 | 730 |
| 无消耗/护符/技能下限 | iron_sword + fire_sword | 关闭 | 无 | 3001–3010 | 730 | 730 |

- 原始逐场：`raw/<build>_<god|real>_actall.json`（共 11680 场）。
- 探针驾驶口径：每拍按最高伤害符号停轮；HP<35% 改停护盾/治疗符号；HP<40% 自动治疗；
  有干扰自动净化。技能/护符按构筑进入转轮（被动），不额外操作。
- 双口径逐场对应：同构筑 / 同 config / 同 node / 同 ria / 同 seed 的 god+real 各恰好一行，
  5840 对，`tools/monster_stage0_verify.py` 100189 检查 0 失败。

## C. 唯一 W12BAND 与例外

- 带取 S3 **旧口径击杀回合**（1M HP 夹具，可读到击杀）；宽度 ≤3；中心为实测中位。
- 落带 = 怪物中位在带内 **且** 逐场 ±1 覆盖 ≥ cap（普通/精英 80%、BOSS 50%）。
  带表上方的「怪物覆盖」是怪物中位落带比例，仅作读数；例外表按逐怪 ±1 覆盖登记。
- 例外 2 条：

| 怪物 | 幕/类型 | 中位 | 带 | 例外原因 |
|---|---|---:|---|---|
| 余烬傀儡 | ACT1 普通 | 4 | 1–4 | ±1 覆盖 70% < 80%（回合分布偏长） |
| 圣盾守关 | ACT3 精英 | 13 | 9–12 | 中位 13 > 上限 12；±1 覆盖 75% < 80% |

- 最终 BOSS「勇者的阴影」不设硬带，只记录：S3 击杀中位 16、真实 110 HP 死亡 100%。

## D. 读数解读（必须与带一起看）

- S3 是**完整成长参考构筑**，ACT1/ACT2 击杀显著快于文档方向带：普通 1–4、精英 1–3/3–6、
  BOSS 1–3/6–8。方向带（4–6/6–9/8–13 等）只作设计参考，不是本单门禁。
- 真实 110 HP 口径（S3）显示 ACT2 BOSS 死亡 69%，ACT3 BOSS 100%、精英 89%、普通 13%；
  ACT1 全类型 0%。这是生存读数，阶段 0 只登记，不在本单改怪物或玩家侧。
- 下限构筑（无消耗/护符/技能）按计划允许失败：ACT1 BOSS 100%、ACT2 BOSS 100%、
  ACT3 普通/精英/BOSS 100% 死亡；不能据此判定「只有单一解」。
- 「核心机制未兑现」多数是 S3 击杀过快导致阶段/干扰拍未发生（如 `_phase2/_phase3` 全未触发），
  阶段 0 只标记现象；后续改造单再区分「未接线」与「来不及发生」。

## E. 异常七类覆盖

| 类型 | 条数 | 说明 |
|---|---:|---|
| 异常血牛 | 0 | 无怪物同时满足 HP 前 25% 且击杀中位高于同类 ≥2 |
| 一/二回合死亡怪 | 23 | ACT1/ACT2 普通与 ACT1 BOSS 为主 |
| 零伤害干扰拍 | 5 | 连续 ≥2 拍只干扰或循环无直接伤害 |
| 核心机制未兑现 | 17 | 一次性 trait 未触发 / 阶段未触发 / 干扰拍未落地 |
| 破甲窗口过长 | 0 | 带甲怪物无连续 >3 拍无直接攻击 |
| 软狂暴高频 | 4 | ACT3 精英（含终末庄家、圣盾守关、湮灭领主、终焉守望） |
| 只有单一解（迹象） | 未标记 | 需机制级探针；下限构筑失败按计划允许，不能据此判定 |

## F. 旧数据归档

- 旧 `tests/data/w13_band_final.json`、`w13_band_exceptions.json` 已移入
  `archive/`，不再作为活跃门禁；`tests/w12_band_contract_test.gd` 只读
  `tests/data/monster_band_final.json` + `monster_band_exceptions.json`。
- `docs/平衡_回合目标带_2026-12-12.md` 的平档带降为历史证据，不再声称唯一真源。

## G. 门禁

- manifest：`MONSTERMANIFEST|RESULT PASS (total=61 normal=36 elite=12 boss=12 final=1 fails=0)`
- 双口径逐场对应：`STAGE0VERIFY|pairs=5840 builds=6 checks=100189 fails=0`；`STAGE0VERIFY|RESULT PASS`
- 汇总重建：`STAGE0|rows=61 ... anomalies=49`；`STAGE0|RESULT PASS`
- 唯一带契约：`W12BAND|RESULT PASS (checks=1328 fails=0)`
- node quick（两次独立读数一致）：`SMOKE|RESULT PASS (checks=5829 total_checks=5831 fails=0 skipped=13)`；
  `LOGCHECK: OK (61 suite logs + 0 assertion steps)`；`[smoke] RESULT: ALL GREEN`
- legacy quick：`SMOKE|RESULT PASS (checks=4074 total_checks=4076 fails=0 skipped=13)`；
  `LOGCHECK: OK (61 suite logs + 0 assertion steps)`；`[smoke] RESULT: ALL GREEN`
- legacy full 121：`SMOKE|RESULT PASS (checks=4074 total_checks=4076 fails=0 skipped=13)`；
  `LOGCHECK: OK (120 suite logs + 1 assertion steps)`；`[smoke] RESULT: ALL GREEN`；
  运行记录 `[smoke] recorded last --full: 195d596a`（提交前 HEAD，本单工作区）。

## H. 零生产/资源改动证据

- `git diff --stat -- scripts resources`：空。
- `git status --short -- scripts resources`：空。
- 本单只新增/修改 `tools/`、`tests/`、`tests/data/`、`docs/_evidence/` 与文档。

## I. 提交

1. `75e68b24` `feat(tools)`：双口径探针 + 61 清单 + 汇总/校验工具。
2. `b9611389` `data(balance)`：61 行基线 + 唯一 W12BAND + 旧带归档。
3. `826a8306` `test(balance)`：W12BAND 契约改读阶段 0 唯一数据。
4. 本提交 `docs`：阶段 0 报告门禁/异常/交接/台账。

