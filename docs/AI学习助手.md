# 讲一讲

「讲一讲」由 iOS 提供，共享协议与提示词位于 [AICore](../Sources/AICore)。

## 调试模式

设置 → AI 服务 → 「AI 任务调试模式」开启后，每个 AI 请求都会在本机记录模型、系统提示词、输入、思考过程、输出、耗时、token 用量与错误；在任务列表长按任务或任务详情点「查看调试日志」可以逐条展开、复制或清除。记录只保存在 `Application Support/LearningReader/AI/Debug`，最多每个任务 24 条。实现见 [AITaskDebugStore](../Sources/AICore/AITaskDebug.swift) 与 [AITaskDebugView](../Apps/iOS/AI/AITaskDebugView.swift)。

## 统一助手与模式切换

iPhone 与 iPad 从同一入口打开统一助手页，顶部在「问 AI / Agent / 任务」间切换，切换保留各自会话与运行状态；从阅读页「讲一讲」生成的对话也使用同一套回答页。入口见 [AssistantPanel](../Apps/iOS/UI/AssistantPanel.swift) 与 [AssistantQuickLauncher](../Apps/iOS/UI/AssistantTaskList.swift)。

- 问 AI 的回答菜单提供「交给 Agent」：把问题与回答摘要整理成指令，填入 Agent 输入框并切到 Agent，应用见 [AssistantHandoff](../Sources/AICore/AssistantHandoff.swift)。「讲一讲」的回答同样可交给 Agent。
- Agent 输入框上方可切换「任务 / 提问」。任务照常执行工具；提问只带当前 Agent 会话上下文回答，不输出 JSON、不执行工具，并可「交给 Agent 执行」。实现见 [AgentQuickAsk](../Apps/iOS/Study/AgentQuickAsk.swift) 与 [AgentConversationPanel](../Apps/iOS/Study/AgentNotes.swift)。

## 配置与使用

OpenCode Go 在“设置 → AI 服务 → 添加 OpenCode Go”中配置：只填写 API Key，读取模型目录后选择模型；协议、基础地址、上下文、输出上限、图片能力和价格自动带出。请求会带 `x-opencode-session`，支持 `https://opencode.ai/zen/go/v1` 与 `https://opencode.ai/inference/go/openai/v1`。服务列表中的“OpenCode Go 剩余额度”显示 5 小时/本周/本月的剩余百分比与重置时间；其他服务不显示额度，也不显示本机消费金额。实现见 [OpenCode](../Sources/AICore/OpenCode.swift)、[用量账本](../Sources/AICore/AIUsage.swift) 与 [OpenCode 界面](../Apps/iOS/AI/OpenCodeProfileEditor.swift)。

首页助手卡、阅读页工具栏和悬浮助手打开同一个全屏助手页：左上固定排列问 AI / Agent / 任务三个切换，右上只有一个关闭图标，切换时切换按钮与关闭按钮位置不变；底部没有标签栏，避免遮挡输入框。阅读页的「本页」工具仍是独立抽屉，不与 AI 混在一起。打开“设置 → AI 服务与提示词”，添加服务，填写接口类型、HTTPS 基础地址、API Key 和模型 ID。自定义服务须兼容所选协议；地址可包含网关前缀和 API 版本。最终请求地址在编辑页显示。支持的协议及默认地址以 [AIProtocol](../Sources/AICore/AIConfiguration.swift) 为准。

设置 → 讲解方式可开启“先提示后答案”：首次只给针对当前题目的提示，点击“继续完整讲解”后再生成完整过程。开启后仍使用同一模型、上下文和教学规范。回答页顶部显示来源文件路径与选段标记。提供全文时，回答中的 [S1] 等章节编号会按材料标题校验，只显示有效来源并可复制路径；选段模式不生成编号。

「设置 → AI 服务 → 讲解方式」可选择系统提示词或自己编辑；同一页的「学习档案与讲解偏好」保存跨会话的本地长期记忆（讲解偏好 + 学习证据），每日整理一次后参与后续讲解，见[AI 学习档案](AI学习档案.md)。首次设置由用户主动进入引导，编辑稿和偏好在切换模式时保留。学科类型为「人文社科」时可为当前课程设置概念、选项辨析或论述等讲解重点。[讲解方式](../Apps/iOS/AI/ExplanationPreferencesView.swift) · [场景与匹配](../Sources/AICore/ExplanationPreferences.swift)

