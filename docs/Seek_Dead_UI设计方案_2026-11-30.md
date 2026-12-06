# Seek Dead · 完整 UI 设计方案

> 日期：2026-11-30
> 用途：给其他 AI 出 UI 示例图 / 概念图的设计输入。本文只描述**视觉与信息设计**，不替代代码事实，也不定义新的玩法规则。
> 适用基线：`docs/Seek_Dead_统一设计基线与总体进度_2026-11-22.md`（含 2026-11-30 范围变更：真人验收不做；插带特效、整体 UI 改版不做）。
> 范围边界：**不做插带特效与整体 UI 改版**（美术资源原因）；本文不包含这两类内容。现有界面骨架与美术资源不推翻，只在既有风格上收敛与补齐。

---

## 0. 给 AI 出图的总提示词（先看这里）

> 如果你只复制一段，用这段：

```
像素风（pixel art）、西方奇幻（dark fantasy / medieval RPG）、复古掌机质感。
低饱和暗紫褐底 + 暖白发黄细线框 + 少量交互金；硬边框、直角、无圆角、无渐变、无玻璃拟态、无霓虹发光、无复杂花纹装饰。
1px 像素描边，UI 元素用离散色阶（不要平滑抗锯齿），字体为 12px 点阵字体（zpix / VonwaonBitmap 风格）。
画面清晰克制，信息优先：留白充足、层级靠边框粗细 / 明度 / 缩进表达，不靠装饰堆叠。
16:9 横屏，960×540 逻辑分辨率，安全区 16px。
不要：现代扁平化、圆角卡片、毛玻璃、厚重投影、华丽卷轴花纹、动漫赛璐璐、科幻 HUD、3D 渲染、真实光照。
```

风格关键词（中英对照，便于喂图）：

| 中文 | 英文提示词 |
|---|---|
| 像素风 | pixel art, pixel-perfect, 16-bit / 8-bit inspired |
| 西方奇幻 | dark fantasy, medieval RPG, dungeon, occult, alchemy |
| 复古 | retro handheld, CRT-era, vintage game UI, parchment, iron frame |
| 克制 | minimal ornament, clean grid, hard edges, no flourish |
| 暗色调 | muted dark plum / aubergine background, warm ivory lines |

---

## 1. 风格总纲

### 1.1 四个关键词如何落地

| 关键词 | 落地做法 | 禁止做法 |
|---|---|---|
| 像素风 | 所有图标/边框/角色按像素网格对齐；离散色阶；1px 描边；字体用现成点阵字体 `zpix.ttf` / `VonwaonBitmap-12px.ttf` | 平滑渐变、抗锯齿发糊、矢量曲线、写实材质 |
| 西方奇幻 | 暗紫褐地牢底色、羊皮纸/铁框/铜钉意象、元素符文以简洁像素图标表达、Boss 开幕信息有“仪式感”但靠排版不靠花纹 | 东方水墨、赛博朋克、日式动漫 UI、华丽巴洛克卷草 |
| 复古 | 掌机外壳式硬边框、角度化分割、点阵字体、低饱和、有限色数、状态用角标/短条而非复杂动画 | 毛玻璃、霓虹、现代 SaaS 卡片阴影 |
| 不要太繁复的装饰和线条 | 面板只用 1px 暖白/灰线框；重点用 2–3px 金框或红框；内部隔断用暗线；无多余装饰角花 | 多层嵌套框、雕花、光晕、渐变高光 |

### 1.2 视觉层级（只用四种手段）

1. **边框粗细**：普通 1px；选中/可交互 2px；危险/ lethal 2–3px。
2. **明度**：主文字暖白，次级灰米，弱信息暗灰褐。
3. **色相语义**：红=敌人/伤害/危险；金=可操作/奖励/匹配；蓝=护盾/护甲；绿=治疗/生命；紫=增益/史诗。
4. **位置与留白**：重要信息靠左上、中央、底部主操作区；说明文字进 tooltip，不挤主界面。

### 1.3 色板（直接取自 `scripts/ui/palette.gd`，出图请严格使用）

**背景（同色系明度差，不引入新色相）**

| 用途 | 色值 | 说明 |
|---|---|---|
| 主对决背景 | `#160d13` | 暗紫褐 |
| 整备界面背景 | `#100a10` | 略深 |
| 奖励界面背景 | `#0d0b12` | 更深 |
| 覆盖层遮罩 | `rgba(0,0,0,0.72)` | 弹窗压暗 |

