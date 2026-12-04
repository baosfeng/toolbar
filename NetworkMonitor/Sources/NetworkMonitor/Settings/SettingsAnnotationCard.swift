import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorFeatureSnip

// MARK: - 截图设置页：标注卡片

/// 「标注」卡片（默认颜色 / 虚线 / 滚轮调数值）的组装、回灌与动作
///
/// 从 SettingsCapturePane 主文件拆出：主文件同时装着贴图、保存、识别、快捷键五张卡。
/// 这里只做「标注这支笔的默认值」。
///
/// **连续值不进设置页**：线宽 / 文字字号 / 马赛克粒度 / 模糊强度四项改由截图里用滚轮现场调
/// ——指针落在什么上就调什么，不必先回设置页改一个默认值
/// （口径见 `docs/设计/滚轮指针定向-设计规格.md`）。设置页只留滚轮表达不了的项：
/// 颜色枚举、虚线开关、滚轮总开关。
///
/// **偏好键一个都没删**：`annotationColor` / `annotationLineWidth` / `annotationDashed` /
/// 文字字号 / 马赛克粒度 / 模糊强度的消费方仍在覆盖层
/// （`SnipAnnotationStyleResolver` → `SnipOverlayView.currentStyle`），
/// 老用户已存的值继续被读出来，只是不再有行内入口，也不会出现「升级后笔突然变细」。
extension SettingsCapturePane {

    // MARK: - 组装

    func buildAnnotationSection() {
        buildColorButtons()
        let swatches = NSStackView()
        swatches.orientation = .horizontal
        swatches.alignment = .centerY
        swatches.spacing = 6
        colorButtons.forEach(swatches.addArrangedSubview)
        let colorRow = SettingsRowView(title: "默认颜色")
        colorRow.trailingStack.addArrangedSubview(swatches)

        // 虚线开关：键 snip.annotationDashed 一直被覆盖层消费
        let dash = NSSwitch()
        dash.target = self
        dash.action = #selector(dashedChanged)
        dash.setAccessibilityLabel("标注默认虚线")
        dashedSwitch = dash
        let dashRow = SettingsRowView(title: "虚线",
                                      subtitle: "矩形 / 椭圆 / 直线 / 箭头的默认线型")
        dashRow.trailingStack.addArrangedSubview(dash)

        // 滚轮调数值的总开关：滚轮在截图里已被塞进五种语义（调粗细 / 字号 / 粒度 / 缩放 / 透明度），
        // 不给整体关闭通路的话，习惯用滚轮做别的操作的用户只能忍
        let scrollSwitch = NSSwitch()
        scrollSwitch.target = self
        scrollSwitch.action = #selector(scrollAdjustChanged)
        scrollSwitch.setAccessibilityLabel("滚轮调整标注数值")
        scrollAdjustSwitch = scrollSwitch
        let scrollRow = SettingsRowView(title: "滚轮调数值",
                                        subtitle: "关掉后截图里滚轮不再调任何标注参数（粗细 / 字号 / 粒度 / 缩放）")
        scrollRow.trailingStack.addArrangedSubview(scrollSwitch)

        let card = SettingsCardView()
        card.addRow(colorRow)
        card.addRow(dashRow)
        card.addRow(scrollRow)
        page.addCard(card, sectionTitle: "标注")
    }

    // MARK: - 回灌

    /// 标注卡片两个开关（虚线 / 滚轮调数值）的回灌
    func refreshAnnotationStyle() {
        dashedSwitch?.state = storage.bool(forKey: SnipPreferenceKey.annotationDashed) ? .on : .off
        // 缺键即开：老用户升级后滚轮行为不变
        scrollAdjustSwitch?.state = ((storage.object(forKey: SnipPreferenceKey.scrollAdjustEnabled) as? Bool) ?? true) ? .on : .off
    }

    /// 调色板选中态
    ///
    /// 按 RGB 比对：偏好里的 hex 现在可能带 alpha（#RRGGBBAA），
    /// 直接整串比对会让「调过半透明的红」在设置页变成「一个都没选中」。
    func updateColorSelection() {
        let hex = storage.string(forKey: SnipPreferenceKey.annotationColor) ?? Self.defaultColorHex
        let selectedIndex = Self.palette.firstIndex {
            $0.hex.caseInsensitiveCompare(hex) == .orderedSame
                || SnipAnnotationColorHex.rgbHex($0.color).caseInsensitiveCompare(
                    SnipAnnotationColorHex.rgbHex(SnipAnnotationStyleResolver.color(fromHex: hex) ?? $0.color)
                ) == .orderedSame
        } ?? 0
        for (index, button) in colorButtons.enumerated() {
            let isSelected = index == selectedIndex
            button.layer?.borderWidth = isSelected ? 2 : 1
            // 选中描边用主题强调色，未选中用 1pt 分隔线色（都不再用系统 separatorColor：它不随主题变）
            button.layer?.borderColor = (isSelected ? SettingsTheme.accent : SettingsTheme.hairline).cgColor
        }
    }

    // MARK: - 动作

    @objc func scrollAdjustChanged() {
        let enabled = scrollAdjustSwitch?.state == .on
        storage.set(enabled, forKey: SnipPreferenceKey.scrollAdjustEnabled)
        logger.info("滚轮调数值：" + (enabled ? "开" : "关"))
    }

    @objc func dashedChanged() {
        let dashed = dashedSwitch?.state == .on
        storage.set(dashed, forKey: SnipPreferenceKey.annotationDashed)
        logger.info("标注默认线型：" + (dashed ? "虚线" : "实线"))
    }
}
