import XCTest
@testable import LightTrans

// T22 阶段 4：面板实际高度与定位的纯函数（设计 11.3）。
final class PanelLayoutPositioningTests: XCTestCase {
    func testActualPanelHeightCapsAndFloors() {
        // 可见充足 → 目标高度 760
        XCTAssertEqual(PanelInputHeightMath.actualPanelHeight(visibleHeight: 1030), 760)
        // 可见较小 → min(760, 可见−16)
        XCTAssertEqual(PanelInputHeightMath.actualPanelHeight(visibleHeight: 850), 760)
        XCTAssertEqual(PanelInputHeightMath.actualPanelHeight(visibleHeight: 700), 684)
        // 下限 600
        XCTAssertEqual(PanelInputHeightMath.actualPanelHeight(visibleHeight: 500), 600)
    }

    // 底部不越界：面板底边距可见区域底边不少于 bottomMargin（可见高 1030/850/700，设计 11.3）
    func testBottomNeverOverflowsForTypicalScreens() {
        for (visibleMinY, visibleHeight) in [(CGFloat(0), CGFloat(1030)), (0, 850), (0, 700), (100, 850)] {
            let visibleMaxY = visibleMinY + visibleHeight
            let panelHeight = PanelInputHeightMath.actualPanelHeight(visibleHeight: visibleHeight)
            let originY = PanelInputHeightMath.panelOriginY(
                visibleMinY: visibleMinY,
                visibleMaxY: visibleMaxY,
                visibleHeight: visibleHeight,
                panelHeight: panelHeight
            )
            // 底边 originY 距可见底边不少于 bottomMargin
            XCTAssertGreaterThanOrEqual(
                originY, visibleMinY + V5.Panel.bottomMargin,
                "可见高 \(visibleHeight) minY \(visibleMinY) 底部越界"
            )
            // 这些屏幕足够高，顶边不应越出上边
            XCTAssertLessThanOrEqual(originY + panelHeight, visibleMaxY)
        }
    }

    func testTopFollows22PercentWhenRoomAllows() {
        // 可见高 1030：顶部按 22% 下移，底部约束不触发
        let originY = PanelInputHeightMath.panelOriginY(
            visibleMinY: 0, visibleMaxY: 1030, visibleHeight: 1030, panelHeight: 760
        )
        XCTAssertEqual(originY, 1030 - 1030 * 0.22 - 760, accuracy: 0.0001)
    }
}