**结构与文字**

| 用途 | 色值 |
|---|---|
| 面板底 / 卡片底 / 格子底 / tooltip 底 | `#1d1219` |
| 次级线框（面板、转轮格） | `#a99d89` |
| 主线框 / 主文字 | `#e2d7bd` |
| 内部隔断 / 悬停底 | `#3a222b` |
| 玩家文字 | `#b9b8b0` |
| 敌人文字 / 伤害 | `#e35b50` |
| 敌人暗部 / 危险框 | `#8c3438` |
| 次级文字 | `#a99d89` |
| 弱信息 | `#6e5f57` |
| 交互金（SPIN / 匹配 / 奖励） | `#d5a33d` |

**状态与品质**

| 用途 | 色值 |
|---|---|
| 护盾 / 护甲 | `#62a1c2` |
| 治疗 | `#a4bc4d` |
| 状态（燃烧/中毒/霜冻等） | `#ff9933`（语义例外橙） |
| 增益 | `#d9a6ff`（语义例外紫） |
| 金币 | `#d5a33d` |
| common / uncommon / rare / epic / 遗物 | `#a99d89` / `#a4bc4d` / `#62a1c2` / `#d9a6ff` / `#d5a33d` |

**三幕背景（只换配色，不新增美术）**

| 幕 | 背景 | 网格/底图 | 节点线 |
|---|---|---|---|
| ACT I | `#160d13` | `#1a1016` / `#1e1319` | `#3a2b31` |
| ACT II | `#0d1315` | `#101a1c` / `#142022` | `#2b3a3a` |
| ACT III | `#160d10` | `#1a1013` / `#201317` | `#3a2b30` |

### 1.4 字体与字号

- 字体：点阵字体 `assets/fonts/zpix.ttf`（中文）与 `VonwaonBitmap-12px.ttf`（数字/英文风格统一）。
- 字号档位（来自 `scripts/ui/type_scale.gd`）：标题 / 正文 / 小字 / 弱信息，逻辑分辨率 960×540 下建议 16 / 12 / 10 / 9 px，全部整数像素，不缩放模糊。
- 数字与标签必须等宽对齐；HP、护甲、充能、金币用“图标 + 数值”固定格式，不写长句。

### 1.5 通用组件规范（出图时所有界面共用）

| 组件 | 规范 |
|---|---|
| 主面板 | 直角、1px `#a99d89` 边框、`#1d1219` 实心底、四角可画 2px 铜钉（仅战斗外框，内部面板不画） |
| 子面板 | 1px `#3a222b` 内部隔断，或仅靠留白分组；禁止双层装饰框 |
| 主按钮 | 直角、2px `#d5a33d` 边框、底 `#1d1219`；hover 底 `#3a222b`；disabled 降明度不换色相 |
| 危险按钮 | 2–3px `#8c3438` 边框；文字 `#e35b50` |
| 卡片 | `#1d1219` 底、1px 品质色边框；选中改 2px `#a4bc4d` 边框，不靠叠色填充 |
| 稀有度条 | 卡片左上角 2px 短线或角标，颜色取品质色；不用文字“进阶/稀有”重复说明 |
| tooltip | `#1d1219` 实心底 + 1px `#a99d89` 边框；标题暖白、正文灰米、数值金色；不透明、不加阴影 |
| 图标 | 16×16 或 24×24 像素；优先复用 `assets/icons/16/` 与 `assets/ui/dark_ages/frames/`；风格不一致的图标不要混用 |
| 滚动条 | 细 1px 线 + 3px 滑块，色 `#6e5f57`；不画独立装饰槽 |

---

## 2. 界面总清单（需要 UI 设计的地方）

按玩家实际流程排列。每个界面给出：定位、内容块、状态、出图提示词。

### 2.0 全局框架：掌机外壳 / 安全区

- **定位**：所有战斗与覆盖界面外层统一“复古掌机外壳”框架；四角铆钉只出现在最外层。
- **内容块**：16:9 画面、四周 16px 安全区、顶部状态条、底部操作条。
- **状态**：常规 / 遮罩弹出（背景压暗 0.72）。
- **出图提示词**：`Retro handheld game frame, hard square corners, 1px warm ivory border, four small copper rivets, dark plum interior, 16px safe margin, no rounded corners, no glass, no glow.`

