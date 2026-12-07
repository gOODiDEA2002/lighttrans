import XCTest
import LightTransCore
@testable import LightTrans

// T22 阶段 5：历史展示纯逻辑（设计 10.3、8.4、11.3）。
final class HistoryDisplayTests: XCTestCase {
    private func record(
        mode: TranslationMode? = nil,
        output: String? = nil,
        literal: String? = nil,
        rewrite: String? = nil,
        rewriteZh: String? = nil,
        input: String = "原文"
    ) -> HistoryRecord {
        HistoryRecord(
            id: "x", time: "2026-12-07T10:00:00+08:00", device: "d", model: "m",
            status: "done", input: input, mode: mode, output: output,
            literalOutput: literal, rewriteOutput: rewrite, rewriteZhOutput: rewriteZh, error: nil
        )
    }

    // 六种记录的详情路由卡片（原文卡片由视图单独渲染，不在此列）
    func testRouteCardsForSixRecordKinds() {
        func titles(_ r: HistoryRecord) -> [String] {
            HistoryDisplay.routeCards(for: r).map(\.title)
        }
        XCTAssertEqual(titles(record(output: "旧译文")), ["译文"])                              // legacy
        XCTAssertEqual(titles(record(literal: "L")), ["直译"])                                 // literal
        XCTAssertEqual(titles(record(rewrite: "R")), ["转写"])                                 // rewrite
        XCTAssertEqual(titles(record(rewriteZh: "Z")), ["中文转写"])                            // rewriteZh
        XCTAssertEqual(titles(record(literal: "L", rewrite: "R")), ["直译", "转写"])            // both
        XCTAssertEqual(
            titles(record(literal: "L", rewrite: "R", rewriteZh: "Z")),
            ["直译", "转写", "中文转写"]
        )                                                                                     // all
    }

    func testRewriteZhCardUsesChineseTextboxIcon() {
        let cards = HistoryDisplay.routeCards(for: record(rewriteZh: "Z"))
        XCTAssertEqual(cards.first?.icon, "character.textbox")
    }

    func testEmptyRouteOutputShowsPlaceholder() {
        let cards = HistoryDisplay.routeCards(for: record(literal: "L", rewrite: "R", rewriteZh: ""))
        XCTAssertEqual(cards.last?.content, HistoryDisplay.noOutputPlaceholder)
    }

    func testSearchMatchesRewriteZhOutput() {
        let r = record(literal: "L", rewrite: "R", rewriteZh: "独特中文转写关键字")
        XCTAssertTrue(HistoryDisplay.matches(r, query: "独特中文转写"))
        XCTAssertFalse(HistoryDisplay.matches(r, query: "不存在"))
        XCTAssertTrue(HistoryDisplay.matches(r, query: ""))
    }

    // 列表摘要取值顺序：直译、旧单段译文、转写、中文转写（设计 8.4）
    func testListSummaryPrefersLiteralThenLegacyThenRewriteThenRewriteZh() {
        XCTAssertEqual(HistoryDisplay.listSummary(for: record(literal: "直译", rewrite: "转写")), "直译")
        XCTAssertEqual(HistoryDisplay.listSummary(for: record(output: "旧译文", rewrite: "转写")), "旧译文")
        XCTAssertEqual(HistoryDisplay.listSummary(for: record(rewrite: "转写", rewriteZh: "中文转写")), "转写")
        XCTAssertEqual(HistoryDisplay.listSummary(for: record(rewriteZh: "只有中文转写")), "只有中文转写")
        XCTAssertEqual(HistoryDisplay.listSummary(for: record()), "暂无译文")
    }

    func testListSummaryTakesFirstLineOnly() {
        XCTAssertEqual(HistoryDisplay.listSummary(for: record(literal: "第一行\n第二行")), "第一行")
    }
}
