import XCTest
@testable import LightTransCore

// ZH-A1 旧版本解码行为固定测试。
//
// 阶段 1 在「改动前」的 HistoryRecord 上写成，用于验证假设 ZH-A1：
//   1. v0.2.x 解码忽略未知键（例如带 rewriteZhOutput 的行仍可解码）；
//   2. mode 取 v0.2.x 不认识的值（如 all）时，整行解码失败。
//
// 阶段 2 把 HistoryRecord 改为 mode 容错解码后，第二条测试按设计 8.2 调整为
// 「未知取值按缺失处理、整行可解码」，并在此保留 v0.2.1 的历史行为记录。
final class HistoryRecordLegacyDecodingTests: XCTestCase {
    private let decoder = JSONDecoder()

    // ZH-A1 第 1 条：未知键被忽略（v0.2.1 行为，阶段 2 之后 rewriteZhOutput 变为已知键，
    // 这里额外带一个始终未知的 someFutureField，保证改动后仍在检验「未知键被忽略」）。
    func testUnknownKeysAreIgnored() throws {
        let json = """
        {"id":"rec-1","time":"2026-12-07T10:00:00+08:00","device":"测试设备","model":"m",\
        "status":"done","input":"原文","mode":"both","literalOutput":"直译","rewriteOutput":"转写",\
        "rewriteZhOutput":"中文转写","someFutureField":"忽略我"}
        """
        let record = try decoder.decode(HistoryRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.id, "rec-1")
        XCTAssertEqual(record.mode, .both)
        XCTAssertEqual(record.literalOutput, "直译")
        XCTAssertEqual(record.rewriteOutput, "转写")
    }

    // ZH-A1 第 2 条（阶段 2 后，设计 8.2）：mode 取未知值时按缺失处理，整行仍可解码。
    //
    // v0.2.1 历史行为记录：改动前 TranslationMode 不认识的 mode 取值（如当时的 all）会让
    // 自动合成的 Codable 整行解码抛错，坏行被 ProcessSafeHistoryStore 跳过。阶段 2 改为自定义
    // 容错解码后，未知取值不再使整行失败。用在阶段 2 后仍然未知的取值 future 验证该行为。
    func testUnknownModeValueDecodesAsMissing() throws {
        let json = """
        {"id":"rec-2","time":"2026-12-07T10:00:00+08:00","device":"测试设备","model":"m",\
        "status":"done","input":"原文","mode":"future","literalOutput":"直译","rewriteOutput":"转写"}
        """
        let record = try decoder.decode(HistoryRecord.self, from: Data(json.utf8))
        XCTAssertNil(record.mode)
        XCTAssertEqual(record.id, "rec-2")
        XCTAssertEqual(record.literalOutput, "直译")
        XCTAssertEqual(record.rewriteOutput, "转写")
        // mode 缺失但 literal+rewrite 存在 → 推断为 both
        XCTAssertEqual(record.effectiveMode, .both)
    }

    // 设计 8.2 有效模式推断的全部分支。
    func testEffectiveModeInferenceCoversAllBranches() {
        // mode 存在且可识别 → 直接使用
        XCTAssertEqual(record(mode: .literal).effectiveMode, .literal)
        XCTAssertEqual(record(mode: .rewrite).effectiveMode, .rewrite)
        XCTAssertEqual(record(mode: .both).effectiveMode, .both)

        // mode 缺失，按字段推断
        XCTAssertEqual(record(literal: "a", rewrite: "b", rewriteZh: "c").effectiveMode, .all)
        XCTAssertEqual(record(literal: "a", rewrite: "b").effectiveMode, .both)
        XCTAssertEqual(record(literal: "a").effectiveMode, .literal)
        XCTAssertEqual(record(rewrite: "b").effectiveMode, .rewrite)
        XCTAssertEqual(record(rewriteZh: "c").effectiveMode, .rewriteZh)
        XCTAssertEqual(record(output: "旧译文").effectiveMode, .legacy)
        XCTAssertEqual(record().effectiveMode, .legacy)

        // 空字符串也算存在（是否请求过某路由由字段是否为 nil 判断）
        XCTAssertEqual(record(literal: "", rewrite: "", rewriteZh: "").effectiveMode, .all)
        XCTAssertEqual(record(rewriteZh: "").effectiveMode, .rewriteZh)
    }

    private func record(
        mode: TranslationMode? = nil,
        output: String? = nil,
        literal: String? = nil,
        rewrite: String? = nil,
        rewriteZh: String? = nil
    ) -> HistoryRecord {
        HistoryRecord(
            id: "x",
            time: "2026-12-07T10:00:00+08:00",
            device: "d",
            model: "m",
            status: "done",
            input: "i",
            mode: mode,
            output: output,
            literalOutput: literal,
            rewriteOutput: rewrite,
            rewriteZhOutput: rewriteZh,
            error: nil
        )
    }
}