---

### 2.1 战斗主界面 BattleHud（`scenes/ui/battle_hud.tscn`）

**定位**：核心界面。玩家读敌人意图 → 选目标符号 → 手动停轮 → 看结算。所有信息为只读客观事实。

**内容块**（按现有节点布局）：

1. **顶栏**：ACT + 房间序号（左）、回合数（中）、商店按钮 / 下一房按钮（右）。金币紧跟房间号，放顶栏。
2. **左侧玩家面板**：标题（固定“玩家”）、HP（图标+数值）、护盾、成长常驻“艺N 铭N”、增益/减益短行。左栏仅 88px，多护符压缩为图标卡，名字进 tooltip。
3. **中央舞台**：玩家像素立绘（左）、敌人像素立绘（右）、脚下椭圆阴影、背景远景（雪/环境层）。敌人头顶显示当前意图小牌（图标 + 短词）。
4. **右侧敌人面板**：Boss 徽标（仅 Boss）、名称 + 元素、HP、护甲、弱点/抗性短标、当前意图（图标 + 文案 + tooltip）、充能、状态层数、机制短行（完整说明进 tooltip）。
5. **武器/装备区**：两把武器卡（24×24 像素图 + 名 + 熟练 R），下方技能 / 护符 / 遗物 / 腰带 4 格。
6. **转轮区（ReelDock）**：三列转轮格子 + 每列停轮按钮 + SPIN 主按钮。第三格预览入口在“✂ 精简”与“商店”之间；战斗内第三格仍在转时显示「🗂 预览」。
7. **消耗品腰带**：4 格，居中图标 + 剩余次数角标；不可用时降明度。
8. **金币框**：右下角独立金框 + 金币图标 + 数值。

**状态**：
- 常规（可操作）：SPIN 金框 2px。
- 敌人重击预警：意图牌红框 2px，tooltip 提示防御/治疗收益变化。
- U 触发：面板层显示“异常组合 U 占用本次追加名额”，W/T 显示“未结算：被 U 占用”。
- 最终 Boss P3：战斗内明确显示“进入最终和解阶段”。

**出图提示词**：
`Pixel-art dark fantasy slot-machine battle HUD, 960x540, three-reel slot at bottom center with 1px ivory grid and gold SPIN button, left compact player status panel, right enemy status panel with red intent badge, two weapon cards, four consumable slots, top ACT/room bar, warm ivory 1px lines on dark plum background, muted palette, minimal ornament, no glow, no rounded corners, no modern UI.`

---

### 2.2 章节开幕信息 ChapterIntro（`scenes/ui/chapter_intro.tscn`）

**定位**：当前 ACT 的 Boss 客观信息公开。覆盖层，不阻塞随机流。

**内容块**：幕名（ACT I/II/III）→ 氛围短句 → 本幕 8 房流程（文字列）→ Boss 立绘 + 名称 + 元素 + 弱抗 + 核心机制 → 继续按钮。

**状态**：仅展示客观信息，不给准备方向或推荐答案。

**出图提示词**：
`Pixel-art dark fantasy chapter intro dialog, centered parchment-toned panel on dark overlay, boss pixel portrait on left, boss name element weakness resistance and short mechanic text on right, eight-room flow as simple text list, 1px gold frame, continue button, no decorative filigree, no gradients.`

---

### 2.3 战后三选一 RewardScreen（`scenes/ui/reward_screen.tscn`）

**定位**：战后主要构筑改造。一次战斗只出现一次，普通/精英/Boss 结构不同。

**内容块**：标题（战后改造 / 精英高价值 / Boss 战利品）→ 说明短句 → 三张奖励卡横排 → 底部按钮（跳过 / 重抽 / 确认）。Boss 奖励含遗物 + 主题武器候选。

**卡片内容**（每张）：名称、类别、真实稀有度（品质色角标）、触发条件与实际效果、持有状态（新获得 / 仓库已有 / 已装备）、对当前转轮或组合的具体影响、满槽替换对象、是否需支付代价。完整说明进 tooltip。

