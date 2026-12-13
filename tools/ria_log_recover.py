#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从 w12_band_measure 的 stdout 日志恢复中档 ria 测量行。

背景：2026-12-13 分节点测量时，PowerShell 把 `--out=("..." + $dir)` 拆成了
`--out=` 与独立参数，OUT 变成空串，results.json 未落盘；每场仍有 `W12BAND|`
行，字段足够还原 act/kind/ria/turns/terminal/dmg/hp/monster/seed。

用法：
  python tools/ria_log_recover.py --log .tmp_ria_n1.txt --node 1 --out docs/.../n1.json
  python tools/ria_log_recover.py --assemble docs/.../n1.json ... --out docs/.../node_measured.json

assemble 只保留与节点表匹配的行：
  普通 = n1/n2/n3/n6；精英 = n4（节点 7 与 4 同 ria）；Boss = n9 非最终；最终 = n9 的最终 Boss。
"""
import argparse
import json
import re
from pathlib import Path

LINE = re.compile(
    r"^W12BAND\|(?P<monster>[^|]*)\|(?P<kind>[^|]+)\|act(?P<act>\d+)\|"
    r"(?P<ruler>[^|]*)\|seed(?P<seed>\d+)\|ria=(?P<ria>\d+)\|turns=(?P<turns>\d+)\|"
    r"(?P<terminal>[^|]+)\|dmg=(?P<dmg>-?\d+)\|hp=(?P<hp>[-0-9.]+)\|"
)

# 与 scripts/battle/duel_controller.gd 的 NODE_RIA_TABLE 对应（仅普通/精英/幕底）。
NODE_RIA_TABLE = {
    1: {1: 2, 2: 2, 3: 3, 4: 4, 5: -1, 6: 4, 7: 4, 8: -1, 9: 5},
    2: {1: 3, 2: 3, 3: 4, 4: 5, 5: -1, 6: 5, 7: 5, 8: -1, 9: 6},
    3: {1: 4, 2: 4, 3: 5, 4: 6, 5: -1, 6: 6, 7: 6, 8: -1, 9: 7},
}
FINAL_BOSS = "勇者的阴影"


def read_log(path):
    rows = []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for raw in f:
            m = LINE.match(raw.strip())
            if not m:
                continue
            rows.append({
                "monster": m.group("monster"),
                "kind": m.group("kind"),
                "act": int(m.group("act")),
                "ruler": m.group("ruler"),
                "seed": int(m.group("seed")),
                "ria": int(m.group("ria")),
                "turns": int(m.group("turns")),
                "terminal": m.group("terminal"),
                "damage_taken": int(m.group("dmg")),
                "hp_ratio": float(m.group("hp")),
            })
    return rows


def write(path, rows, extra):
    meta = {"generated_by": "tools/ria_log_recover.py", "rows": rows}
    meta.update(extra)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    Path(path).write_text(json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8")
    print("WROTE|%s|rows=%d" % (path, len(rows)))


def assemble(inputs):
    """inputs: [(node_no, rows)]，按节点角色过滤出可用于中位数的行。"""
    keep = []
    for node_no, rows in inputs:
        for r in rows:
            kind = r["kind"]
            is_final = r["monster"] == FINAL_BOSS or r["ria"] == 8
            if is_final:
                # 最终 Boss 每趟 RIA 都是 8，只从 n9 收一次，避免重复。
                if node_no == 9:
                    keep.append(r)
                continue
            if node_no in (1, 2, 3, 6) and kind == "normal":
                keep.append(r)
            elif node_no == 4 and kind == "elite":
                if r["ria"] == NODE_RIA_TABLE[int(r["act"])][4]:
                    keep.append(r)
            elif node_no == 9 and kind == "boss":
                if r["ria"] == NODE_RIA_TABLE[int(r["act"])][9]:
                    keep.append(r)
    return keep


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", action="append", default=[])
    ap.add_argument("--node", type=int, default=0)
    ap.add_argument("--out", required=True)
    ap.add_argument("--assemble", nargs="*", default=None)
    args = ap.parse_args()

    if args.assemble is not None:
        # 约定文件名 n{k}.json / final.json，从文件名取节点号。
        pairs = []
        for f in args.assemble:
            data = json.loads(Path(f).read_text(encoding="utf-8"))
            stem = Path(f).stem
            node_no = 0 if stem == "final" else int(stem.lstrip("n"))
            pairs.append((node_no, data["rows"]))
        rows = assemble(pairs)
        write(args.out, rows, {"source": "assemble", "inputs": args.assemble})
        return

    rows = []
    for log in args.log:
        rows.extend(read_log(log))
    write(args.out, rows, {"source": "stdout-log", "logs": args.log, "node": args.node})


if __name__ == "__main__":
    main()