「讲解提示词」提供“默认提示词 / 自定义提示词”两种来源。默认模式使用 [AIPrompts](../Sources/AICore/AIPrompts.swift) 中维护的教学、公式和图片规范；自定义模式才采用本机编辑内容。切换来源不会删除已保存的自定义文本。

DeepSeek 基础地址可直接填写 `https://api.deepseek.com`，请求地址会显示为 `/chat/completions`。测试编辑中的配置后，点击“保存并用于文字讲解”即可保存并选为默认。

选择默认文字服务；图片服务可以独立选择，也可共用支持图片的文字服务。填写的“支持图片”是服务配置，不是能力检测结论。分别执行文字和图片测试，检查返回内容；测试会产生真实 API 请求，按服务商规则计费。

在课程笔记、练习、本地 HTML 或普通网页中选中文字，打开系统选区菜单并点击“讲一讲”。点击后先显示准备面板；默认询问是否使用整篇文章，上下文开关的初始值由设置决定。发送前可填写可选的附言，将具体问题连同选段交给 AI。第一次只想快速问选段，可以在准备页的「讲解选项」选择「以后直接讲解选区」。关闭「每次询问是否使用全文」后，点击「讲一讲」按默认值发送，或用「带附言讲一讲」先填写问题。仅选区模式不发送全文；全文模式发送当前 Markdown 文件完整原文，或 HTML／网页的整页可读正文。Markdown 折叠的参考答案也属于全文；图片、脚本和其他页面不会递归上传。系统菜单空间不足时可能需展开更多选项。禁用选字的页面、跨域嵌入、canvas 和图片文字不保证能取到文本，可改用图片提问。

课程阅读更多菜单提供“拍照提问”和“选择图片”；可在预览中拖动框选并裁剪题目，再点击“讲一讲”。拍照需要系统相机授权。识别和解题均由图片服务处理，客户端不运行 OCR 或语言模型。

首页、全屏助手、选区讲解和任务结果共用[对话界面](../Apps/iOS/AI/HomeAIView.swift)。从「对话列表」新建或切换普通问答，输入栏可查看会话是否带入当前章节。首条消息发出后，追问沿用会话里已有的材料。需要换上下文时，可新建对话。讲解的自动保存由 AI 设置控制，也可用菜单保存到本地讲解。请求预算见 [AIInputBudget](../Sources/AICore/AIPrompts.swift)。

问 AI、Agent、任务与对话列表同在一个全屏水平翻页容器里（[AssistantHubView](../Apps/iOS/UI/AssistantHub.swift)）：问 AI 左滑到 Agent、再左滑到任务，反向右滑返回；列表在对话左侧，对话页右滑进入列表，列表页左滑回到对话。对话与列表的底部背景延伸到屏幕底边。列表包含搜索、新建与完整历史，选择后回到对话。对话正文由本地 WKWebView 渲染 Markdown/MathJax，原生控件不再叠在网页上。输入栏的加号可以选图片、拍照或加文件。点章节标签可核对来源，发出首条消息前可在此调整是否带入本节。对话列表支持按标题查找。PDF、PPTX、Markdown 和 UTF-8 文本会在设备上提取可读文字。扫描版 PDF 可以先截取所需页，再用图片入口。首条带图消息选择已配置的图片模型，追问带图需要当前会话支持图片。[对话界面](../Apps/iOS/AI/HomeAIView.swift) · [AI 附件](../Apps/iOS/AI/AIAttachments.swift)

对话列表是全屏页；返回对话时保留当前对话和输入框中的草稿。

在对话中选中文字后，可点「引用追问」，再点输入栏里的「查看引用选段」核对公式与原文。右侧助手的「问 AI」菜单可打开「临时对话」。关闭后清空正文，内容不会写入本地讲解、恢复草稿或任务历史。消息渲染见 [回答页面](../Sources/LearningCore/Resources/Reader/ai-answer.js)。

## 对照阅读与本地讲解

从对话菜单的「查看题目与讲解」打开对照阅读。题干与讲解可独立滚动，可拖动分隔条、收起题干或展开查看。

