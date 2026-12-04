# 知序 Agent 接口

Mac 课程 Agent 的使用见[桌面工作区](使用指南.md#桌面工作区)，可用操作在[桌面工具注册表](../Apps/macOS/DesktopAgentTools.swift)定义。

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
- 开始今日复习
- 问知序（只提问，不执行工具，直接返回回答）
- 整理今日课堂（打开知序并开始 AI 整理）

App Intents 可以返回文字结果；创建、追加、搜索、问知序在后台执行，运行 Agent、开始今日复习、整理今日课堂会打开知序。帮助与统一助手说明见 [AI 学习助手](AI学习助手.md#统一助手与模式切换)。

出题自动化见[定时任务与快捷指令](学习首页与导航.md#定时任务与快捷指令)。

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
- 不执行 shell、不访问任意文件；课程文件创建只写已添加课程的练习分组，经批准执行，不覆盖不同内容。
- 修改、删除和批量创建受批准模式约束。
- 后台执行及通知入口见 [AssistantBackgroundTasks](../Apps/iOS/Study/AssistantBackgroundTasks.swift)。系统可暂停任务，回到对应会话可从断点继续。
- 复杂 Agent 任务仍建议在知序前台运行。

## 实现

- URL Scheme 路由：`Apps/iOS/UI/LearningReaderApp.swift`
- App Intents：`Apps/iOS/Study/ZhixuIntents.swift`
- AI 笔记存储：`Apps/iOS/Study/AgentNotes.swift`
- Agent Runtime：[AgentRunner](../Apps/iOS/Study/AgentRunner.swift)
- 工具定义、参数校验与上下文：[AgentContext](../Sources/AICore/AgentContext.swift)

## 学习资料工具

工具注册与执行入口：[AgentToolbox](../Apps/iOS/Study/AgentToolbox.swift)；资料工具实现：[AgentToolWorkspace](../Apps/iOS/Study/AgentToolWorkspace.swift)；参数定义在 [AgentContext](../Sources/AICore/AgentContext.swift)。Agent 可列出课程、分页列出/搜索文件、分页读取原文及个人课堂、批注、讲解、复习记录；返回 total 和 nextOffset，未缓存或读取失败明确报错。读取其他课程不切换当前页面，密钥与图片二进制不作为工具文本发送。

`create_content` 创建笔记、练习、闪卡与[英语试卷](英语试卷出卷要求.md)。请求与旧调用恢复见 [AgentContentRequest](../Sources/AICore/AgentContentRequest.swift)，本地保存与批准见 [AgentToolWorkspace](../Apps/iOS/Study/AgentToolWorkspace.swift)。个人练习、闪卡从「习题草稿」确认加入复习。批次和恢复规则由 [AgentLimits 与 AgentContext](../Sources/AICore/AgentContext.swift) 定义。

Agent 笔记读取失败禁止覆盖；写盘成功后才发布新状态，失败通过错误提示保留用户输入。原生回归入口：[AgentReliabilityTests](../Apps/iOS/Tests/AgentReliabilityTests.swift)。

「作答自评」通过 `list_user_data` 的 `question_assessments` 类型查询，可按复盘正文搜索，并通过 `read_user_data` 复核用户自述和结构化评分。条件与结果见 [资料工作区](../Apps/iOS/Study/AgentToolWorkspace.swift)。

## 多步任务

工具详情默认折叠，展开查看参数与完整结果。模型收到结构化调用／结果对，参数定义与验证共用工具注册表；完整结果由任务记录保存，模型可使用 `read_tool_result` 分页重读。

上下文按模型容量、输出预留与保守字节预算组织，旧结果转为包含调用 ID、来源、分页及创建记录 ID 的检查点；检查点不是课程原文。用户目标不截断，超预算时明确停止。

同一任务及断点恢复保持 OpenCode 会话 ID，并沿用原服务配置和已完成的工具记录。联网续做及任务中心入口见[后台任务](AI学习助手.md#后台任务)。

任务原始结果保存在 Application Support/LearningReader/AgentRuns。完成、失败或取消的任务报告保存在 AgentRuns/Reports（[报告模型](../Apps/iOS/Study/AgentTaskReport.swift)、[历史界面](../Apps/iOS/Study/AgentHistoryView.swift)），Agent 页“历史”可查看步骤、来源、产物、停止原因与 token 用量。连接诊断可在错误卡片导出，仅含步骤、模型、输入字节数、token 用量、HTTP 状态、请求 ID 和耗时，不含 Key 或课程正文。Agent 的 token 用量进入任务诊断与摘要，不计入 AI 使用账本。测试入口：[AgentRuntimeTests](../Apps/iOS/Tests/AgentRuntimeTests.swift)、[AgentContextTests](../Tests/AICoreTests/AgentContextTests.swift)。界面及真实服务的端到端验收由用户操作。

## 动作输出与诊断

Agent 支持 Chat Completions 与 Responses 两种方式：前者启用 `response_format: {type: json_object}`，后者启用 `text.format: {type: json_object}`；普通问答不启用。接口类型可在 AI 服务配置中选择，保留服务商的基础地址。网关与模型是否开放该协议由服务端决定，不自动切换到其他协议。动作是单个 JSON 对象：调用使用 `calls` 数组，完成使用 `done` 与 `message`；单工具旧格式不再接受。教学规则约束生成内容，动作格式独立校验。协议入口：[AIRequest](../Sources/AICore/AIRequest.swift)、[AgentAction](../Sources/AICore/AgentAction.swift)。

HTTP 200 只表示接口响应成功，不代表 Agent 动作有效。连接诊断的 `api`、`endpointHost`、`stage`、`outputBytes` 与 `formatError` 区分传输完成和动作解码失败；格式错误时，可在错误卡片展开模型原文并单独分享。默认连接诊断不含原文。`-1005` 是连接丢失，`-1200` 是 TLS 建连失败，与动作格式错误分开处理。

## 课程文件与暂存产物

课程文件入口：[本地工作区集成](../Apps/iOS/Study/ReaderCourseWorkspace.swift)、[持久化与课程合并](../Sources/LearningCore/CourseWorkspace.swift)、[路径约束](../Sources/LearningCore/CourseFileWriter.swift)。工具协议以 [AgentToolDefinition](../Sources/AICore/AgentContext.swift) 为准；`courseID` 与 `targetPath` 指定既有课程练习分组中的新路径。iOS 工具只保存本地文件，不调用 GitHub；成功以 `savedLocally` 表示，远端提交只由用户从[本地文件界面](../Apps/iOS/Study/CourseLocalFilesView.swift)发起。

暂存入口：[AgentStagingStore](../Sources/AICore/AgentStagingStore.swift)。`stage_output` 支持直接暂存或从本任务旧调用恢复正文。创建失败后用 `create_content` 提交暂存 `artifactID` 和修正后的目标。暂存内容也可从「本地文件与提交」查看。

批准窗口复用 Markdown 与公式阅读组件，正文在屏幕安全区域内滚动，决定按钮保持可见；取消等待会关闭对应窗口。Agent 禁止下滑手势关闭，使用顶部“完成”退出；输入栏的键盘按钮收起键盘，发送时自动结束输入。

回归入口：[课程文件测试](../Tests/LearningCoreTests/CourseFileWriterTests.swift)、[暂存测试](../Tests/AICoreTests/AgentStagingTests.swift)、[暂存保存集成测试](../Apps/iOS/Tests/AgentPublicationTests.swift)、[离线工作区集成测试](../Apps/iOS/Tests/CourseWorkspaceIntegrationTests.swift)、[批准生命周期测试](../Apps/iOS/Tests/ApprovalDecisionTests.swift)。长篇五题预览、窄屏／横屏／大字号按钮可达性与键盘操作由用户本人手动验收。

## 对话管理

Agent 顶部菜单支持新建会话与管理会话；会话列表可切换、重命名、归档、恢复和删除。草稿、历史上下文与断点按会话隔离，同一时间运行一个任务；切换会话不停止原任务。任务历史保留各轮的步骤、来源与产物。删除会话会停止其任务并清除对应记录及断点，保留课程文件、AI 笔记和暂存产物。

- [会话元数据与运行实例](../Apps/iOS/Study/AgentConversationStore.swift)
- [会话管理界面](../Apps/iOS/Study/AgentConversationsView.swift)
- [跨轮上下文与只读历史工具](../Apps/iOS/Study/AgentRunner.swift)、[上下文预算](../Sources/AICore/AgentContext.swift)
- [隔离、恢复与删除回归](../Apps/iOS/Tests/AgentConversationTests.swift)

需要批准的 Agent 操作从原会话处理。待批准状态由 [ApprovalCenter](../Apps/iOS/Study/ApprovalCenter.swift) 发布，返回会话即可查看。

[动作解析](../Sources/AICore/AgentAction.swift)和[断点恢复](../Sources/AICore/AgentContext.swift)保留异常调用的参数。模型可用 `repairID` 修复工具名和缺失的参数，从原正文继续。原生回归见 [AgentRuntimeTests](../Apps/iOS/Tests/AgentRuntimeTests.swift)。
