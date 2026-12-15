import SwiftUI

struct AppRelease: Identifiable {
    let version: String
    let date: String
    let title: String
    let notes: [String]

    var id: String { version }
}

enum ReleaseNotes {
    static let all: [AppRelease] = [
        .init(version: "2.25", date: "2026-12-15", title: "章节地图、四六级真题与同步",
              notes: [
                "首页推荐按可支配时间给出复习、续读、英语与卡点练习建议，支持 5/15/30 分钟筛选与换一批；今日清单可添加、勾选、每天重复，并关联文档或试卷。",
                "章节关联地图汇总每章的已读进度、疑问、薄弱题、作答自评、AI 讲解、问 AI 讨论与课堂记录，可从目录进入本章关联回看。",
                "数学试卷支持记住当前题、草稿、看过答案与疑问标记，中断后可继续作答；完成页按自评汇总掌握分布和主要卡点，待巩固题可加入今日复习。",
                "简化自评可一键标记独立完成、提示后完成或仍然不会，并对比上次进展；卡点会在次日生成变式练习，练习会在首页显示并支持重新生成。",
                "AI 支持检查思路、给一点提示、再提示一步、帮我起手与完整讲解五级提示；升级时只保留当前层级指令。问 AI 的来源列表可回到原文定位。",
                "英语试卷新增四六级真题库：可从公开题库或自己的题库下载并解析真题与答案，作答支持听力音频播放次数限制、原文显示策略与离线练习。",
                "个人数据同步新增 iCloud 文件夹方式，可与 GitHub 同步切换；冲突按较新版本自动解决并导出另一版本备份。GitHub 支持应用内设备码登录，并可配置网页登录。",
                "新增 SwiftUI Mac 客户端与 iOS→Mac「交给 Mac」回答接力；Mac 支持本地 Git 课程同步，优先运行课程目录的结束学习.py。",
                "修复阅读器首页在部分真机上因 SwiftUI 视图层级过深导致的启动闪退，以及分级提示冲突、卡点练习首页不可见、新建自评继承旧卡点等问题。"
              ]),
        .init(version: "2.24", date: "2026-12-04", title: "记忆、全屏助手与英语精读",
              notes: [
                "学习档案成为本地长期记忆：每天整理一次，纳入练习、英语作答与题目自评证据；按课程与主题保存讲解偏好，可编辑、暂缓或限定采集范围。",
                "可以描述自己的学习情况或导入一段文档，由后台任务提炼成带适用条件的观察，再用于后续讲解。",
                "问 AI、Agent 与任务合并为全屏助手：顶部三个切换、右上关闭，三页与全屏对话列表支持左右滑动。",
                "阅读页「本页」工具保持独立抽屉，不再与 AI 混在一起。",
                "英语阅读出题按六级难度重做：跨句推理、对抗性干扰项与极端词校验；试卷、课文与作答记录可按最新在前排序，词卡入口合并。",
                "试卷导出改为衬线排版并可选附加答题卡。",
                "首页可以关闭「继续学习」「开始专注」与「现在可以做什么」；推荐不再包含随机翻页与专注时长建议。",
                "专注阅读隐藏系统状态栏与标签栏；移除测试反馈入口，隐私设置精简。"
              ]),
        .init(version: "2.23", date: "2026-12-01", title: "专注、复盘与目录",
              notes: [
                "首页专注支持自定义时长、环境音、休息倒计时；专注中默认隐藏时间，轻点或点「查看时间」短暂显示。",
                "新增专注阅读与段落聚焦，推荐可以把「专注读」直接打开成沉浸阅读。",
                "英语词卡按首次评分分级：认识 1 遍、模糊 2 遍、不会 3 遍；错词最后一次改为看中文回忆英文，并穿插四选一释义。",
                "练习题选择题默认保存每次作答与历史记录，全部答完后可让 AI 复盘错题、出变式题；AI 对话可以直接要求出两道题练手。",
                "题目和整份练习可手动移出复习队列并恢复。",
                "课程目录支持刷新与设置，关于页新增版本更新日志；设置页精简说明，AI 对话新增回到最新消息按钮。"
              ]),
        .init(version: "2.22", date: "2026-11-29", title: "学习工作区与阅读体验",
              notes: [
                "完善 iOS 学习工作区、解题工具箱与题库复习排程。",
                "改进 Agent 工具调用、长任务恢复、审批规则与同步可靠性。",
                "加入数学键盘、不定积分核验、课程搜索增强与定时学习任务。",
                "优化阅读器滚动、目录入口与学习首页。"
              ]),
        .init(version: "2.21", date: "2026-11-12", title: "学习工作区与 Agent",
              notes: [
                "优化 iOS 学习工作区、Agent 工具调用和本地存储可靠性。",
                "改进课程同步、阅读体验和复习入口。"
              ]),
        .init(version: "2.20", date: "2026-11-11", title: "系统导航与 AI 对话",
              notes: [
                "支持系统导航、AI 对话和批注体验改进。",
                "修复 macOS 阅读器构建与批注定位问题。"
              ]),
        .init(version: "2.19", date: "2026-11-09", title: "界面与同步",
              notes: [
                "整理页面工具栏、课程目录入口和同步设置。",
                "改进阅读器批注刷新和目录访问。"
              ]),
        .init(version: "2.16", date: "2026-11-07", title: "课堂与导入",
              notes: [
                "新增 iOS 课堂素材采集和带来源的 AI 整理草稿。",
                "改进阅读与打印控制。"
              ]),
        .init(version: "2.15", date: "2026-11-07", title: "学习首页",
              notes: [
                "新增 iOS 学习首页、系统标签导航和章节回顾规划。"
              ]),
        .init(version: "2.13", date: "2026-11-01", title: "题目笔记",
              notes: [
                "新增题目笔记、收藏反馈与课程更新发现。"
              ]),
        .init(version: "2.12", date: "2026-11-01", title: "阅读器稳定性",
              notes: [
                "拆分 iOS 阅读器视图组合，提升 SwiftUI 编译与运行可靠性。"
              ]),
        .init(version: "2.11", date: "2026-10-31", title: "发布流程",
              notes: [
                "草稿发布元数据改为通过 GitHub CLI 解析。"
              ])
    ]

    static var current: AppRelease? {
        all.first { $0.version == Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
    }
}

struct ReleaseNotesView: View {
    var body: some View {
        List {
            ForEach(ReleaseNotes.all) { release in
                Section {
                    ForEach(release.notes, id: \.self) { note in
                        Label(note, systemImage: "circle.fill")
                            .labelStyle(ReleaseNoteLabelStyle())
                            .font(.callout)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("版本 \(release.version)").font(.headline)
                            Spacer()
                            Text(release.date).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(release.title).font(.caption).foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .padding(.bottom, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
        .navigationTitle("更新日志")
        .navigationBarTitleDisplayMode(.inline)

    }
}

private struct ReleaseNoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .font(.system(size: 5))
                .foregroundStyle(AppTheme.accent)
            configuration.title
        }
    }
}