**状态**：
- 普通战斗：3 张 `growth_only` 标准三选一。
- 精英：1 张 `weapon_acquire` + 2 张高价值强化，不可重抽（重抽按钮灰显并给 tooltip）。
- Boss：仅 `boss_weapon` / `boss_empty`，遗物不混入通用 Draft。
- 同一奖励组重复结算：`already_settled`，不追加 Draft。

**出图提示词**：
`Pixel-art dark fantasy post-battle reward screen, three horizontal item cards with thin rarity-colored top borders (grey green blue purple gold), centered on dark overlay, each card shows icon name short effect and ownership tag, small reroll/skip/confirm buttons at bottom, parchment panel frame, clean readable grid, no ornate scrollwork.`（另出一张精英版：第一张武器卡带 gold border，重抽按钮灰显。）

---

### 2.4 商店 ShopScreen（`scenes/ui/shop_screen.tscn`）

**定位**：玩家主动付费修正。每房 4 格、每幕 2 次武器机会、reroll 冻结武器。

**内容块**：标题 + 当前金币 → 页签（购买 / 售出）→ 购买页 4 格货架卡（图标、价格、购买状态、hover 显示名称/条件/效果/次数）→ 售出页四列（武器 / 技能 / 护符 / 消耗品）→ 底部（reroll / 离开）。

**状态**：
- 已装备 / 仓库已有：卡面角标，禁止重复购买。
- 空池回退：允许空位留白，不用异类硬塞。
- 键盘焦点：焦点框 2px 金色，不靠截断隐藏关键条件。

**出图提示词**：
`Pixel-art dark fantasy shop screen, four-item shelf grid with price tags and ownership badges, buy/sell tabs, gold counter top right, reroll and leave buttons bottom, 1px ivory lines, muted dark plum background, item icons 16px pixel style, no glassmorphism, no rounded corners, no excessive decoration.`（另出售出页：四列清单式列表，标题分行。）

---

### 2.5 整备 / 藏库 LoadoutScene（`scenes/ui/loadout_scene.tscn`）

**定位**：房间间整理构筑。两武器槽、技能、护符、消耗品腰带、熟练与铸式。军械库独立入口已取消，当前为线性流程内的整备场景。

**内容块**：营地背景（像素场景）→ 五个站位（武器 / 技能 / 主动 / 被动 / 铁砧，已实现角色站位）→ 上部标题与规则短句 → 子面板（当前分类物品列表，滚动）→ 底栏（计数 / 铁砧信息 / 确认按钮）。

**状态**：
- 武器满槽：进入原位替换流程，显示真实替换得失（含熟练不转移）。
- 技能满槽：真实替换，不静默折算。
- 护符/腰带满：替换或放弃，不自动塞入。

**出图提示词**：
`Pixel-art dark fantasy camp loadout screen, five small station markers along a camp background, left/right item selection panel with scrollable list, bottom bar with count and confirm button, hard 1px frames, parchment and iron tones, minimal ornament, no modern card shadows.`

---

### 2.6 图鉴与生涯 MetaScreen（`scenes/ui/meta_screen.tscn` + `codex_panel.gd`）

**定位**：局外内容池与来源图鉴，只读。

**内容块**：标题 + 副标题 → 图鉴按钮 → 分类网格（武器 / 技能 / 护符 / 消耗品等）→ 点开条目后详情面板（路线 / 机制 / 真实来源 / 使用次数 / 最高熟练 / 铭印）。归档武器标“已归档”。

**状态**：只展示客观数据，不显示“本局持有”。局外解锁 ≠ 本局持有。

**出图提示词**：
`Pixel-art dark fantasy codex screen, grid of small item icons with name labels, detail panel on right showing mechanism summary source tags and mastery, archived items marked with a small grey tag, 1px lines, parchment tone, no glowing rarity effects, restrained layout.`

---

### 2.7 组合面板 ComboPanel（`scenes/ui/combo_panel.tscn`）

**定位**：只读组合目录与来源分解。不重算、不消耗随机。

**内容块**：标题栏 + 关闭按钮 → 滚动列表。列表分五区：base 基础符号 / main 主组合 W / aux 技能组合 T / signature 签名 / universal 通用。每区有空分组不显示标题。每行显示：触发条件、效果、次数、来源（G 命中读 `pattern_match.patterns`，W/T/U 来源分解）、三态（已触发 / 可用 / 未解锁）。

**特殊入口**：战斗内第三格只读组合预览——前两列已停、第三列仍在转时左侧抽屉出现，不遮挡转轮；间歇期不提供该区段。

