import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 设置页的行内控件小工具

/// 设置页行尾控件的构造原语：色块
///
/// 单独成文件：这些是与具体卡片无关的构造原语，卡片只决定「摆哪几行、写哪个键」。
/// 文件名不带 `SettingsCapturePane` 前缀，因此单独成族、不占标注卡片的额度。
///
/// 步进器三件（`makeStepper` / `makeValueLabel` / `makeStepperStack`）随
/// 「线宽 / 字号 / 马赛克 / 模糊四行下沉到截图」一并下线：它们的唯一调用方就是那四行，
/// 留着就是没有入口的死代码。
extension SettingsCapturePane {

    /// 调色板色块 — 22pt 圆形；选中态 2pt 强调色描边，未选中 1pt 分隔线（白色块在浅色下可见）
    func buildColorButtons() {
        for (index, entry) in Self.palette.enumerated() {
            let button = NSButton(title: "", target: self, action: #selector(colorChanged(_:)))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 11
            button.layer?.backgroundColor = NSColor(srgbRed: entry.color.red,
                                                    green: entry.color.green,
                                                    blue: entry.color.blue,
                                                    alpha: entry.color.alpha).cgColor
            button.tag = index
            button.widthAnchor.constraint(equalToConstant: 22).isActive = true
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
            button.setAccessibilityLabel("标注默认颜色：\(entry.name)")
            colorButtons.append(button)
        }
    }
}
