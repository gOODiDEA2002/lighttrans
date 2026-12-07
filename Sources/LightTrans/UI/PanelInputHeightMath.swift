import CoreGraphics

// 面板高度与定位的纯函数：集中夹取、结果卡预算与窗口定位换算，便于单元测试复用
enum PanelInputHeightMath {
    static func clamped(_ value: CGFloat) -> CGFloat {
        min(V5.Panel.inputMax, max(V5.Panel.inputMin, value))
    }

    // 鼠标拖拽：向下拖（deltaY 为负）高度增大，向上拖（deltaY 为正）高度减小
    static func heightAfterDrag(baseHeight: CGFloat, deltaY: CGFloat) -> CGFloat {
        clamped(baseHeight - deltaY)
    }

    // 垂直间距数 = 子视图数 − 1；子视图为输入、手柄、操作栏、N 张结果卡、底栏，共 4 + N 个
    private static var spacingCount: Int { 3 + V5.Panel.resultCardCount }

    // 每张结果卡高度：面板内容区（panelHeight − 上下内边距）减去固定区（输入/手柄/操作栏/底栏）
    // 和全部垂直间距后，按结果卡数量均分（设计 10.1：三等分）
    static func resultSectionHeight(inputHeight: CGFloat, panelHeight: CGFloat) -> CGFloat {
        let innerHeight = panelHeight - V5.windowPadding * 2
        let fixedHeight = clamped(inputHeight) + V5.Panel.handleHeight + V5.Panel.actionRowHeight + V5.Panel.footerHeight
        let spacingTotal = V5.compactSpacing * CGFloat(spacingCount)
        let available = innerHeight - fixedHeight - spacingTotal
        return max(0, available / CGFloat(V5.Panel.resultCardCount))
    }

    // 用于测试预算闭合：上下内边距 + 固定区 + 全部间距 + N 张结果卡 = 面板高度
    static func composedPanelHeight(inputHeight: CGFloat, panelHeight: CGFloat) -> CGFloat {
        let section = resultSectionHeight(inputHeight: inputHeight, panelHeight: panelHeight)
        let fixedHeight = clamped(inputHeight) + V5.Panel.handleHeight + V5.Panel.actionRowHeight + V5.Panel.footerHeight
        let spacingTotal = V5.compactSpacing * CGFloat(spacingCount)
        return V5.windowPadding * 2 + fixedHeight + spacingTotal + section * CGFloat(V5.Panel.resultCardCount)
    }

    // 实际面板高度：min(目标高度, 可见区域高度 − inset)，下限 minHeight（设计 10.1）
    static func actualPanelHeight(visibleHeight: CGFloat) -> CGFloat {
        max(V5.Panel.minHeight, min(V5.Panel.targetHeight, visibleHeight - V5.Panel.visibleHeightInset))
    }

    // 面板左下角 y（macOS 坐标系原点在左下）：顶部按可见区域高度的 22% 下移；
    // 底部约束保证面板底边距可见区域底边不少于 bottomMargin（设计 10.1、假设 ZH-A3）。
    // 可见区域高度 < panelHeight + bottomMargin（最小高度 600 pt 下即 608 pt）时，底部约束优先，顶边越出可见区域。
    static func panelOriginY(
        visibleMinY: CGFloat,
        visibleMaxY: CGFloat,
        visibleHeight: CGFloat,
        panelHeight: CGFloat
    ) -> CGFloat {
        let topDrivenOriginY = visibleMaxY - visibleHeight * V5.Panel.topOffsetRatio - panelHeight
        let bottomFloorOriginY = visibleMinY + V5.Panel.bottomMargin
        return max(topDrivenOriginY, bottomFloorOriginY)
    }
}
