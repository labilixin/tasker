# Tasker 命令行接口

AI 工具和其他本机程序可通过 `tasker-cli` 查询任务和活动、创建任务、更新任务状态。原来从 Obsidian 取数的 Skill 可以用查询命令继续生成报告。

## 调用方式

命令随应用打包在 `Tasker.app/Contents/MacOS/tasker-cli`。调用方使用实际安装路径。桌面应用和写入命令都能初始化数据库。桌面应用退出后，CLI 仍可独立使用。运行中的桌面应用会在下次打开任务面板时刷新数据。运行 `tasker-cli --help` 可查看命令用法。

```sh
TASKER_CLI="/Applications/Tasker.app/Contents/MacOS/tasker-cli"

"$TASKER_CLI" categories list
"$TASKER_CLI" tasks list --status open

"$TASKER_CLI" activity list \
  --from 2026-11-09T00:00:00+08:00 \
  --to   2026-11-16T00:00:00+08:00

"$TASKER_CLI" tasks get 11111111-1111-4111-8111-111111111111 --include-notes

"$TASKER_CLI" tasks create --title '核对上线前检查项' \
  --notes '核对回滚步骤' --due-at 2026-11-16T18:00:00+08:00

# 将示例 UUID 换成创建命令返回的 data.id。
"$TASKER_CLI" tasks update-status 11111111-1111-4111-8111-111111111111 --status completed
"$TASKER_CLI" tasks update-status 11111111-1111-4111-8111-111111111111 --status open
"$TASKER_CLI" tasks update-status 11111111-1111-4111-8111-111111111111 --progress 75
```

| 命令 | 参数与结果 |
| --- | --- |
| `categories list` | 返回当前自建分类的 ID 和名称，按名称、ID 排序。 |
| `tasks list` | 返回当前任务，按全局优先级排序。可用 `--status all\|open\|completed` 过滤，默认 `all`。可用 `--category <UUID\|uncategorized>` 过滤，省略时包含所有分类。 |
| `tasks get <UUID>` | 返回指定任务的当前详情。仅在传入 `--include-notes` 时包含备注。 |
| `tasks create` | 必填 `--title <标题>`，可选 `--notes <备注>`、`--due-at <时间>`、`--category <UUID\|uncategorized>`。默认未分类，新任务进度为 0%。返回新任务，`data.id` 可用于后续调用。 |
| `tasks update-status <UUID>` | 传入 `--status completed` 设为 100%，传入 `--status open` 将已完成任务恢复到 0%，进行中的任务保留原有进度。也可单独传入 `--progress <0–100 的整数>`。返回更新后的任务，重复设置相同状态或进度时只返回当前任务。 |
| `activity list` | 必填 `--from <时间>` 和 `--to <时间>`，可用 `--category <UUID\|uncategorized>` 按事件发生时的分类过滤。结果按发生时间、事件 ID 升序。 |

查询命令使用独立的 SQLite 只读连接，读取已提交的数据。任务查询独立于桌面应用当前选中的分类和「显示已完成」开关。写入命令与桌面应用共用 SQLite 数据库，任务变更和活动记录在同一事务中提交。重复设置相同进度时不产生新的活动。 [SQLite 只读连接](https://sqlite.org/c3ref/open.html) · [SQLite 事务隔离](https://sqlite.org/isolation.html)

## JSON 格式

任务、分类和活动命令成功时退出码为 `0`，标准输出为一个 UTF-8 JSON 对象。顶层包含整数 `schema_version`（当前为 `1`）和 `data`。列表命令的 `data` 为数组，无匹配项时为空数组。详情、创建和状态更新命令的 `data` 为单个任务对象。调用方可忽略新增字段，遇到不支持的版本时提示更新。

| 记录 | 字段 |
| --- | --- |
| 分类 | `id`、`name`。 |
| 任务 | `id`、`title`、`category_id`、`category_name`、`due_at`、`progress`、`position`。未分类和无截止时间分别用 `null` 表示。`notes` 仅在详情显式请求时出现。 |
| 活动 | `id`、`task_id`、`occurred_at`、`kind`、`title`、`category_id`、`category_name`。进度事件额外提供 `progress_before` 和 `progress_after`。详情更新事件额外提供 `changed_fields`，取值来自 `title`、`due_at`、`notes`、`category_id`。 |

活动中的标题和分类是事件发生时保存的值。详情更新记录改动的字段名，备注内容可通过任务详情读取当前版本。任务被删除后，其活动也随之删除。

例如，下方数据表示一项任务从 75% 推进到 100%，完成于北京时间 11 月 12 日 18:30。

```json
{
  "schema_version": 1,
  "data": [
    {
      "id": 42,
      "task_id": "11111111-1111-4111-8111-111111111111",
      "occurred_at": "2026-11-12T10:30:00.000Z",
      "kind": "progress_changed",
      "title": "核对上线前检查项",
      "category_id": "22222222-2222-4222-8222-222222222222",
      "category_name": "工作",
      "progress_before": 75,
      "progress_after": 100
    }
  ]
}
```

时间参数要求 RFC 3339 时间戳，含 `Z` 或明确的 UTC 偏移量。活动查询包含起始时间，排除结束时间。起始时间须早于结束时间。任务截止时间按整秒保存。JSON 时间统一用 UTC 表示。 [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339)

| 退出码 | 含义 |
| --- | --- |
| `2` | 命令或参数无效，例如标题为空、进度超出范围、时间格式或时间段无效。 |
| `3` | 指定的任务或分类不存在。 |
| `4` | 数据库尚未初始化、无法访问、版本不受支持，或读写失败。 |

失败时标准输出为空，诊断信息写入标准错误。调用方可依据退出码处理结果。

## 日报、周报与季度绩效

1. 按报告所在时区计算时间范围。日报使用当天到次日零点，周报使用周一到下周一零点，季度绩效使用本季度第一天到下季度第一天零点。
2. 调用 `activity list`，按 `task_id` 归并。同一个任务多次调整进度，在报告中合并成一条。整理某个分类的报告时，先按活动中的分类找到相关任务，再查看这些任务的全部期内事件，以覆盖中途换分类的情况。
3. 用 `progress_before < 100` 且 `progress_after == 100` 判断完成。若任务在期内完成后又重新打开，保留这个变化，根据最后一次期内进度事件的 `progress_after` 归类。用期内进度事件描述推进，按需补充当前任务详情或备注。
4. 生成报告时以期内活动为依据。当前进度与备注反映查询时的状态，引用时注明。任务百分比可以说明进展，交付效果或业务指标应以备注或其他已有证据为准。

## 接入范围

用户可以在本机调用命令或在 AI 工具中配置命令。命令使用当前 macOS 用户权限读写数据库。标题、分类和按需读取的备注会交给调用方，后续是否传给模型服务由调用方的运行方式决定。Tasker 本身保持离线。

面向只支持 MCP 的 AI 客户端，可在后续增加本机 `stdio` MCP 适配器，将这些查询映射为只读工具。如果未来需要由另一台机器或在线服务主动查询，可复用同一查询层和 JSON 格式，另行定义授权和远程传输。 [MCP 工具规范](https://modelcontextprotocol.io/specification/2025-11-25/server/tools) · [MCP stdio 传输](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)