**出图提示词**：
`Pixel-art dark fantasy read-only combination catalog panel, left-side drawer, five labeled sections with small headers, list rows showing condition effect and source, three states indicated only by border color and small tag, 1px ivory lines, dark parchment background, no scroll ornament, no glow.`

---

### 2.8 动态弹窗与覆盖层（由 `battle_hud.gd` 运行时生成）

这些没有独立 `.tscn`，但都需要 UI 视觉规范。统一规范：全屏 `Control` 覆盖层、遮罩 `rgba(0,0,0,0.72)`、居中 `PanelContainer`、z-index 95–96、直角 1px 金/灰框、按钮区右对齐。

#### 2.8.1 武器替换确认 `_replace_dialog`

- 内容：当前武器卡 → 候选武器卡 → 真实得失列表（符号、精度、元素、签名、组合、熟练归属）→ 确认 / 取消。
- 状态：满槽时必现；取消不推进房间；确认只结算一次。
- 出图：`Pixel-art dark fantasy replacement confirmation dialog, two weapon cards side by side with arrow, list of concrete gains and losses below, confirm and cancel buttons, 1px gold frame on dark overlay, no glow.`

#### 2.8.2 营地 `_camp_dialog` / 线性营地 `_linear_camp_dialog`

- 内容：恢复 25% HP 或精简符号 / 卸除技能两个选项；精简入口有次数 gating（`left > 0`）。
- 出图：`Pixel-art dark fantasy camp choice dialog, two large options restore health or trim symbol, small remaining-use counter, dark overlay, plain hard frame.`

#### 2.8.3 事件 / 宝箱 `_special_dialog`（`request_special_room`）

- 内容：房间类型（宝箱 / 事件 / trash 等）→ 描述短句 → 选项列表（收益与代价明确）→ 确认 / 放弃 / 取消。
- 宝箱：开启前 UI 不含物品名/品质；开启后揭示一次。
- 事件：取消留在当前选择、放弃推进。
- 废铁改判：选项「使用改判（本房 1 次）」/「接受废铁」。
- 出图：`Pixel-art dark fantasy event choice dialog, title with kind tag, short description, two or three clearly labeled option buttons with cost and gain text, cancel and abandon separated, hard frame, dark overlay.`

#### 2.8.4 精简剪 `_trim_dialog`

- 内容：选择一个合法符号精简；显示精简前后真实格数；确认 / 取消。
- 出图：`Pixel-art dark fantasy trim dialog, single symbol selection list, before and after cell count shown as numbers, confirm button, minimal dark panel.`

#### 2.8.5 技艺成长 `growth_picker`

- 内容：候选技艺卡（坚韧 / 守势 / 备用药剂 / 回春 / 积蓄 / 蓄能 / 回收 / 余裕），卡面标明“技艺”，显示真实效果。
- 出图：`Pixel-art dark fantasy growth picker dialog, small grid of perk cards each tagged SKILL, short effect text, hard 1px borders, no rarity glow.`

#### 2.8.6 死亡 / 结算覆盖层

- 内容：死亡点（房间/节点/HP）、本局简短统计；死亡演出完成后才打开奖励/结算。
- 出图：`Pixel-art dark fantasy death summary overlay, dimmed battlefield behind, centered small panel with run stats and room of death, muted red accent, no dramatic glow, no fancy borders.`

---

### 2.9 转轮格子 tooltip 与飘字（`symbol_tooltip.gd` / `popup_pool.gd`）

**定位**：只读信息来源，不遮挡关键操作。

- **tooltip**：两行文本（标题 + 详情），定位在悬停格旁边；暖白标题、灰米正文、金色数值；不透明底、1px 边框。
- **飘字**：伤害红 `#e35b50`、护盾蓝 `#62a1c2`、治疗绿 `#a4bc4d`、状态橙 `#ff9933`、增益紫 `#d9a6ff`、金币金 `#d5a33d`；多段伤害按账本顺序逐段弹出，单段不叠总伤害大数字；护盾多格合并为一次「护盾 +N」汇总飘字。
- **出图提示词**：`Pixel-art floating combat numbers, discrete color coded text (red damage, blue shield, green heal, orange status, purple buff, gold coin), small pixel font, no glow, no particle trails, clean and readable on dark background.`

---

