extends RefCounted

# I2 候选冻结表基线文件头（2026-12-03 重导出）。
# 导出器 scripts/dev/candidate_table_export.gd 只产出「标题 + 两行说明 + 表体」；
# 本文件用带导出元信息（HEAD / 命令 / 样例集 / 差异摘要）的头部替换其固定头部，
# 表体逐字节不动。导出工具与 I7 零差异校验共用本文件，保证两边拼出的全文一致。

const TEXT := """# I2 正式候选冻结表（基线 2026-11-30 · 重导出 2026-12-03）

> 导出 HEAD：`529a1661`（重导出时的仓库 HEAD）
> 导出命令：`<godot> --headless --fixed-fps 60 --path . res://tests/tools/candidate_table_tool.tscn`
> 样例集：固定样例构筑「火焰剑 + 铁剑」，ACT1，HP100；不使用随机种子，导出为确定性函数（相同 HEAD/数据逐字节可复现）。
> 相对旧基线（`docs/I2_正式候选冻结表_2026-11-30_历史基线.md`）：-26 行 / +28 行。主要差异：解冻 `cinder_cleaver` / `frozen_spear`，归档 `armor_pierce_crossbow` / `dawn_staff`；`executioner_axe` / `plague_reaper` 降为 common，`glacier_greatsword` / `inferno_axe` 降为 rare；符号强化/改造段随 `flame_mark` 等火印替换增删。"""


static func compose(body: String) -> String:
	# 导出器 body 以 `# 标题` 起头；丢弃其固定头部，从第一个二级标题处接表体。
	var sec := body.find("## ")
	if sec < 0:
		return TEXT + "\n\n" + body
	return TEXT + "\n\n" + body.substr(sec)
