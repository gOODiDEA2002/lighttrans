import XCTest
@testable import LightTrans

final class PanelInputHeightMathTests: XCTestCase {
    func testClampedKeeps70To240Range() {
        XCTAssertEqual(PanelInputHeightMath.clamped(10), 70)
        XCTAssertEqual(PanelInputHeightMath.clamped(100), 100)
        XCTAssertEqual(PanelInputHeightMath.clamped(240), 240)
        XCTAssertEqual(PanelInputHeightMath.clamped(500), 240)
    }

    func testDragDownIncreasesHeight() {
        XCTAssertEqual(
            PanelInputHeightMath.heightAfterDrag(baseHeight: 100, deltaY: -30),
            130
        )
    }

    func testDragUpDecreasesHeight() {
        XCTAssertEqual(
            PanelInputHeightMath.heightAfterDrag(baseHeight: 100, deltaY: 20),
            80
        )
    }

    // 预算闭合：760 与 600 两种面板高度、70/100/240 三种输入高度下，各部分之和等于面板高度（设计 11.3）
    func testComposedPanelHeightClosesForBothPanelHeights() {
        for panelHeight in [CGFloat(760), 600] {
            for input in [CGFloat(70), 100, 240] {
                XCTAssertEqual(
                    PanelInputHeightMath.composedPanelHeight(inputHeight: input, panelHeight: panelHeight),
                    panelHeight,
                    accuracy: 0.0001,
                    "panel=\(panelHeight) input=\(input) 预算未闭合"
                )
            }
        }
    }

    // 三张结果卡高度为剩余空间的三分之一（可能为分数，用 accuracy 容忍舍入）
    func testResultSectionHeightIsOneThirdOfRemaining() {
        for panelHeight in [CGFloat(760), 600] {
            for input in [CGFloat(70), 100, 240] {
                let section = PanelInputHeightMath.resultSectionHeight(inputHeight: input, panelHeight: panelHeight)
                let fixed = PanelInputHeightMath.clamped(input) + V5.Panel.handleHeight
                    + V5.Panel.actionRowHeight + V5.Panel.footerHeight
                let spacing = V5.compactSpacing * 6
                let expected = (panelHeight - V5.windowPadding * 2 - fixed - spacing) / 3
                XCTAssertEqual(section, expected, accuracy: 0.0001)
            }
        }
    }
}