题目旁的“对照”可直接打开该题，课程参考答案也提供同样的对照阅读；多题文件通过章节和题号选题，可切换上下题，原文仍可展开阅读。题目标签支持数字题号与 `C1`、`L1` 形式的字母数字编号，分节参考答案按章节配对；对应关系不明确时显示未匹配，不自动猜题。

课程目录及更多菜单中的“本地讲解”在没有课程时也可进入，默认显示全部记录，也可切换为当前课程；支持搜索、改标题、右滑删除、批量删除和撤销。停止或中断的回答保留有效内容并显示状态；重新生成和追问保留回答版本。保存失败会提示，不能把屏幕上显示的内容视为已落盘。

普通浏览点击条目打开详情；“编辑”模式用于多选和批量删除，读取失败会明确提示。

本地记录包含题目快照、已使用的上下文、回答和必要题图；阅读不依赖当前 Key 或原课程仍存在。继续追问时选择本次服务，沿用保存的上下文。返回原题沿用课程定位，原文变更时保存的题干不会被替换。

支持单篇 Markdown 导出、含题图的完整 ZIP 条目，以及全部讲解的 JSON 备份和导入。ZIP 中的 Markdown 与附件可独立阅读，record.json 用于恢复。导入相同记录 UUID 时保留本机记录。导出包含本地学习内容，API Key 不进入记录或备份。

- [学习记录与版本](../Sources/AICore/StudyRecord.swift)
- [持久化、备份与附件](../Sources/StudyLibrary)
- [原生对照与讲解库](../Apps/iOS/Study)
- [题目与答案对应](../Sources/LearningCore/Resources/Reader/study-questions.js)

## 菜单与推理

在“长按菜单操作”中新增、编辑、排序、启用或删除操作，例如“出一道变式”。每项只有按钮名称与任务提示词；全部复用当前文字服务、上下文选择、教学和公式规范。默认“讲一讲”的任务提示词在此编辑。

