# type_scale.gd — 老虎机对决字号阶梯
#
# Phase 0（UI 重构）：把散落的魔法字号集中为语义化常量。
# Phase 3（响应式）：viewport 从 640×360 升级到 1280×720 后，
#   全阶梯同步放大 ~35-50%，保证可读性。
# 复古掌机 P2：viewport 降至 480×270，全阶梯按 ~原值/2.4 重标定。
# 复古掌机字体方案（最终）：default_font = VonwaonBitmap-12px.tres（Latin/数字位图字），
#   其 FontFile.fallbacks 串接 zpix_font.tres 兜底中文（两者皆像素字，观感统一）。
#   allow_system_fallback=true 作最后安全网。全阶梯沿用 9-13px 区间，字号为 Godot 缩放位图，
#   不另降档（VonwaonBitmap 本身 12px，缩到 9-11px 仍清晰）。
class_name TypeScale
extends RefCounted

# 字号取 VonwaonBitmap-12px.tres 的缓存位图尺寸（9/10/16/50），
# 非缓存尺寸会被非整数缩放导致像素发虚（观感像换了字体）——故阶梯全部落在缓存值上。
const SYMBOL   := 16  # 转轮格子内符号（格子 38px；16 为缓存位图尺寸，不虚）
const CARD     := 12  # 整备左栏单行卡标题（12 同时是 Vonwaon 与 zpix 中文原生点阵，缩放 10px 会毛边）
const REEL     := 10  # 转轮格子符号 / 全屏覆盖大字（原 11 非缓存，缩放发虚）
const OVERLAY  := 10  # 飘字 / 覆盖层标题
const TITLE    := 10  # 界面主标题（Seek Dead · 老虎机对决；原 11 非缓存）
const LEAD     := 10  # 子界面标题（整备 · 选择携带物品 / 列头）
const SUBTITLE := 10  # 主操作按钮（SPIN）
const BODY     := 10  # 正文标签（玩家/敌人 / 铁砧标题）
const MEDIUM   := 9   # 数值行（HP、确认/返回按钮）
const META     := 9   # 信息栏（房间/回合/护盾/副按钮/卡片名）
const TINY     := 9   # 弱信息（本局加成/日志/描述/图例/tooltip）
const CAPTION  := 9   # 极弱说明（副标题下一行的小字/升级花费；原 8 非缓存）
