# 知序数学键盘

键盘输入核心、UIKit 面板与扩展宿主迁自 MathKey `57f478a`。这个包只提供输入能力。宿主设置入口见 [KeyboardLayoutView](../UI/KeyboardLayoutView.swift)，嵌入与扩展属性以 [iOS 工程](../project.yml) 为准。

- [布局和共享设置](Sources/MathEditorCore/KeyboardLayout.swift)
- [长按候选与公式槽位](Sources/MathEditorCore/KeyboardAlternate.swift)、[候选回归](Tests/MathEditorCoreTests/KeyboardAlternatesTests.swift)
- [IPA 检查](../../../Tools/validate_keyboard_ipa.py)

安装后在系统设置的「通用 → 键盘 → 键盘 → 添加新键盘」启用「知序数学」。在输入框通过地球键切换，知序设置可试打。

默认签名无需 App Group。要在有对应 capability 的证书配置下同步设置，可在本机 `Config/iOS-Local.xcconfig` 中设置 `ZHIXU_KEYBOARD_GROUP_ENTITLEMENTS = MathKeyboard/Signing/MathKeyboard.entitlements`，在主 App ID 和键盘扩展 ID 上启用同一 [App Group](Signing/MathKeyboard.entitlements)。重签侧载 IPA 时需保留并签署嵌入的扩展。配置共享是否可用在知序的数学键盘设置中显示。

真机验收由用户操作。检查 iPhone、iPad 的竖屏和横屏、地球键切换、三次和四次根号的槽位、长按候选、长按空格移动光标、长按删除、应用签名与配置共享。跨行光标以宿主提供的文本范围为准。
