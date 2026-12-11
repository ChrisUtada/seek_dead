#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""2026-12-12 · 平档 ria 目标带重建：从 W12 测量数据生成带表 md 与 W12BAND 冻结数据。

用法：
  python tools/w12_band_flat_build.py \
      docs/baseline/w12_band_flat_2026-12-12/results.json \
      --final tests/data/w13_band_final.json \
      --out-md docs/baseline/w12_band_flat_2026-12-12.md

口径（本单 A3/C1）：
  · 带按「幕 × 类型」定，宽度 ≤3 回合；判定 = 中位在带内 且 ±1 覆盖达标
    （普通/精英 ≥80%，BOSS ≥50%）；
  · ria 平档（普通 2 / 精英 4 / BOSS 5 / 最终 6）已生效，不再按 duty 房位取 ria；
  · hp_eff 取测量日志的敌 HP 上限（= 房/族 HP × 幕/ria 倍率），契约侧再独立推导校验；
  · 已落带的「机制可见性」例外（毒针群蝠）保留登记；未落带必须登记原因。

只读测量数据；只写 md 与冻结 json，不改任何游戏数值。
"""
import argparse
import json
import statistics
from collections import Counter, defaultdict

BAND = {
    "normal": {1: (2, 4), 2: (3, 5), 3: (5, 8)},
    "elite": {1: (3, 6), 2: (9, 12), 3: (12, 15)},
    "boss": {1: (7, 10), 2: (14, 16), 3: (17, 20)},
}
CAP = {"normal": 80.0, "elite": 80.0, "boss": 50.0}
# 登记例外：未落带的机制型/数值型，以及「已落带但保留登记」的机制可见性例外。
EXC_CLASS = {
    "勇者的阴影": "机制型例外",
    "毒针群蝠": "机制型例外",
    "裂界游魂": "数值型离群",
    "碎裂魔王": "BOSS 复核",
}
# 毒针群蝠已落带但按 W16-B1 保留登记；其余例子必须真的未落带。
LANDED_OK = {"毒针群蝠"}


def stats(turns, kind, act):
    turns = sorted(int(t) for t in turns)
    lo, hi = BAND[kind][act]
    med = statistics.median(turns)
    near = 100.0 * sum(1 for t in turns if lo - 1 <= t <= hi + 1) / len(turns)
    ok = (lo <= med <= hi) and near >= CAP[kind]
    q = statistics.quantiles(turns, n=4) if len(turns) > 1 else [turns[0]] * 3
    return dict(n=len(turns), min=turns[0], q1=q[0], med=med, q3=q[2], max=turns[-1],
                near=round(near, 1), band_ok=ok, lo=lo, hi=hi)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results")
    ap.add_argument("--final", default="tests/data/w13_band_final.json")
    ap.add_argument("--out-md", default="")
    ap.add_argument("--seeds", default="2001–2010")
    args = ap.parse_args()

    with open(args.results, encoding="utf-8") as f:
        data = json.load(f)
    rows = data.get("rows", [])
    by = defaultdict(list)
    for r in rows:
        by[(r["monster"], int(r["act"]), r["kind"])].append(r)

    with open(args.final, encoding="utf-8") as f:
        frozen = json.load(f)
    frozen_rows = frozen.get("rows", [])
    base = {r["name"]: r for r in frozen_rows}
    assert len(base) == 61, "冻结表应有 61 只，实际 %d" % len(base)

    out_rows = []
    for (name, act, kind), rs in sorted(by.items(), key=lambda kv: (kv[0][1], kv[0][2], kv[0][0])):
        assert name in base, "测量表有未冻结怪物：%s" % name
        src = base[name]
        assert int(src["act"]) == act and src["kind"] == kind, "%s 幕/类型不一致" % name
        s = stats([r["turns"] for r in rs], kind, act)
        hp_eff = int(round(max(float(r["enemy_hp_max"]) for r in rs)))
        cls = EXC_CLASS.get(name, "达标")
        row = dict(src)
        row.update({
            "hp_eff": hp_eff,
            "turn_med": s["med"],
            "turn_lo": s["min"],
            "turn_hi": s["max"],
            "near_pct": s["near"],
            "near_cap_pct": CAP[kind],
            "band_ok": s["band_ok"],
            "class": cls,
            "measure_source": "W12-flat %s" % args.seeds,
        })
        out_rows.append((s, row))

    # 校验：未落带必须登记；已落带只允许机制可见性例外保留登记。
    bad = []
    for s, row in out_rows:
        name = row["name"]
        if not s["band_ok"]:
            if name not in EXC_CLASS or row["class"] == "达标":
                bad.append("未落带未登记：%s" % name)
        elif name in EXC_CLASS and row["class"] in ("机制型例外", "数值型离群") and name not in LANDED_OK:
            bad.append("已落带仍登记（过期）：%s" % name)
    if bad:
        raise SystemExit("\n".join(bad))

    classes = Counter(row["class"] for _s, row in out_rows)
    unlanded = [(s, row) for s, row in out_rows if not s["band_ok"]]
    print("rows=%d classes=%s unlanded=%d" % (len(out_rows), dict(classes), len(unlanded)))
    for s, row in unlanded:
        print("  UNLANDED %s act%d %s med=%.1f band=%d–%d near=%.0f%%"
              % (row["name"], row["act"], row["kind"], s["med"], s["lo"], s["hi"], s["near"]))

    if args.out_md:
        lines = ["# W12 平档 ria 目标带与逐怪读数（2026-12-12）", "",
                 "测量：`tools/w12_band_measure.gd --riarule=flat`，固定种子 %s，每怪 %d 场；"
                 "ria 平档（普通 2 / 精英 4 / BOSS 5 / 最终 6）。"
                 % (args.seeds, len(rows) // 61), "",
                 "判定：中位在带内 且 ±1 覆盖达标（普通/精英 ≥80%，BOSS ≥50%）；带宽度 ≤3 回合。", "",
                 "## 幕 × 类型 分布", "",
                 "| 幕 | 类型 | 带 | 局数 | 中位 | Q1 | Q3 | 最小 | 最大 | 落带 |",
                 "|---|---|---|---|---|---|---|---|---|---|"]
        groups = defaultdict(list)
        for s, row in out_rows:
            groups[(row["act"], row["kind"])].extend(int(t) for t in [s["med"]])
        group_turns = defaultdict(list)
        for (name, act, kind), rs in by.items():
            group_turns[(act, kind)].extend(int(r["turns"]) for r in rs)
        for k in sorted(group_turns):
            ts = sorted(group_turns[k])
            q = statistics.quantiles(ts, n=4)
            lo, hi = BAND[k[1]][k[0]]
            lines.append("| %d | %s | %d–%d | %d | %.2f | %.2f | %.2f | %d | %d | — |"
                         % (k[0], k[1], lo, hi, len(ts), statistics.median(ts), q[0], q[2], ts[0], ts[-1]))
        lines += ["", "## 逐怪读数", "",
                  "| 幕 | 类型 | 怪物 | 带 | 中位 | 最小 | 最大 | ±1 覆盖 | 落带 | 分类 | 注 |",
                  "|---|---|---|---|---|---|---|---|---|---|---|"]
        note = {"勇者的阴影": "W11b 镜袋机制接管，不套 intent_cycle",
                "毒针群蝠": "W16-B1 机制可见性例外（已落带，保留登记）",
                "裂界游魂": "W16-B2 已落倍率仍未落带，数值型离群",
                "碎裂魔王": "BOSS 复核（W13-A3 判据）"}
        for s, row in out_rows:
            mark = "是" if s["band_ok"] else "否"
            lines.append("| %d | %s | %s | %d–%d | %.1f | %d | %d | %.0f%% | %s | %s | %s |"
                         % (row["act"], row["kind"], row["name"], s["lo"], s["hi"], s["med"],
                            s["min"], s["max"], s["near"], mark, row["class"], note.get(row["name"], "")))
        lines += ["", "## 未覆盖清单（%d）" % len(unlanded), ""]
        for s, row in unlanded:
            lines.append("- %s（act%d %s）：中位 %.1f，带 %d–%d，±1 覆盖 %.0f%%。"
                         % (row["name"], row["act"], row["kind"], s["med"], s["lo"], s["hi"], s["near"]))
        lines += ["", "分类计数：%s。" % "，".join("%s %d" % (k, v) for k, v in sorted(classes.items())), ""]
        with open(args.out_md, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(lines))

    frozen["rows"] = [row for _s, row in out_rows]
    frozen["generated_by"] = "tools/w12_band_flat_build.py（2026-12-12 平档 ria 目标带）"
    with open(args.final, "w", encoding="utf-8", newline="\n") as f:
        json.dump(frozen, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print("wrote %s" % args.final)


if __name__ == "__main__":
    main()
