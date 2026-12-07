import Foundation
import XCTest
import LightTransCore
@testable import LightTransCLI

// 默认模式 both 的 CLI 输出快照。注入固定的模型输出，证明后续 T22 改动不改变默认输出内容。
//
// text 为确定性字符串，按字节断言。json 与 ndjson 经 JSONSerialization 序列化 [String: Any]，
// 键顺序随进程哈希种子随机（见报告），无法逐字节比较，因此解析后按结构与值断言，
// 并校验单行、仅结尾一个换行，等价于证明内容不变。
final class CLIDefaultOutputSnapshotTests: XCTestCase {
    private func makeBothSummary() -> TranslationSummary {
        let literal = TranslationRouteSummary(route: .literal, status: .done, text: "直译结果", failure: nil)
        let rewrite = TranslationRouteSummary(route: .rewrite, status: .done, text: "转写结果", failure: nil)
        return TranslationSummary(
            mode: .both,
            status: .done,
            model: "snapshot-model",
            literal: literal,
            rewrite: rewrite,
            rewriteZh: nil,
            history: .written
        )
    }

    private func bothEvents(_ summary: TranslationSummary) -> [TranslationEvent] {
        [
            .started(mode: .both, model: "snapshot-model"),
            .chunk(route: .literal, text: "直译结果"),
            .chunk(route: .rewrite, text: "转写结果"),
            .routeFinished(summary.literal!),
            .routeFinished(summary.rewrite!),
            .finished(summary)
        ]
    }

    func testTextSnapshotIsByteExact() {
        let output = CLIOutputWriter.textOutput(summary: makeBothSummary())
        XCTAssertEqual(output, "-直译-\n直译结果\n-转写-\n转写结果\n")
    }

    func testJSONSnapshotContentIsStable() throws {
        let data = captureStdout {
            _ = CLIOutputWriter.writeResult(format: .json, summary: makeBothSummary())
        }
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertEqual(text.filter { $0 == "\n" }.count, 1)

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["mode"] as? String, "both")
        XCTAssertEqual(object["status"] as? String, "done")
        XCTAssertEqual(object["model"] as? String, "snapshot-model")
        XCTAssertEqual(Set(object.keys), ["mode", "status", "model", "literal", "rewrite"])

        let literal = try XCTUnwrap(object["literal"] as? [String: Any])
        XCTAssertEqual(literal["status"] as? String, "done")
        XCTAssertEqual(literal["text"] as? String, "直译结果")
        XCTAssertEqual(Set(literal.keys), ["status", "text"])

        let rewrite = try XCTUnwrap(object["rewrite"] as? [String: Any])
        XCTAssertEqual(rewrite["status"] as? String, "done")
        XCTAssertEqual(rewrite["text"] as? String, "转写结果")
        XCTAssertEqual(Set(rewrite.keys), ["status", "text"])
    }

    func testNDJSONSnapshotContentIsStable() throws {
        let summary = makeBothSummary()
        let lines = bothEvents(summary).map { CLIOutputWriter.ndjsonLine(for: $0) }

        let expected: [[String: String]] = [
            ["event": "started", "mode": "both", "model": "snapshot-model"],
            ["event": "chunk", "route": "literal", "text": "直译结果"],
            ["event": "chunk", "route": "rewrite", "text": "转写结果"],
            ["event": "route_finished", "route": "literal", "status": "done"],
            ["event": "route_finished", "route": "rewrite", "status": "done"],
            ["event": "finished", "mode": "both", "status": "done"]
        ]

        XCTAssertEqual(lines.count, expected.count)
        for (index, line) in lines.enumerated() {
            let text = try XCTUnwrap(line)
            XCTAssertTrue(text.hasSuffix("\n"), "第 \(index) 行应以换行结尾")
            XCTAssertEqual(text.filter { $0 == "\n" }.count, 1, "第 \(index) 行应为单行")
            let object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            )
            let normalized = object.mapValues { "\($0)" }
            XCTAssertEqual(normalized, expected[index], "第 \(index) 行内容不符")
        }
    }

    // 将 STDOUT_FILENO 临时重定向到临时文件，捕获直接写 fd 的输出（CLIOutputWriter 用 Darwin.write，无 stdio 缓冲）。
    private func captureStdout(_ body: () -> Void) -> Data {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-snapshot-\(UUID().uuidString).out")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: tempURL.path) else {
            XCTFail("无法创建捕获文件")
            return Data()
        }
        let saved = dup(STDOUT_FILENO)
        dup2(handle.fileDescriptor, STDOUT_FILENO)
        body()
        dup2(saved, STDOUT_FILENO)
        close(saved)
        try? handle.close()
        let data = (try? Data(contentsOf: tempURL)) ?? Data()
        try? FileManager.default.removeItem(at: tempURL)
        return data
    }
}
