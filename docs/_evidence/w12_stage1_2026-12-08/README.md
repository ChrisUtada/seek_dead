# W12 阶段一 · 证据目录（2026-12-08）

| 文件 | 内容 |
|---|---|
| `w12_room_duty.txt` | A13 抽怪专项：67 checks，两个种子签名（独立进程复跑一致） |
| `w5c.txt` | W5C：161 checks，含 H 组真局软狂暴（普通 7 回合 / 精英 9 回合） |
| `w12_loot_explore_test.log` 等 11 份 | 抽怪/充能/房位改动波及的定向套件读数（见回报 §6） |
| `band_summary.md` | 尺子 B 三张表 + 差值 + HP/ATK 建议 + 尺子 C（工具生成） |
| `full_single_process.txt` | **终验**：`run_smoke.bat --full` 单进程整跑输出（108 步 ALL GREEN） |
| `full_run1_failed_w11m_guard.txt` | 首次 FULL：第 105 步 W11M 的 R7 源码守卫仍查旧文案（`至少到达 ACT1 BOSS`）→ 1 FAIL；已改守卫并单跑 W11M 133/133 |
| `w11m_after_guard_fix.txt` | W11M 修复后单套件读数（133 checks / 0 fails） |

原始行 `results.json` 不入库（`.gitignore`：`docs/baseline/w12_band*/results.json`），
可用 `tools/w12_band_measure.tscn` 按回报 §1.4 的命令重跑生成。
