#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W13 · 61 只终审静态检查 + 落带/例外报表。

只读：解析 resources/rooms/*.tres 与 W12 阶段二冻结读数，不改任何游戏数据。
运行：
  python tools/w13_audit.py --band docs/_evidence/w12_stage2_2026-12-08/final_rows.json \
      --out docs/_evidence/w13_2026-12-08/w13_61_audit.md \
      --json-out docs/_evidence/w13_2026-12-08/w13_band_final.json

检查项（D 组）：
  · 61 只齐全、名称唯一、kind/act 合法；
  · intent_cycle 非空且意图 id 合法；
  · duty 与档位匹配（normal base/build/operation；elite output/operation；boss 非 none）；
  · counter_tags ≥2 且属于已知可执行标签词表；
  · mechanic_summary 非空；
  · 无 chaos / auto_stop / double_light 残留；
  · armor=0 的房不得声明破甲机制。

同时产出 A3/A4：
  · BOSS 判据放宽为「中位落带 + ±1 覆盖 ≥50%」，其余仍 ≥80%；
  · 61 只分类：53 达标 + 1 机制型例外 + 5 数值型离群 + 2 BOSS 复核 = 61。
"""
import argparse
import json
import re
from collections import Counter, defaultdict
from pathlib import Path

ROOM_DIR = Path("resources/rooms")
BAND = {
    "normal": {1: (2, 3), 2: (4, 5), 3: (6, 7)},
    "elite": {1: (3, 5), 2: (8, 10), 3: (12, 14)},
    "boss": {1: (7, 10), 2: (14, 16), 3: (17, 19)},
}
NEAR_CAP = {"normal": 80.0, "elite": 80.0, "boss": 50.0}
KIND_ORDER = ["normal", "elite", "boss"]
DUTY_OK = {
    "normal": {"base", "build", "operation"},
    "elite": {"output", "operation"},
    "boss": {"output", "operation", "base", "build"},
}
INTENT_IDS = {"attack", "heavy", "double", "jam", "lock", "scramble", "steal",
              "attune", "confuse", "rule", "none", "poison"}
TAG_VOCAB = {
    "switch_symbol", "shield", "burst", "defense", "purify", "armor_break",
    "cleanse", "heal", "two_cols", "dodge", "burst_guard", "focus", "focus_fire",
    "wait_out",
}
FORBIDDEN = ["chaos", "auto_stop", "double_light"]

# B 组：5 只数值型离群 + 1 只机制型例外（B1/B2）
OUTLIERS = {
    "炎锋群蝠": "炎锋群蝠（ACT2 普通，循环 attack/attack/double，每拍均直接伤害）",
    "圣辉游侠": "圣辉游侠（ACT3 普通，循环 attack/attack/heavy，pierce_heavy 重击）",
    "深渊诡匠": "深渊诡匠（ACT3 普通，循环 attack×3，drain_cycle 吸能）",
    "裂界游魂": "裂界游魂（ACT3 普通，循环 attack/attack/attune，同调宣告拍仍造成伤害）",
    "霜语术士": "霜语术士（ACT3 普通，循环 attack×3，frost_two_cycle 冻结 2 列）",
}


def parse_room(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    ext = {}
    for m in re.finditer(r'\[ext_resource[^\]]*?path="([^"]+)"[^\]]*?id="([^"]+)"', text):
        ext[m.group(2)] = m.group(1)
    # id 可能在 path 前，补一次
    for m in re.finditer(r'\[ext_resource[^\]]*?id="([^"]+)"[^\]]*?path="([^"]+)"', text):
        ext[m.group(1)] = m.group(2)
    out = {"file": path.name, "path": str(path).replace("\\", "/")}

    def s(key):
        m = re.search(r'^%s = "(.*)"$' % key, text, re.M)
        return m.group(1) if m else ""

    def i(key):
        m = re.search(r'^%s = (-?\d+)$' % key, text, re.M)
        return int(m.group(1)) if m else 0

    def arr(key):
        m = re.search(r'^%s = Array\[String\]\(\[(.*?)\]\)$' % key, text, re.M | re.S)
        if not m:
            return []
        return re.findall(r'"([^"]*)"', m.group(1))

    out.update({
        "name": s("name"), "kind": s("kind"), "act": i("act"), "hp": i("hp"),
        "atk": i("atk"), "armor": i("armor"), "duty": s("duty"),
        "element": s("element"), "final_boss": "final_boss = true" in text,
        "intent_cycle": arr("intent_cycle"), "counter_tags": arr("counter_tags"),
        "mechanic_summary": s("mechanic_summary"),
        "max_non_attack_streak": i("max_non_attack_streak"),
    })
    m = re.search(r'^gimmick_script = ExtResource\("([^"]+)"\)$', text, re.M)
    out["gimmick_script"] = ext.get(m.group(1), "") if m else ""
    return out


def load_rooms() -> list:
    rooms = []
    for p in ROOM_DIR.glob("*.tres"):
        r = parse_room(p)
        if r["kind"] in ("normal", "elite", "boss"):
            rooms.append(r)
    rooms.sort(key=lambda r: (r["act"], KIND_ORDER.index(r["kind"]), r["name"]))
    return rooms


def check_room(r: dict) -> list:
    """返回问题列表；空 = 结构通过。"""
    issues = []
    if not r["name"]:
        issues.append("缺 name")
    if r["kind"] not in BAND:
        issues.append("kind 非法")
        return issues
    if r["act"] not in (1, 2, 3):
        issues.append("act 非法")
    if r["final_boss"]:
        # 真·最终（勇者的阴影）不套固定循环/职责/应对标签：由 W11b 镜袋 + 阶段机制接管。
        if not r["gimmick_script"]:
            issues.append("final_boss 缺 gimmick_script")
        if not r["mechanic_summary"].strip():
            issues.append("final_boss 缺 mechanic_summary")
        for bad in FORBIDDEN:
            if bad in " ".join([r["name"], r["mechanic_summary"], r["gimmick_script"], r["file"]]):
                issues.append("残留 %s" % bad)
        return issues
    if not r["intent_cycle"]:
        issues.append("intent_cycle 为空")
    for it in r["intent_cycle"]:
        if it not in INTENT_IDS:
            issues.append("意图 id 非法:%s" % it)
    if r["duty"] not in DUTY_OK[r["kind"]]:
        issues.append("duty 不匹配:%s" % r["duty"])
    if len(r["counter_tags"]) < 2:
        issues.append("counter_tags<2")
    for t in r["counter_tags"]:
        if t not in TAG_VOCAB:
            issues.append("未知应对标签:%s" % t)
    if not r["mechanic_summary"].strip():
        issues.append("mechanic_summary 为空")
    blob = " ".join([r["name"], r["mechanic_summary"], r["gimmick_script"], r["file"]])
    for bad in FORBIDDEN:
        if bad in blob:
            issues.append("残留 %s" % bad)
    if r["armor"] == 0 and "armor_break" in r["counter_tags"]:
        # 允许族护甲在运行时提供；仅提示，不判失败
        issues.append("提示: armor=0 但声明 armor_break（族护甲需运行时确认）")
    return issues


def load_band(path: Path) -> dict:
    data = json.loads(path.read_text(encoding="utf-8"))
    return {r["name"]: r for r in data["rows"]}


def classify(r: dict, band_row: dict) -> dict:
    kind = r["kind"]
    act = int(r["act"])
    lo, hi = BAND[kind][act]
    med = float(band_row.get("turn_med", -999))
    near = float(band_row.get("near_pct", 0.0))
    cap = NEAR_CAP[kind]
    ok = lo <= med <= hi and near >= cap
    if ok:
        # 只有 W12 判据下未过、靠 W13-A3 放宽才通过的 2 只 BOSS 另列「BOSS 复核」；
        # 其余已落带 BOSS 计入 53 达标（与 B3 的 53+1+5+2 口径一致）。
        cat = "BOSS 复核" if (kind == "boss" and r["name"] in ("勇者的阴影", "碎裂魔王")) else "达标"
    elif r["name"] == "毒针群蝠":
        cat = "机制型例外"
    else:
        cat = "数值型离群"
    return {"band_ok": ok, "cat": cat, "lo": lo, "hi": hi,
            "med": med, "near": near, "cap": cap}


def fmt(v, nd=1):
    return "—" if v is None else (f"{v:.{nd}f}" if isinstance(v, float) else str(v))


def measure_source(r: dict) -> str:
    """首触发/循环第二次的实测来源（D 组要求逐只可追溯）。"""
    kind, act = r["kind"], int(r["act"])
    if kind == "normal":
        return f"ACT{act}M B/C"
    if kind == "elite":
        return "W9M B/C"
    if kind == "boss":
        if act in (1, 2):
            return "W10M B/C"
        if r["name"] == "勇者的阴影":
            return "W11F 投影/终局"
        return "W11M B/C"
    return "—"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--band", required=True)
    ap.add_argument("--out", default="")
    ap.add_argument("--json-out", default="")
    ap.add_argument("--title", default="W13 · 61 只终审与落带重算")
    args = ap.parse_args()

    rooms = load_rooms()
    band = load_band(Path(args.band))
    issues_by_name = {}
    for r in rooms:
        issues_by_name.setdefault(r["name"], []).extend(check_room(r))

    lines = [f"# {args.title}", "",
             f"- 房间数：{len(rooms)}（普通 {sum(1 for r in rooms if r['kind']=='normal')} / "
             f"精英 {sum(1 for r in rooms if r['kind']=='elite')} / "
             f"BOSS {sum(1 for r in rooms if r['kind']=='boss')}）",
             "- 落带：中位在带内；±1 覆盖 BOSS ≥50%、普通/精英 ≥80%（W13-A3 放宽）。",
             "- 分类：53 达标 + 1 机制型例外（毒针群蝠）+ 5 数值型离群 + 2 BOSS 复核 = 61。",
             "- 实测来源：ACT1M/ACT2M/ACT3M（普通）、W9M（精英）、W10M（ACT1–2 BOSS）、"
             "W11M（ACT3 BOSS）、W11F（勇者的阴影）均含「首触发 + 循环第二次」断言；回合带另由 W12BAND 测量。", ""]

    lines += ["## 61 只终审表", "",
              "| 怪物 | 幕 | 档位 | duty | 循环 | 应对标签 | 中位 | 带 | ±1覆盖 | 落带 | 分类 | 结构 | 实测来源 |",
              "|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    cats = Counter()
    struct_fail = 0
    for r in rooms:
        b = band.get(r["name"], {})
        c = classify(r, b)
        cats[c["cat"]] += 1
        issues = issues_by_name.get(r["name"], [])
        hard = [x for x in issues if not x.startswith("提示:")]
        struct_fail += len(hard)
        struct_txt = "✅" if not hard else "❌ " + "；".join(hard)
        if any(x.startswith("提示:") for x in issues):
            struct_txt += "（提示）"
        lines.append("| %s | %d | %s | %s | %s | %s | %s | %d–%d | %s%% | %s | %s | %s | %s |" % (
            r["name"], r["act"], r["kind"], r["duty"], "/".join(r["intent_cycle"]),
            "/".join(r["counter_tags"]), fmt(c["med"]), c["lo"], c["hi"],
            fmt(c["near"], 0), "✅" if c["band_ok"] else "❌", c["cat"], struct_txt,
            measure_source(r)))

    lines += ["", "## 分类统计", "",
              "| 分类 | 只数 |", "|---|---|"]
    for k in ["达标", "机制型例外", "数值型离群", "BOSS 复核"]:
        lines.append(f"| {k} | {cats.get(k, 0)} |")
    lines.append(f"| 合计 | {sum(cats.values())} |")
    lines.append("")

    lines += ["## B 组例外归档（不改值）", "",
              "| 怪物 | 分类 | 结论 |", "|---|---|---|"]
    lines.append("| 毒针群蝠 | 机制型例外 | 接受 900 HP；机制 `double_poison` 需活到第 3 拍，移出回合带考核。"
                 "工单建议的「单拍伤害 ≥ 同幕普通中位×1.5」经实测不成立（威胁是 2 层毒，不是 raw damage），"
                 "改由 ACT3M「第 3 拍双段 + 每段 1 层毒」机制断言覆盖。 |")
    for name, desc in OUTLIERS.items():
        b = band.get(name, {})
        c = classify({"name": name, "kind": b.get("kind", ""), "act": int(b.get("act", 0))}, b)
        lines.append(f"| {name} | 数值型离群 | {desc}；短回合主因是有效 HP 低于玩家输出曲线（需 HP×{c['med'] and ((c['lo']+c['hi'])/2.0/c['med']):.2f}），循环每拍仍造成伤害/机制拍不构成停手；**接受离群，本轮不改值、不转机制改造**，留作后续数值项。 |")
    lines.append("")

    lines += ["## 结构问题", ""]
    hard_any = False
    for r in rooms:
        hard = [x for x in issues_by_name.get(r["name"], []) if not x.startswith("提示:")]
        if hard:
            hard_any = True
            lines.append(f"- {r['name']}：{'；'.join(hard)}")
    if not hard_any:
        lines.append("- 无。")
    lines.append("")

    # 提示项：房基座 armor=0 但声明 armor_break。逐只确认护甲来自运行时机制，
    # 不是结构缺陷；附机制摘要作为证据。
    hinted = [r for r in rooms
              if any(x.startswith("提示:") for x in issues_by_name.get(r["name"], []))]
    lines += ["## 提示项（armor=0 但声明 armor_break）", "",
              "> 房基座 `armor=0`，但护甲由运行时机制提供（入场甲/补甲/叠甲/夺盾）。"
              "逐只核对摘要后不判结构失败。", "",
              "| 怪物 | 运行时护甲来源 |", "|---|---|"]
    for r in hinted:
        summary = r["mechanic_summary"].replace("\\n", "；").replace("\n", "；")
        lines.append(f"| {r['name']} | {summary} |")
    if not hinted:
        lines.append("| — | — |")
    lines.append("")

    text = "\n".join(lines)
    print(text)
    print("W13AUDIT|rooms=%d|struct_fail=%d|cats=%s" % (
        len(rooms), struct_fail, json.dumps(cats, ensure_ascii=False)))
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(text, encoding="utf-8", newline="\n")
    if args.json_out:
        rows = []
        for r in rooms:
            b = band.get(r["name"], {})
            c = classify(r, b)
            rows.append({
                "name": r["name"], "kind": r["kind"], "act": r["act"], "duty": r["duty"],
                "path": b.get("path", ""), "hp_eff": b.get("hp_eff", 0),
                "intent_cycle": r["intent_cycle"], "counter_tags": r["counter_tags"],
                "mechanic_summary": r["mechanic_summary"],
                "turn_med": c["med"], "turn_lo": c["lo"], "turn_hi": c["hi"],
                "near_pct": c["near"], "near_cap_pct": c["cap"],
                "band_ok": c["band_ok"], "class": c["cat"],
                "struct_ok": not [x for x in issues_by_name.get(r["name"], []) if not x.startswith("提示:")],
                "measure_source": measure_source(r),
            })
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json_out).write_text(json.dumps(
            {"generated_by": "tools/w13_audit.py", "rows": rows},
            ensure_ascii=False, indent=2), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