### 2.10 战斗背景与角色展示（美术资产，不做改版）

- 已有：`assets/bg/act1_bg.png`、`act1_bg_far.png`、角色像素序列帧、`assets/ui/dark_ages/frames/*`、`assets/ui/slot_frame.png` 等。
- 本文只要求：背景层与 UI 层分离；角色与环境用同一像素密度；三幕靠配色变体区分，不新增大套美术。
- 明确不做：插带特效、整体 UI 改版（美术资源原因）。

---

## 3. 状态与交互规范（出图时要能看出来）

| 状态 | 视觉表达 |
|---|---|
| 可交互 | 2px 金色边框（`#d5a33d`） |
| 已选中 | 2px 生命绿边框（`#a4bc4d`），底不变 |
| 不可用 / 冷却 / 满槽 | 降明度到 `#6e5f57` 线框，图标保留，文字进 tooltip |
| 危险 / 致死 / 重击 | 2–3px `#8c3438` 框 + 红字 `#e35b50` |
| 已触发组合 | 行首金色小三角或 1px 金下划线，不用发光 |
| 可用组合 | 灰米文字 + 灰线框 |
| 未解锁组合 | 弱信息 `#6e5f57`，不隐藏条目 |
| U 占用 | 灰显 W/T 行，明确写“未结算：被 U 占用” |
| 归档物品 | 右下角小灰标“已归档”，不删除也不高亮 |
| 本局持有 vs 局外解锁 | 卡面角标区分“新获得 / 仓库已有 / 已装备”，局外解锁不参与禁购 |

---

## 4. 给 AI 出图的统一负面提示词（所有界面都加）

```
No rounded corners, no glassmorphism, no gradient fill, no soft shadows, no glow, no neon,
no modern flat design, no SaaS dashboard, no 3D render, no realistic lighting,
no ornate scrollwork, no baroque filigree, no anime cel shading, no cyberpunk HUD,
no excessive lines or nested frames, no busy patterns, no low-resolution blur, no anti-aliased mess.
Text must be crisp pixel font, readable, not decorative gibberish.
```

---

## 5. 出图任务清单（可直接分派）

| # | 图名 | 对应本文章节 | 尺寸建议 |
|---|---|---|---|
| 1 | 战斗主界面 | §2.1 | 960×540 |
| 2 | 章节开幕 Boss 信息 | §2.2 | 960×540 |
| 3 | 战后三选一（普通） | §2.3 | 960×540 |
| 4 | 战后三选一（精英，武器 + 2 强化，重抽灰显） | §2.3 | 960×540 |
| 5 | 商店购买页 | §2.4 | 960×540 |
| 6 | 商店售出页 | §2.4 | 960×540 |
| 7 | 整备 / 营地藏库 | §2.5 | 960×540 |
| 8 | 图鉴与生涯 | §2.6 | 960×540 |
| 9 | 组合面板（含左侧战斗内预览抽屉） | §2.7 | 960×540 |
| 10 | 武器替换确认弹窗 | §2.8.1 | 640×360 |
| 11 | 营地二选一弹窗 | §2.8.2 | 640×360 |
| 12 | 事件 / 宝箱选择弹窗 | §2.8.3 | 640×360 |
| 13 | 精简剪弹窗 | §2.8.4 | 640×360 |
| 14 | 技艺成长选择弹窗 | §2.8.5 | 640×360 |
| 15 | 死亡 / 结算覆盖层 | §2.8.6 | 960×540 |
| 16 | 飘字与 tooltip 样式板 | §2.9 | 480×270 |
| 17 | 三幕配色变体对照（同战斗布局，换背景色） | §1.3 | 3× 960×540 |

---

## 6. 与本文不冲突的既有事实（重要）

- 本文不新增玩法规则，不要求其他 AI 在图中发明不存在的按钮或奖励。
- 图中出现的按钮、字段、状态，都能在 `scenes/ui/*.tscn` 或 `scripts/ui/*.gd` 找到对应实现或明确规划。
- 真人验收不做；示例图只用于视觉风格与信息层级对齐，不作为可玩性证据。
- 插带特效、整体 UI 改版不做；不要为这两项出图。
- 图鉴 `mechanism_summary`、双方失败演出与 hover 属于已登记但尚未完成的小项，出图可按本文规范表达，但不强制视为当前已实现功能。
