# 知序 Agent 接口

知序提供两种可由 Shortcuts、Siri、其他 App 或外部 AI 调用的入口：

- URL Scheme：`zhixu://`
- App Intents：Shortcuts / Siri 可直接发现

## URL Scheme

所有参数使用 URL 编码。动作会打开知序并执行；URL Scheme 不返回结构化结果。

### 笔记

```text
zhixu://note/create?title=标题&body=Markdown 正文
zhixu://note/append?id=<笔记 ID 或标题>&text=追加内容
zhixu://note/update?id=<笔记 ID 或标题>&title=新标题&body=新正文
zhixu://note/delete?id=<笔记 ID 或标题>
zhixu://note/open?id=<笔记 ID 或标题>
```

示例：

```text
zhixu://note/create?title=极限笔记&body=##%20定义%0A%0A...
```

### Agent

```text
zhixu://agent/run?command=把今天的课堂记录整理成极限专题笔记
```

会打开知序 Agent，并带入命令。

### 课程仓库

```text
zhixu://repo/refresh
```

刷新当前本地/iCloud/GitHub 课程。

### 手写笔记

```text
zhixu://handwritten/create
```

创建一条新的手写笔记，并在 iPad 右侧打开。

## App Intents

Shortcuts / Siri 可用：

- 创建知序笔记
- 追加知序笔记
- 搜索知序笔记
- 运行知序 Agent

App Intents 可以返回文字结果；创建、追加、搜索会在后台执行，运行 Agent 会打开知序。

## 批准模式

设置 → Agent 权限，或 Agent 面板内“批准方式”：

- 需要批准：修改、删除、批量创建前询问。
- 按规则自动批准：按固定安全规则自动批准；删除多条、批量创建超过 20 条等高风险操作仍会询问。
- 完全批准：所有操作直接执行。

URL Scheme 和 Agent 使用同一套批准策略。创建单条笔记不需要批准；“需要批准”模式下，Agent 一轮创建超过 5 条、URL 一分钟内创建超过 5 条会要求批准。App Intents 在需要批准但 App 不在前台时会返回“需要批准，请在知序中操作”。

批准记录写入：

```text
Application Support/LearningReader/Approvals/log.jsonl
```

## 能力边界

- 外部入口支持 AI 文本笔记与课程刷新；App 内 Agent 的学习资料能力见下方工具入口。
- 不执行 shell、不访问任意文件、不修改课程仓库。
- 修改、删除和批量创建受批准模式约束。
- Agent 后台运行是 best-effort；iOS 可能暂停任务。
- 复杂 Agent 任务仍建议在知序前台运行。

## 实现

- URL Scheme 路由：`Apps/iOS/UI/LearningReaderApp.swift`
- App Intents：`Apps/iOS/Study/ZhixuIntents.swift`
- AI 笔记存储：`Apps/iOS/Study/AgentNotes.swift`
- Agent Runtime：[AgentRunner](../Apps/iOS/Study/AgentRunner.swift)
- 工具定义、参数校验与上下文：[AgentContext](../Sources/AICore/AgentContext.swift)

## 学习资料工具

工具注册与执行入口：[AgentToolbox](../Apps/iOS/Study/AgentToolbox.swift)；资料工具实现：[AgentToolWorkspace](../Apps/iOS/Study/AgentToolWorkspace.swift)；参数定义在 [AgentContext](../Sources/AICore/AgentContext.swift)。Agent 可列出课程、分页列出/搜索文件、分页读取原文及个人课堂、批注、讲解、复习记录；返回 total 和 nextOffset，未缓存或读取失败明确报错。读取其他课程不切换当前页面，密钥与图片二进制不作为工具文本发送。

创建习题／闪卡保存为未核验本地草稿，不改课程文件、不自动安排复习；在 Agent 的“习题草稿”中查看并人工确认加入复习。创建内容由现有批准模式控制。单轮可提交多个工具：只读批量执行，写入按顺序执行并分别审批；单轮数量与单次运行上限以 [AgentLimits](../Sources/AICore/AgentContext.swift) 为准，从断点继续会重新计数。创建笔记／习题/闪卡使用任务与调用 ID 作为幂等键，并有内容级去重；追加笔记按任务与调用 ID 去重。恢复后按原调用重放不会重复；若模型改变调用顺序，追加仍可能重复。分页结果不代表整库总量。

Agent 笔记读取失败禁止覆盖；写盘成功后才发布新状态，失败通过错误提示保留用户输入。原生回归入口：[AgentReliabilityTests](../Apps/iOS/Tests/AgentReliabilityTests.swift)。

## 多步任务

工具详情默认折叠，展开查看参数与完整结果。模型收到结构化调用／结果对，参数定义与验证共用工具注册表；完整结果由任务记录保存，模型可使用 `read_tool_result` 分页重读。

上下文按模型容量、输出预留与保守字节预算组织，旧结果转为包含调用 ID、来源、分页及创建记录 ID 的检查点；检查点不是课程原文。用户目标不截断，超预算时明确停止。

同一任务及断点恢复保持 OpenCode 会话 ID，复用网络客户端。临时网络失败最多自动重试一次模型请求，不重放已完成的工具；授权和额度错误不自动重试。失败后使用“从断点继续”；应用重开可恢复最近任务，使用原服务配置。

任务原始结果保存在 Application Support/LearningReader/AgentRuns。完成、失败或取消的任务报告保存在 AgentRuns/Reports（[报告模型](../Apps/iOS/Study/AgentTaskReport.swift)、[历史界面](../Apps/iOS/Study/AgentHistoryView.swift)），Agent 页“历史”可查看步骤、来源、产物、停止原因与 token 用量。连接诊断可在错误卡片导出，仅含步骤、模型、输入字节数、token 用量、HTTP 状态、请求 ID 和耗时，不含 Key 或课程正文。Agent 的 token 用量进入任务诊断与摘要，不计入 AI 使用账本。测试入口：[AgentRuntimeTests](../Apps/iOS/Tests/AgentRuntimeTests.swift)、[AgentContextTests](../Tests/AICoreTests/AgentContextTests.swift)。界面及真实服务的端到端验收由用户操作。

## 动作输出与诊断

Agent 支持 Chat Completions 与 Responses 两种方式：前者启用 `response_format: {type: json_object}`，后者启用 `text.format: {type: json_object}`；普通问答不启用。接口类型可在 AI 服务配置中选择，保留服务商的基础地址。网关与模型是否开放该协议由服务端决定，不自动切换到其他协议。动作是单个 JSON 对象：调用使用 `calls` 数组，完成使用 `done` 与 `message`；单工具旧格式不再接受。教学规则约束生成内容，动作格式独立校验。协议入口：[AIRequest](../Sources/AICore/AIRequest.swift)、[AgentAction](../Sources/AICore/AgentAction.swift)。

HTTP 200 只表示接口响应成功，不代表 Agent 动作有效。连接诊断的 `api`、`endpointHost`、`stage`、`outputBytes` 与 `formatError` 区分传输完成和动作解码失败；格式错误时，可在错误卡片展开模型原文并单独分享。默认连接诊断不含原文。`-1005` 是连接丢失，`-1200` 是 TLS 建连失败，与动作格式错误分开处理。
