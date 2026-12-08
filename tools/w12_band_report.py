#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W12 阶段一 · 带宽测量汇总（读 results.json → Markdown 三张表 + 差值 + 建议）。

用法：
  python tools/w12_band_report.py docs/baseline/w12_band_2026-12-08/results.json \
      [--ruler-c docs/baseline/w12_band_c_2026-12-08/results.json] \
      [--out docs/_evidence/w12_band_2026-12-08/summary.md]

只读；不修改任何游戏数据。数值建议是「若按目标带中位折算」的机械推导，
必须经用户批准后才在阶段二落到 resources/rooms/*.tres。
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict

TARGET = {"normal": (3, 5), "elite": (6, 9), "boss": (10, 15)}
KIND_ORDER = ["normal", "elite", "boss"]


def med(xs):
    return statistics.median(xs) if xs else None


def pct(xs, p):
    if not xs:
        return None
    xs = sorted(xs)
    i = min(len(xs) - 1, max(0, int(round((len(xs) - 1) * p))))
    return xs[i]


def fmt(v, nd=1):
    if v is None:
        return "—"
    if isinstance(v, float):
        return f"{v:.{nd}f}"
    return str(v)


def is_win(row):
    return row["terminal"] in ("WON", "WON_PEACE")


def group(rows):
    g = defaultdict(list)
    for r in rows:
        g[(r["kind"], r["act"], r["monster"], r.get("path", ""), r.get("duty", ""))].append(r)
    return g


def dist_line(turns):
    c = Counter(turns)
    return " ".join(f"{k}×{c[k]}" for k in sorted(c))


def summarize(rows):
    out = []
    for (kind, act, name, path, duty), rs in group(rows).items():
        turns = [int(r["turns"]) for r in rs if is_win(r)]
        all_turns = [int(r["turns"]) for r in rs]
        dmg = [int(r["damage_taken"]) for r in rs]
        hpr = [float(r["hp_ratio"]) for r in rs]
        intents = Counter()
        for r in rs:
            for k, v in r.get("intent_hist", {}).items():
                intents[k] += int(v)
        phases = Counter()
        for r in rs:
            for k, v in r.get("phases", {}).items():
                if v:
                    phases[k] += 1
        out.append({
            "kind": kind, "act": act, "name": name, "path": path, "duty": duty,
            "n": len(rs), "wins": sum(1 for r in rs if is_win(r)),
            "turn_med": med(turns) if turns else med(all_turns),
            "turn_p10": pct(turns or all_turns, 0.1),
            "turn_p90": pct(turns or all_turns, 0.9),
            "turn_min": min(all_turns) if all_turns else None,
            "turn_max": max(all_turns) if all_turns else None,
            "dist": dist_line(all_turns),
            "dmg_med": med(dmg), "hpr_med": med(hpr),
            "hp_eff": med([int(r.get("enemy_hp_max", 0)) for r in rs]),
            "intents": dict(intents), "phases": dict(phases),
            "trait_done": sum(1 for r in rs if r.get("trait_done")),
        })
    return out


def table(summary, kind):
    rows = [s for s in summary if s["kind"] == kind]
    rows.sort(key=lambda s: (s["act"], s["name"]))
    lines = []
    lines.append("| 怪物 | 幕 | duty | 场次 | 有效 HP | 击杀回合 中位 [P10–P90] | 分布（回合×次数） | 承伤 中位 | 等效剩余 HP 中位 | 机制读数 |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|")
    for s in rows:
        mech = "/".join(f"{k}:{v}" for k, v in sorted(s["intents"].items()))
        if s["phases"]:
            mech += " · " + "/".join(f"{k}:{v}" for k, v in sorted(s["phases"].items()))
        if s["trait_done"]:
            mech += f" · trait完成:{s['trait_done']}/{s['n']}"
        lines.append(
            f"| {s['name']} | {s['act']} | {s['duty']} | {s['n']} | {fmt(s.get('hp_eff'))} | "
            f"{fmt(s['turn_med'])} [{fmt(s['turn_p10'])}–{fmt(s['turn_p90'])}] | {s['dist']} | "
            f"{fmt(s['dmg_med'])} | {fmt(s['hpr_med'], 2)} | {mech} |")
    return "\n".join(lines)


def gap_table(summary):
    lines = ["| 档位 | 目标带 | 在带内 | 过短（<下限） | 过长（>上限） | 说明 |", "|---|---|---|---|---|---|"]
    for kind in KIND_ORDER:
        lo, hi = TARGET[kind]
        rows = [s for s in summary if s["kind"] == kind]
        inside = [s for s in rows if s["turn_med"] is not None and lo <= s["turn_med"] <= hi]
        short = [s for s in rows if s["turn_med"] is not None and s["turn_med"] < lo]
        long_ = [s for s in rows if s["turn_med"] is not None and s["turn_med"] > hi]
        lines.append(
            f"| {kind} | {lo}–{hi} | {len(inside)}/{len(rows)} | {len(short)} | {len(long_)} | "
            f"过短：{'、'.join(s['name'] for s in short) or '无'}；过长：{'、'.join(s['name'] for s in long_) or '无'} |")
    return "\n".join(lines)


def suggestions(summary, over_loose):
    """机械推导基础 HP 调整量：base' = round5(base × 目标中位 / 实测中位)。不落盘。

    有效 HP（对局记录 enemy_hp_max）= 基础 HP × ante（幕台阶 × 房位爬升×护甲不影响 HP）。
    因此同比例折算回基础值即可；hp 字段为 0 的房展示族基准，落地时应写显式 hp
    （或专属行为族），不要改共享 archetype 波及同族其它怪。
    """
    lines = ["| 怪物 | 档位 | 实测中位 | 目标中位 | 有效 HP | 现 hp（来源） | 建议 hp 字段 | 理由 |",
             "|---|---|---|---|---|---|---|---|"]
    for s in summary:
        med_t = s["turn_med"]
        if med_t is None:
            continue
        lo, hi = TARGET[s["kind"]]
        mid = (lo + hi) / 2.0
        if lo <= med_t <= hi:
            continue
        base_hp, src = _read_hp_base(s["path"])
        if not base_hp:
            continue
        new_hp = max(1, int(round(base_hp * mid / float(med_t) / 5.0)) * 5)
        reason = "过短" if med_t < lo else "过长"
        lines.append(f"| {s['name']} | {s['kind']} | {fmt(med_t)} | {mid:g} | {fmt(s.get('hp_eff'))} | "
                     f"{base_hp}（{src}） | {new_hp} | {reason} |")
    if over_loose:
        lines.append("\n**尺子 C 过松（中位 < 2 回合）**：")
        for s in over_loose:
            lines.append(f"- {s['name']}（{s['kind']}）：{fmt(s['turn_med'])} 回合")
    return "\n".join(lines)


def _read_tres_field(path, field):
    """读 .tres 的标量字段；找不到返回 None。"""
    src = path[len("res://"):] if path.startswith("res://") else path
    try:
        with open(src, encoding="utf-8") as f:
            for line in f:
                if line.startswith(field + " = "):
                    return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return None


def _archetype_path(path):
    """解析 RoomData 的 archetype ExtResource 指向的真实 .tres 路径。"""
    src = path[len("res://"):] if path.startswith("res://") else path
    ext = {}
    arch_id = None
    try:
        with open(src, encoding="utf-8") as f:
            for line in f:
                if line.startswith("[ext_resource"):
                    parts = {}
                    for tok in line.split():
                        if "=" in tok:
                            k, v = tok.split("=", 1)
                            parts[k] = v.strip('[]').strip('"')
                    if "id" in parts and "path" in parts:
                        ext[parts["id"]] = parts["path"]
                elif line.startswith("archetype = ExtResource("):
                    arch_id = line.split('"')[1]
    except OSError:
        return None
    return ext.get(arch_id)


def _read_hp_base(path):
    """RoomData.hp；为 0 时回溯 archetype 的 hp_base。返回 (基础值, 来源)。"""
    raw = _read_tres_field(path, "hp")
    try:
        hp = int(raw) if raw is not None else None
    except ValueError:
        hp = None
    if hp:
        return hp, "房"
    arch_path = _archetype_path(path)
    if arch_path:
        rawb = _read_tres_field(arch_path, "hp_base")
        try:
            b = int(rawb) if rawb is not None else None
        except ValueError:
            b = None
        if b:
            return b, "族"
    return hp, "—"


def _read_atk_base(path):
    """RoomData.atk；为 0 时回溯 archetype 的 atk_base。返回 (值, 来源)。"""
    raw = _read_tres_field(path, "atk")
    try:
        atk = int(raw) if raw is not None else None
    except ValueError:
        atk = None
    if atk:
        return atk, "房"
    arch_path = _archetype_path(path)
    if arch_path:
        rawb = _read_tres_field(arch_path, "atk_base")
        try:
            b = int(rawb) if rawb is not None else None
        except ValueError:
            b = None
        if b:
            return b, "族"
    return atk, "—"


def atk_suggestions(summary):
    """ATK 只按「同档在带成员的承伤/回合」做相对校准，偏离 ±30% 才给建议。

    承伤来自 god HP 夹具（bot 的自动喝药分支永不触发），是「未治疗承伤」压力读数，
    不等于真人存活结果；数值建议须阶段二单独批准。
    """
    by_kind = defaultdict(list)
    for s in summary:
        lo, hi = TARGET[s["kind"]]
        if s["turn_med"] is not None and lo <= s["turn_med"] <= hi and s["dmg_med"] is not None:
            by_kind[s["kind"]].append(float(s["dmg_med"]) / float(s["turn_med"]))
    lines = ["| 怪物 | 档位 | 承伤/回合 | 同档在带参照 | 现 ATK（来源） | 建议 ATK | 理由 |",
             "|---|---|---|---|---|---|---|"]
    for s in summary:
        if s["turn_med"] is None or s["dmg_med"] is None or s["turn_med"] <= 0:
            continue
        ref = med(by_kind.get(s["kind"], []))
        if ref is None:
            continue
        dpt = float(s["dmg_med"]) / float(s["turn_med"])
        if dpt <= 0:
            continue   # 零承伤房（纯干扰型）不参与压力校准
        if 0.7 * ref <= dpt <= 1.3 * ref:
            continue
        atk, src = _read_atk_base(s["path"])
        if not atk:
            continue
        new_atk = max(1, int(round(atk * ref / dpt)))
        if new_atk == atk:
            continue
        direction = "降" if dpt > ref else "升"
        lines.append(f"| {s['name']} | {s['kind']} | {dpt:.1f} | {ref:.1f} | {atk}（{src}） | "
                     f"{new_atk} | 压力偏{direction}（{dpt:.1f} vs {ref:.1f}） |")
    if len(lines) == 2:
        lines.append("| — | — | — | — | — | — | 无偏离 ±30% 的项 |")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("--ruler-c", default="")
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    with open(args.results, encoding="utf-8") as f:
        data = json.load(f)
    rows = data["rows"]
    summary = summarize(rows)
    parts = ["# W12 阶段一 · 尺子 B 带宽测量汇总", "",
             f"- 原始行：{len(rows)}；怪物数：{len(summary)}；种子集：{data.get('seeds')}",
             "- 口径：god HP 仅防中断；承伤按真实值；等效剩余 HP = 1 − 承伤/100（100 基础 HP）。", ""]
    for kind, title in [("normal", "普通怪"), ("elite", "精英"), ("boss", "BOSS")]:
        parts += [f"## {title}", "", table(summary, kind), ""]
    parts += ["## 与目标带的差值", "", gap_table(summary), ""]
    over_loose = []
    if args.ruler_c:
        with open(args.ruler_c, encoding="utf-8") as f:
            cdata = json.load(f)
        csum = summarize(cdata["rows"])
        # 尺子 C 是 ACT3 满构筑；只有 ACT3 内容需要「上限不松」判定。
        # ACT1/ACT2 不在该尺子的适用面内（满构筑打早幕必然秒杀），不计入过松清单。
        over_loose = [s for s in csum
                      if s["act"] == 3 and s["turn_med"] is not None and s["turn_med"] < 2]
        parts += ["## 尺子 C 上限校验（一次性）", "",
                  "口径：满构筑近似（2 签名武器 + 2 技能 + 3 护符 + 4 消耗品），只判 ACT3。",
                  "", "| 怪物 | 档位 | 幕 | 中位回合 | 过松(<2) |", "|---|---|---|---|---|"]
        for s in sorted(csum, key=lambda x: (KIND_ORDER.index(x["kind"]), x["act"], x["name"])):
            flag = "是" if s in over_loose else ""
            parts.append(f"| {s['name']} | {s['kind']} | {s['act']} | {fmt(s['turn_med'])} | {flag} |")
        parts.append("")
    parts += ["## 建议（阶段二待批，未执行）", "", "### HP（按目标带中位折算）", "", suggestions(summary, over_loose), ""]
    parts += ["### ATK（按同档在带成员的承伤/回合相对校准）", "", atk_suggestions(summary), ""]
    text = "\n".join(parts)
    print(text)
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)


if __name__ == "__main__":
    main()
