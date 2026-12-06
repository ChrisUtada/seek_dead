# agent-sprite-forge 落地配置清单（待确认）

日期：2026-11-30
目标：用 `0x0funky/agent-sprite-forge` 给玩家骑士生成完整攻击动画（起手→挥砍→命中→收招），先跑最小验证，不接入游戏。
状态：**待确认，未安装、未克隆、未改任何项目文件**。

---

## 一、本地环境核查结果（实测）

| 前置条件 | 状态 | 说明 |
|---|---|---|
| Python | ✅ 3.13.14 | 满足 3.10+ |
| Pillow | ✅ 13.0.0 | 满足 >=10.1 |
| numpy | ❌ 缺失 | 需 `pip install numpy` |
| scipy | ❌ 缺失 | 需 `pip install scipy` |
| ffmpeg | ❌ 缺失 | 需 >=5.1（含 libvpx-vp9 / libx264） |
| git | ✅ 2.55.0 | 满足 |
| Claude Code CLI | ✅ 2.1.332 已装 | 可作 skill 宿主 |
| Codex CLI | ❌ 未安装 | 本地免 key 生图路线不可用 |
| Grok CLI | ❌ 未安装 | 本地免 key 视频路线不可用 |
| 图像/视频模型 API key | ❌ 全部 unset | OPENAI / GOOGLE / GEMINI / XAI / ARK / FAL 均无 |
| forge 仓库 | ❌ 未克隆 | 需 clone |

**结论：当前环境一条生成路线都不具备**——forge 的路线优先级是 ①API key → ②本地 Codex/Grok CLI → ③codeart2d 纯代码绘制。前两条全缺，只剩③可跑。

---

## 二、三条可选路线

| 路线 | 需要你做什么 | 生成质量 | 成本 |
|---|---|---|---|
| **R1 · 配 API key**（推荐） | 提供一个图像/视频模型 key（fal.ai / xAI / OpenAI 等之一），我写进环境变量 | 最好，image-to-video 直接用 | 按模型调用计费 |
| **R2 · 装本地 CLI 登录** | 你本地登录 Codex 或 Grok CLI（用订阅额度，不用 API key） | 好，但 Grok 快肢体易漂移 | 走你的订阅额度 |
| **R3 · codeart2d 纯代码** | 无需 key、无需 CLI，只装 numpy/scipy/ffmpeg | 程序化绘制，风格可控但较机械 | 免费，仅积分/算力 |

> 说明：Claude Code CLI 虽已安装，但它本身**不提供 image_gen 能力**（那是 Codex CLI 的能力）。所以即使装了 forge skill，没有 R1/R2 仍无法生成图/视频，只能走 R3。

---

## 三、执行步骤（确认路线后）

**阶段 0 · 环境补齐**
1. 安装 numpy + scipy（`pip install numpy scipy`）
2. 安装 ffmpeg（Windows：winget / 官方二进制，含 vp9 + x264）
3. 按所选路线配置 key 或 CLI

**阶段 1 · 部署 forge**
4. clone `0x0funky/agent-sprite-forge` 到 `.workbuddy/vendor/`
5. 安装为 Claude Code skill：`claude plugin marketplace add ... --sparse .claude-plugin skills` + `claude plugin install agent-sprite-forge@agent-sprite-forge`
6. 跑 `python -m pip install -r requirements.txt`

**阶段 2 · 最小验证（玩家骑士 attack）**
7. 以现有 `hero_hd_80.png` 为 master，用 `$video2dsprite` 生成 1 个 attack 动作
8. 明确要求：side view / no rotation / same palette / pixel finish / 80×80 cells / binary alpha / 报告 routes 与 QC
9. 输出 Godot SpriteFrames + review sheet

**阶段 3 · 验收**
10. 人工看 review sheet：角色是否漂移、帧是否干净、循环是否顺
11. 质量达标再考虑扩展到 idle/hurt 与 3 个 BOSS

---

## 四、待确认

1. **走哪条路线**：R1（给 key）/ R2（装 CLI 登录）/ R3（纯代码，免费）？
2. **范围**：先只做玩家骑士 attack 验证，还是直接做 idle+attack+hurt 三动作？
3. 若 R1，你倾向哪个 provider（fal.ai / xAI / OpenAI / 其他）？

---

## 五、风险与纪律

- ⚠️ 换图/动画不改战斗逻辑：本任务产物为独立资源，不动 `battle_animator.gd` 等现有代码
- ⚠️ 生成资产不受仓库 MIT 覆盖，受对应模型 provider 条款约束；本项目的角色是自有 IP，合规无碍
- ⚠️ Godot 导出只做 parse-level 验证，尚未在编辑器中人工打开确认
- ⚠️ 小尺寸（80×80）+ 720p 视频，快动作易色偏/抖动，需预留 retake 与人工筛帧
