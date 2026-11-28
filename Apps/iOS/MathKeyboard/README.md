# 知序数学键盘

系统级数学键盘，可在任意 App 的输入框里直接输入 LaTeX 符号与公式模板。面板与输入核心迁自 MathKey `57f478a`；宿主设置入口见 [KeyboardLayoutView](../UI/KeyboardLayoutView.swift)，嵌入与扩展属性以 [iOS 工程](../project.yml) 为准。

- [面板与按键位](Sources/MathKeyboardUI/MathKeyboardPanel.swift)、[度量](Sources/MathEditorCore/KeyboardMetrics.swift)
- [模板与槽位](Sources/MathEditorCore/FormulaTemplate.swift)、[宿主会话](Sources/MathEditorCore/HostEditor.swift)
- [Shift 状态机](Sources/MathEditorCore/KeyboardCaseState.swift)、[删除加速](Sources/MathEditorCore/DeleteRepeatSchedule.swift)
- [布局和共享设置](Sources/MathEditorCore/KeyboardLayout.swift)、[长按候选](Sources/MathEditorCore/KeyboardAlternate.swift)
- [IPA 检查](../../../Tools/validate_keyboard_ipa.py)

## 使用

安装后在系统设置的「通用 → 键盘 → 键盘 → 添加新键盘」启用「知序数学」，首次启用时可选择「允许完全访问」——键盘音和主 App 的布局共享依赖完全访问。输入框里用地球键切换。

- 键盘只有键区和页面切换，不常驻模式栏或状态行。默认「直接输入」，按键即插入 LaTeX。
- 底部草稿键进入草稿：在键盘上方条内用同一套键输入长公式，点「插入」写入宿主并返回直接输入；草稿内容可撤销。
- 长按空格移动光标；长按删除连续删除并逐步加速；长按带变体的键（字母、数字、根号）选择候选。
- Shift 单击切换大小写，双击锁定大写；输入字母后自动回到小写。
- 横屏为紧凑布局（自动隐藏常用键、符号行和导航行）。iPad 暂未适配。

## 设置与签名

默认签名无需 App Group，键盘使用内置默认布局；要同步主 App 的布局设置，可在本机 `Config/iOS-Local.xcconfig` 中设置 `ZHIXU_KEYBOARD_GROUP_ENTITLEMENTS = MathKeyboard/Signing/MathKeyboard.entitlements`，在主 App ID 和键盘扩展 ID 上启用同一 [App Group](Signing/MathKeyboard.entitlements)，并在设备上允许完全访问。重签侧载 IPA 时需保留并签署嵌入的扩展。配置共享是否可用在知序的数学键盘设置中显示。

## 真机验收

由用户在真机上操作：iPhone 竖屏与横屏、亮暗模式、地球键切换、三次与四次根号槽位、长按候选、仅长按空格移动光标、长按删除加速、单击/双击 Shift、草稿插入与撤销、按键音（需完全访问）、配置共享（需 App Group）。跨行光标以宿主提供的文本范围为准。
