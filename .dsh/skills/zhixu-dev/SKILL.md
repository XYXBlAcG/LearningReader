---
name: zhixu-dev
description: "知序 LearningReader 的改动、验证与发布工作流索引；在本仓库改代码、跑测试或准备 iOS 发布时加载。"
whenToUse: "需要修改知序代码、定位模块、选择最小测试、准备 2.x 发布或核对文档/配置时。"
---

# 知序开发

## 先读

- 项目规则：`AGENTS.md`
- 开发、构建与人工验收：`docs/开发与验收.md`
- 平台版本与验证开关：`Config/README.md`
- Agent 运行、工具与动作：`docs/Agent接口.md`、`Sources/AICore/AgentContext.swift`、`Sources/AICore/AgentAction.swift`
- 课程协议：`Schemas/course.schema.json`、`Sources/CourseTool/main.swift`

## 模块

| 路径 | 职责 |
|---|---|
| `Sources/AICore` | AI 配置、请求与流、Agent 动作/上下文、OpenCode、用量 |
| `Sources/LearningCore` | 课程、索引、导航、阅读器资源、GitHub 同步客户端 |
| `Sources/PracticeCore` | 练习、复习、批注、自评 |
| `Sources/StudyLibrary` | 本地讲解存储、导出与备份 |
| `Sources/WebContent` | 本地 HTML/网页导入与导航 |
| `Apps/iOS` | iOS UI、AI、Study、Classroom |
| `Apps/Shared`、`Apps/macOS` | 共享阅读状态与 macOS 阅读器 |
| `Tools` | 合同生成、Reader 依赖、术语/检查点、构建与发布 |

## 改动 → 最小验证

| 改动 | 命令 |
|---|---|
| `Sources/AICore/Agent*` | `swift test --filter 'AgentActionTests|AgentContextTests'` |
| `Sources/AICore/AI*`（含引用/苏格拉底） | `swift test --filter 'AITests|AITransportTests|AICitationTests|StudyRecordTests'` |
| `Sources/PracticeCore` | `swift test --filter 'PracticeTests|LearningInsightTests|AnnotationTests'` |
| `Sources/LearningCore` 课程/导航 | `swift test --filter 'CourseTests|CourseNavigationTests'` |
| `Apps/iOS` 同步 | `xcodebuild ... -only-testing:ReaderPDFTests/SyncMergeTests` |
| `Apps/iOS` Agent | `xcodebuild ... -only-testing:ReaderPDFTests/AgentRuntimeTests -only-testing:ReaderPDFTests/AgentReliabilityTests` |
| Reader JS/CSS | `node Tools/build_reader_vendor.mjs --check` + `node --test Tests/ReaderTests/*.test.cjs` |
| 合同/Schema | `python3 Tools/generate_contract.py --check` |
| 文档 | 只核对索引、链接与配置，不跑构建 |

iOS 定向测试模板：

```bash
xcodegen generate --spec Apps/iOS/project.yml
xcodebuild -project Apps/iOS/LearningReader.xcodeproj -scheme LearningReader \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath build/iOS-Tests CODE_SIGNING_ALLOWED=NO \
  test -only-testing:ReaderPDFTests/<Class>
```

## 构建与发布

- 固定使用 `build/iOS-Device` 与 `build/iOS-Tests`，不要每次新开 DerivedData。
- iOS 版本：`Config/iOS-Version.xcconfig`；发布说明：`docs/releases/iOS.md`；验证开关：`Config/Validation.json`。
- 发布标签必须与 `MARKETING_VERSION` 一致；CI 使用 `.github/workflows/build.yml` 固定的 `DEVELOPER_DIR`，发布前以 CI 结果为准。
- macOS 构建：`python3 Tools/build.py macos`；只发布 arm64。

## 边界

- 不运行全量测试；只跑受影响的定向测试。
- 不自动点击、输入、滚动或拖拽 UI；构建、安装、启动、截图后由用户本人验收。
- 不自动 commit 或 push；提交前交人类 Code Review。
- 不写课程正文，不把 API Key 或图片二进制放进工具文本。
- 文档只放索引与唯一信息；代码逻辑指向源码，不复述。
