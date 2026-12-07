import Foundation
import XCTest
import LightTransCore
@testable import LightTransCLI

// T22 阶段 3：rewriteZh 与 all 的 CLI 输出标记、JSON 键、NDJSON 取值，以及第三路的退出码与错误输出。
final class CLIRewriteZhOutputTests: XCTestCase {
    private func route(_ route: TranslationRoute, _ text: String,
                       status: TranslationRouteStatus = .done,
                       failure: TranslationFailure? = nil) -> TranslationRouteSummary {
        TranslationRouteSummary(route: route, status: status, text: text, failure: failure)
    }

    private func allSummary() -> TranslationSummary {
        TranslationSummary(
            mode: .all,
            status: .done,
            model: "m",
            literal: route(.literal, "L"),
            rewrite: route(.rewrite, "R"),
            rewriteZh: route(.rewriteZh, "Z"),
            history: .written
        )
    }

    func testAllTextOutputAddsChineseRewriteMarkerInOrder() {
        XCTAssertEqual(
            CLIOutputWriter.textOutput(summary: allSummary()),
            "-直译-\nL\n-转写-\nR\n-中文转写-\nZ\n"
        )
    }

    func testRewriteZhOnlyTextOutput() {
        let summary = TranslationSummary(
            mode: .rewriteZh, status: .done, model: "m",
            literal: nil, rewrite: nil, rewriteZh: route(.rewriteZh, "Z"), history: .written
        )
        XCTAssertEqual(CLIOutputWriter.textOutput(summary: summary), "-中文转写-\nZ\n")
    }

    func testAllJSONContainsRewriteZhKey() throws {
        let data = captureStdout {
            _ = CLIOutputWriter.writeResult(format: .json, summary: allSummary())
        }
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(object["mode"] as? String, "all")
        XCTAssertEqual(Set(object.keys), ["mode", "status", "model", "literal", "rewrite", "rewriteZh"])
        let rewriteZh = try XCTUnwrap(object["rewriteZh"] as? [String: Any])
        XCTAssertEqual(rewriteZh["status"] as? String, "done")
        XCTAssertEqual(rewriteZh["text"] as? String, "Z")
    }

    func testNDJSONRouteAndModeValuesForRewriteZhAndAll() throws {
        let started = try XCTUnwrap(CLIOutputWriter.ndjsonLine(for: .started(mode: .all, model: "m")))
        XCTAssertEqual(parse(started)["mode"], "all")

        let chunk = try XCTUnwrap(CLIOutputWriter.ndjsonLine(for: .chunk(route: .rewriteZh, text: "Z")))
        XCTAssertEqual(parse(chunk)["route"], "rewriteZh")

        let routeFinished = try XCTUnwrap(
            CLIOutputWriter.ndjsonLine(for: .routeFinished(route(.rewriteZh, "Z")))
        )
        let parsedRF = parse(routeFinished)
        XCTAssertEqual(parsedRF["route"], "rewriteZh")
        XCTAssertEqual(parsedRF["status"], "done")

        let finished = try XCTUnwrap(CLIOutputWriter.ndjsonLine(for: .finished(allSummary())))
        XCTAssertEqual(parse(finished)["mode"], "all")
    }

    func testExitCodeConsidersRewriteZhConfigurationUnavailable() {
        let summary = TranslationSummary(
            mode: .rewriteZh, status: .failed, model: "",
            literal: nil, rewrite: nil,
            rewriteZh: route(.rewriteZh, "", status: .failed,
                             failure: .init(code: .configurationUnavailable, message: "配置不可用")),
            history: .failed
        )
        XCTAssertEqual(
            CLIOutputWriter.exitCode(summary: summary, interrupted: false, outputError: false),
            .configurationUnavailable
        )
    }

    func testStderrReportsRewriteZhRouteFailure() throws {
        let summary = TranslationSummary(
            mode: .rewriteZh, status: .failed, model: "m",
            literal: nil, rewrite: nil,
            rewriteZh: route(.rewriteZh, "", status: .failed,
                             failure: .init(code: .network, message: "网络失败")),
            history: .written
        )
        let data = captureStderr {
            CLIOutputWriter.writeFailuresToStderr(summary: summary)
        }
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("路由失败（rewriteZh）：网络失败"), "stderr 实际为：\(text)")
    }

    private func parse(_ line: String) -> [String: String] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            return [:]
        }
        return object.mapValues { "\($0)" }
    }

    private func captureStdout(_ body: () -> Void) -> Data { capture(fd: STDOUT_FILENO, body) }
    private func captureStderr(_ body: () -> Void) -> Data { capture(fd: STDERR_FILENO, body) }

    private func capture(fd targetFD: Int32, _ body: () -> Void) -> Data {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cli-capture-\(UUID().uuidString).out")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: tempURL.path) else {
            XCTFail("无法创建捕获文件")
            return Data()
        }
        let saved = dup(targetFD)
        dup2(handle.fileDescriptor, targetFD)
        body()
        dup2(saved, targetFD)
        close(saved)
        try? handle.close()
        let data = (try? Data(contentsOf: tempURL)) ?? Data()
        try? FileManager.default.removeItem(at: tempURL)
        return data
    }
}
