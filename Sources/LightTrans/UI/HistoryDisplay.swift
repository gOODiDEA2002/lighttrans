import Foundation
import LightTransCore

// 历史记录展示的纯逻辑：详情卡片列表、搜索匹配、列表摘要。
// 抽成纯函数便于单元测试（设计 11.3、8.4），视图只负责渲染。
enum HistoryDisplay {
    struct RouteCard: Equatable {
        let title: String
        let icon: String
        let content: String
    }

    static let noOutputPlaceholder = "（无输出）"

    private static func displayText(_ value: String?) -> String {
        let text = value ?? ""
        return text.isEmpty ? noOutputPlaceholder : text
    }

    // 按有效模式返回详情区的路由卡片（不含「原文」卡片，原文由视图单独渲染）。
    // all 四张（原文 + 三路）中的三路；rewriteZh 两张中的中文转写一路（设计 10.3）。
    static func routeCards(for record: HistoryRecord) -> [RouteCard] {
        switch record.effectiveMode {
        case .all:
            return [
                RouteCard(title: "直译", icon: "character.book.closed", content: displayText(record.literalOutput)),
                RouteCard(title: "转写", icon: "sparkles", content: displayText(record.rewriteOutput)),
                RouteCard(title: "中文转写", icon: "character.textbox", content: displayText(record.rewriteZhOutput))
            ]
        case .both:
            return [
                RouteCard(title: "直译", icon: "character.book.closed", content: displayText(record.literalOutput)),
                RouteCard(title: "转写", icon: "sparkles", content: displayText(record.rewriteOutput))
            ]
        case .literal:
            return [RouteCard(title: "直译", icon: "character.book.closed", content: displayText(record.literalOutput))]
        case .rewrite:
            return [RouteCard(title: "转写", icon: "sparkles", content: displayText(record.rewriteOutput))]
        case .rewriteZh:
            return [RouteCard(title: "中文转写", icon: "character.textbox", content: displayText(record.rewriteZhOutput))]
        case .legacy:
            return [RouteCard(title: "译文", icon: "character.book.closed", content: displayText(record.output))]
        }
    }

    // 关键字搜索范围：原文、旧单段译文、直译、转写、中文转写（设计 8.4）
    static func matches(_ record: HistoryRecord, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let key = query.lowercased()
        let fields = [record.input, record.output, record.literalOutput, record.rewriteOutput, record.rewriteZhOutput]
        return fields.contains { $0?.lowercased().contains(key) == true }
    }

    // 列表摘要取值顺序：直译、旧单段译文、转写、中文转写（设计 8.4）
    static func listSummary(for record: HistoryRecord) -> String {
        let candidates = [record.literalOutput, record.output, record.rewriteOutput, record.rewriteZhOutput]
        for candidate in candidates {
            if let text = candidate, !text.isEmpty {
                return text.components(separatedBy: .newlines).first ?? text
            }
        }
        return "暂无译文"
    }
}