服务编辑页可启用自定义推理参数，按接口选择推理强度、DeepSeek 思考模式、Claude 自适应思考或思考 Token 预算；关闭时沿用服务默认。最大输出 Token 可留空；Claude 显式思考预算须小于输出上限。支持范围由所填模型与网关决定，使用连接测试验证。实际参数与约束见 [AIReasoning](../Sources/AICore/AIReasoning.swift) 和 [AIRequest](../Sources/AICore/AIRequest.swift)。官方协议：[OpenAI](https://developers.openai.com/api/docs/guides/reasoning)、[DeepSeek](https://api-docs.deepseek.com/guides/thinking_mode/)、[Claude](https://platform.claude.com/docs/en/build-with-claude/effort)、[Gemini](https://ai.google.dev/gemini-api/docs/generate-content/thinking)。

问 AI 输入栏上方的「思考」标签可单独调整问 AI 的推理强度，默认「最高」，选择会记住并用于后续提问，不修改服务配置。选项按当前服务与模型的支持范围显示；切换服务后不支持的档位回退到最近可用档位。选「跟随服务」时不单独发送推理参数。数学试卷每题的「问 AI」先进入简短输入页，可写附言、附带参考答案、选择思考强度或填入快捷句；在题目/答案中选中文字可「标为重点」，提问时该段会作为「讲解重点」优先发送。数学试卷每题的「关键词解读 / 翻译 / 术语解读」固定使用低思考强度快速处理。实现见 [AIAskReasoning](../Apps/iOS/AI/AIAskReasoning.swift)、[HomeAIView](../Apps/iOS/AI/HomeAIView.swift) 与 [WeeklyPracticeAIAskView](../Apps/iOS/Study/WeeklyPracticeAIAskView.swift)。

## 教学与公式

文字讲解、图片讲题、教学规范和公式规范均可在设置中编辑、保存及恢复默认；实际请求采用保存的内容，不附加隐藏的固定教学或公式要求。默认值只有一个定义源：[AIPrompts](../Sources/AICore/AIPrompts.swift)。默认数学教学依据 [MathLearning 项目要求](https://github.com/XYXBlAcG/MathLearning/blob/main/AGENTS.md) 与 [输出规范](https://github.com/XYXBlAcG/MathLearning/blob/main/输出规范.md) 选取与答疑相关的规则，不触发课程归档或每日出题流程。

默认回答采用 Markdown 文件公式格式；渲染器支持的定界符以 [MathJax 配置](../Sources/LearningCore/Resources/Reader/math-config.js) 为准。课程与 AI 回答共用 [Markdown 渲染入口](../Sources/LearningCore/Resources/Reader/markdown.js) 与 [本地依赖](../Sources/LearningCore/Resources/Reader/vendor/README.md)，支持中文标点旁的粗体。公式源选取与复制见 [selection-copy.js](../Sources/LearningCore/Resources/Reader/selection-copy.js)；流式排版见 [ai-answer.js](../Sources/LearningCore/Resources/Reader/ai-answer.js)。

## 数据与验收入口

密钥保存在系统钥匙串；原生层直接访问用户配置的服务。“讲一讲”发送当前选区、标题及选择附带的全文，不上传整个课程或 GitHub 凭证。正文提取与页面身份见 [ReaderExplanation](../Sources/LearningCore/Resources/Reader/explanation.js)。图片在用户确认后发送。

- [准备、上下文选择与错误状态](../Sources/AICore/AIInvocation.swift)
- [操作配置](../Sources/AICore/AISelectionAction.swift)
- [配置、会话与界面](../Apps/iOS/AI)
- [请求与接口适配](../Sources/AICore/AIRequest.swift)
- [流事件与取消](../Sources/AICore/AIClient.swift)
- [协议与传输测试](../Tests/AICoreTests)
- [离线公式渲染测试](../Tests/ReaderTests/ai-markdown.test.cjs)
- [全文与页面身份测试](../Tests/ReaderTests/reader-explanation.test.cjs)
- [人工验收](开发与验收.md#人工验收)

思考状态依据接口流事件显示；不提供推理事件的服务显示等待回答。已保存讲解的原文高亮、个人编辑版本及学习摘要见[学习记录](学习记录.md)。

## 后台任务

拖动「知序助手」把它放在阅读时顺手的一侧。点开进入全屏助手，可问 AI、进入 Agent 或查看任务。对照、核验和 PDF 阅读等页面也有助手入口。悬浮按钮和任务通知可分别在「设置 → AI」调整。

离开窗口后可继续学习，从任务列表查看进度、停止任务或打开已保存的结果。Agent 若在等待批准，可点任务返回相应会话。切到其他 App 或锁屏时，后台时长由 iOS 分配，进程停止后，可从任务中心查看中断状态和已保存的内容，并继续任务。

断网时任务显示「等待网络」。知序运行期间检测到网络恢复后会尝试继续，也可以在任务列表点「继续」。已完成的 Agent 步骤、自习卷题目和已收到的完整结果会复用。流式请求中断后，当前请求可能需要重新发送。已保存的输入不含 API Key。

- [任务与通知](../Apps/iOS/Study/AssistantBackgroundTasks.swift)
- [恢复入口](../Apps/iOS/Study/AssistantTaskRecovery.swift)与[断点存储](../Apps/iOS/Study/AssistantResumeStore.swift)
- [会话保存](../Apps/iOS/AI/AIWorkspace.swift)与[任务详情路由](../Apps/iOS/UI/AssistantTaskDetail.swift)
- [任务恢复回归](../Apps/iOS/Tests/AssistantTaskLifecycleTests.swift)

## 对话进度

在问 AI 对话可用「再出两道题练手」，或直接要求可作答的选择题。完成校验的题目在对话内提交、判分、查看解析和重做。普通对话的错题可在学习记录复盘，临时对话的作答随会话关闭。[选择题协议](../Sources/AICore/AIQuiz.swift) · [错题复盘](练习题选择题.md)

问 AI 与「讲一讲」按模型返回的内容更新正文。Agent 在取得工具结果或收到可阅读的阶段稿时更新对话。工具参数、网络诊断和模型原文从「执行详情」展开。向上翻阅后可点「回到最新」继续跟随。

- [原生进度与滚动](../Apps/iOS/AI/AIProgressRow.swift)
- [公式流式排版回归](../Tests/ReaderTests/ai-markdown.test.cjs)

对话内可以直接让 AI 出题带练：空状态建议里选「出两道题让我练手」，已有对话可在右上角菜单选「再出两道题练手」。AI 先给题目与选项，作答后继续在输入框批改和讲解。做题后的服务端提示词统一维护在 [AIPracticePrompts.swift](../Sources/AICore/AIPracticePrompts.swift)。
