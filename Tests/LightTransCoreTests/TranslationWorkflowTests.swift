import XCTest
@testable import LightTransCore

final class TranslationWorkflowTests: XCTestCase {
    func testLiteralModeOnlyRunsLiteralRoute() async throws {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(route == .literal ? "L" : "R")
                    continuation.finish()
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "text", mode: .literal)) { _ in }

        XCTAssertEqual(summary.mode, .literal)
        XCTAssertEqual(summary.status, .done)
        XCTAssertNotNil(summary.literal)
        XCTAssertNil(summary.rewrite)
        XCTAssertEqual(summary.literal?.text, "L")
        XCTAssertEqual(summary.history, .written)

        let stored = await store.loadAll()
        XCTAssertEqual(stored.records.count, 1)
        XCTAssertEqual(stored.records.first?.mode, .literal)
    }

    func testBothModeKeepsSingleRouteFailure() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    if route == .literal {
                        continuation.yield("ok")
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: TranslationError.network("网络失败"))
                    }
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "text", mode: .both)) { _ in }
        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.literal?.status, .done)
        XCTAssertEqual(summary.literal?.text, "ok")
        XCTAssertEqual(summary.rewrite?.status, .failed)

        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.status, "failed")
        XCTAssertEqual(records.first?.literalOutput, "ok")
        XCTAssertEqual(records.first?.rewriteOutput, "")
    }

    func testCancellationStatusPrefersStopped() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    let task = Task {
                        if route == .literal {
                            continuation.finish(throwing: TranslationError.badResponse("先失败"))
                        } else {
                            while !Task.isCancelled {
                                try? await Task.sleep(nanoseconds: 20_000_000)
                            }
                            continuation.finish(throwing: CancellationError())
                        }
                    }
                    continuation.onTermination = { _ in
                        task.cancel()
                    }
                }
            }
        )

        let task = Task {
            await workflow.run(request: .init(text: "text", mode: .both)) { _ in }
        }
        try? await Task.sleep(nanoseconds: 40_000_000)
        task.cancel()
        let summary = await task.value
        XCTAssertEqual(summary.status, .stopped)

        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.status, "stopped")
        XCTAssertNil(records.first?.error)
    }

    func testHistorySwitchReadAtEnd() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let gate = AsyncGate()
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    let task = Task {
                        await gate.wait()
                        continuation.yield(route == .literal ? "A" : "B")
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )

        let task = Task {
            await workflow.run(request: .init(text: "text", mode: .both)) { _ in }
        }
        try? await Task.sleep(nanoseconds: 30_000_000)
        provider.setHistoryEnabled(false)
        await gate.open()
        let summary = await task.value
        XCTAssertEqual(summary.history, .disabled)
        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 0)
    }

    func testConfigurationSnapshotIsLoadedOnceForBothRoutes() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let observations = SnapshotObservations()
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, snapshot, configuration in
                AsyncThrowingStream { continuation in
                    Task {
                        await observations.record(route: route, snapshot: snapshot, configuration: configuration)
                        continuation.yield(route.rawValue)
                        continuation.finish()
                    }
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "text", mode: .both)) { _ in }

        XCTAssertEqual(summary.status, .done)
        XCTAssertEqual(provider.snapshotLoadCount, 1)
        let captured = await observations.values()
        XCTAssertEqual(captured.count, 2)
        let expectedConfiguration = ModelRequestConfiguration(
            apiBaseURL: "https://example.com/v1",
            modelName: "model",
            apiKey: "key",
            maxTokens: 2000
        )
        XCTAssertTrue(captured.allSatisfy { $0.configuration == expectedConfiguration })
        XCTAssertTrue(captured.allSatisfy { $0.snapshot == provider.currentSnapshot })
    }

    func testConfigurationAccessFailureEmitsStartedAndWritesOneFailedHistory() async {
        let provider = TestConfigurationProvider(snapshotError: .keychainUnavailable)
        let store = makeStore(provider: provider)
        let events = EventRecorder()
        let workflow = TranslationWorkflow(configurationProvider: provider, historyStore: store)

        let summary = await workflow.run(request: .init(text: "原文", mode: .both)) { event in
            await events.append(event)
        }

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.literal?.failure?.code, .configurationUnavailable)
        XCTAssertEqual(summary.rewrite?.failure?.code, .configurationUnavailable)
        let captured = await events.values()
        guard case .started = captured.first else {
            return XCTFail("started 必须是第一个事件")
        }
        guard case .finished(let finalSummary) = captured.last else {
            return XCTFail("finished 必须是最后一个事件")
        }
        XCTAssertEqual(finalSummary, summary)
        XCTAssertEqual(captured.filter { if case .routeFinished = $0 { return true }; return false }.count, 2)
        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.status, "failed")
    }

    func testCancellationDuringStartedOverridesConfigurationFailure() async {
        let provider = TestConfigurationProvider(snapshotError: .keychainUnavailable)
        let store = makeStore(provider: provider)
        let started = AsyncGate()
        let releaseStarted = AsyncGate()
        let workflow = TranslationWorkflow(configurationProvider: provider, historyStore: store)
        let task = Task {
            await workflow.run(request: .init(text: "原文", mode: .both)) { event in
                if case .started = event {
                    await started.open()
                    await releaseStarted.wait()
                }
            }
        }

        await started.wait()
        task.cancel()
        await releaseStarted.open()
        let summary = await task.value

        XCTAssertEqual(summary.status, .stopped)
        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.status, "stopped")
        XCTAssertNil(records.first?.error)
    }

    func testNotConfiguredPreservesInputAndDoesNotStartNetwork() async {
        let provider = TestConfigurationProvider(snapshot: .init(
            apiBaseURL: "https://example.com/v1",
            modelName: "model",
            apiKey: nil,
            maxTokens: 2000,
            literalTemplate: "literal: {{text}}",
            rewriteTemplate: "rewrite: {{text}}",
            rewriteZhTemplate: "rewriteZh: {{text}}"
        ))
        let store = makeStore(provider: provider)
        let calls = CallCounter()
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { _, _, _, _ in
                calls.increment()
                return AsyncThrowingStream { $0.finish() }
            }
        )
        let input = "  未配置时保留原文\n"

        let summary = await workflow.run(request: .init(text: input, mode: .both)) { _ in }

        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.literal?.failure?.code, .notConfigured)
        XCTAssertEqual(summary.rewrite?.failure?.code, .notConfigured)
        XCTAssertEqual(calls.value, 0)
        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.input, input)
    }

    func testRewriteModeLeavesLiteralHistoryFieldAbsent() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { _, _, _, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield("rewrite-only")
                    continuation.finish()
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "text", mode: .rewrite)) { _ in }

        XCTAssertNil(summary.literal)
        XCTAssertEqual(summary.rewrite?.text, "rewrite-only")
        let record = (await store.loadAll()).records.first
        XCTAssertEqual(record?.mode, .rewrite)
        XCTAssertNil(record?.literalOutput)
        XCTAssertEqual(record?.rewriteOutput, "rewrite-only")
    }

    // MARK: - T22 中文转写（设计 11.1）

    func testSnapshotTemplateSelectionPerRoute() {
        let snapshot = TranslationConfigurationSnapshot(
            apiBaseURL: "https://example.com/v1",
            modelName: "model",
            apiKey: "key",
            maxTokens: 2000,
            literalTemplate: "L",
            rewriteTemplate: "R",
            rewriteZhTemplate: "Z"
        )
        XCTAssertEqual(snapshot.template(for: .literal), "L")
        XCTAssertEqual(snapshot.template(for: .rewrite), "R")
        XCTAssertEqual(snapshot.template(for: .rewriteZh), "Z")
    }

    func testEachModeStartsOnlyItsRoutes() async {
        let expected: [(TranslationMode, Set<TranslationRoute>)] = [
            (.literal, [.literal]),
            (.rewrite, [.rewrite]),
            (.rewriteZh, [.rewriteZh]),
            (.both, [.literal, .rewrite]),
            (.all, [.literal, .rewrite, .rewriteZh])
        ]
        for (mode, routes) in expected {
            let provider = TestConfigurationProvider()
            let store = makeStore(provider: provider)
            let observed = RouteSet()
            let workflow = TranslationWorkflow(
                configurationProvider: provider,
                historyStore: store,
                translateStream: { route, _, _, _ in
                    AsyncThrowingStream { continuation in
                        Task {
                            await observed.insert(route)
                            continuation.yield(route.rawValue)
                            continuation.finish()
                        }
                    }
                }
            )
            _ = await workflow.run(request: .init(text: "t", mode: mode)) { _ in }
            let started = await observed.values()
            XCTAssertEqual(started, routes, "模式 \(mode.rawValue) 应只启动 \(routes)")
        }
    }

    func testAllModeRunsThreeRoutesWithPerRouteTemplateAndSingleSnapshot() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            // 回显每路自己的模板，验证按路由选模板且共用同一快照
            translateStream: { route, _, snapshot, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(snapshot.template(for: route))
                    continuation.finish()
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "t", mode: .all)) { _ in }

        XCTAssertEqual(summary.status, .done)
        XCTAssertEqual(provider.snapshotLoadCount, 1)
        XCTAssertEqual(summary.literal?.text, "literal: {{text}}")
        XCTAssertEqual(summary.rewrite?.text, "rewrite: {{text}}")
        XCTAssertEqual(summary.rewriteZh?.text, "rewriteZh: {{text}}")

        let record = (await store.loadAll()).records.first
        XCTAssertEqual(record?.literalOutput, "literal: {{text}}")
        XCTAssertEqual(record?.rewriteOutput, "rewrite: {{text}}")
        XCTAssertEqual(record?.rewriteZhOutput, "rewriteZh: {{text}}")
        XCTAssertNil(record?.mode)
        XCTAssertEqual(record?.effectiveMode, .all)
    }

    func testRewriteZhModeOnlyRunsThirdRoute() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { _, _, _, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield("zh-only")
                    continuation.finish()
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "t", mode: .rewriteZh)) { _ in }

        XCTAssertNil(summary.literal)
        XCTAssertNil(summary.rewrite)
        XCTAssertEqual(summary.rewriteZh?.text, "zh-only")
        let record = (await store.loadAll()).records.first
        XCTAssertNil(record?.literalOutput)
        XCTAssertNil(record?.rewriteOutput)
        XCTAssertEqual(record?.rewriteZhOutput, "zh-only")
        XCTAssertNil(record?.mode)
        XCTAssertEqual(record?.effectiveMode, .rewriteZh)
    }

    func testAllModeFailuresMergeInFixedOrder() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    let message: String
                    switch route {
                    case .literal: message = "直译失败"
                    case .rewrite: message = "转写失败"
                    case .rewriteZh: message = "中文转写失败"
                    }
                    continuation.finish(throwing: TranslationError.badResponse(message))
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "t", mode: .all)) { _ in }
        XCTAssertEqual(summary.status, .failed)
        let record = (await store.loadAll()).records.first
        XCTAssertEqual(record?.error, "接口返回异常：直译失败；接口返回异常：转写失败；接口返回异常：中文转写失败")
    }

    func testAllModeSingleRouteFailureKeepsOthers() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    if route == .rewriteZh {
                        continuation.finish(throwing: TranslationError.badResponse("只有中文转写失败"))
                    } else {
                        continuation.yield(route.rawValue)
                        continuation.finish()
                    }
                }
            }
        )

        let summary = await workflow.run(request: .init(text: "t", mode: .all)) { _ in }
        XCTAssertEqual(summary.status, .failed)
        XCTAssertEqual(summary.literal?.status, .done)
        XCTAssertEqual(summary.rewrite?.status, .done)
        XCTAssertEqual(summary.rewriteZh?.status, .failed)
        let record = (await store.loadAll()).records.first
        XCTAssertEqual(record?.error, "接口返回异常：只有中文转写失败")
        XCTAssertEqual(record?.literalOutput, "literal")
    }

    func testAllModeEmitsOneRouteFinishedPerRouteAndFinishedAfterHistory() async {
        let provider = TestConfigurationProvider()
        let store = makeStore(provider: provider)
        let events = EventRecorder()
        let workflow = TranslationWorkflow(
            configurationProvider: provider,
            historyStore: store,
            translateStream: { route, _, _, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(route.rawValue)
                    continuation.finish()
                }
            }
        )

        _ = await workflow.run(request: .init(text: "t", mode: .all)) { event in
            await events.append(event)
        }
        let captured = await events.values()
        for route in [TranslationRoute.literal, .rewrite, .rewriteZh] {
            let count = captured.filter {
                if case .routeFinished(let summary) = $0 { return summary.route == route }
                return false
            }.count
            XCTAssertEqual(count, 1, "路由 \(route.rawValue) 应只发出一次 routeFinished")
        }
        guard case .finished(let finalSummary) = captured.last else {
            return XCTFail("finished 必须是最后一个事件")
        }
        XCTAssertEqual(finalSummary.history, .written)
    }

    func testHistoryEncodingOmitsModeForAllAndRewriteZhOnly() async {
        // 约束 ZH-L2：all 与 rewriteZh 记录的 JSON 不出现 mode 键；其余模式写 mode。
        let cases: [(TranslationMode, Bool)] = [
            (.literal, true),
            (.rewrite, true),
            (.both, true),
            (.rewriteZh, false),
            (.all, false)
        ]
        let modeKeyRegex = try! NSRegularExpression(pattern: "\"mode\"\\s*:")
        for (mode, shouldHaveMode) in cases {
            let provider = TestConfigurationProvider()
            let store = makeStore(provider: provider)
            let workflow = TranslationWorkflow(
                configurationProvider: provider,
                historyStore: store,
                translateStream: { route, _, _, _ in
                    AsyncThrowingStream { continuation in
                        continuation.yield(route.rawValue)
                        continuation.finish()
                    }
                }
            )
            _ = await workflow.run(request: .init(text: "t", mode: mode)) { _ in }
            let lines = rawHistoryLines(store: store)
            XCTAssertEqual(lines.count, 1, "模式 \(mode.rawValue) 应写一条记录")
            let line = lines.first ?? ""
            let hasModeKey = modeKeyRegex.firstMatch(
                in: line, range: NSRange(line.startIndex..., in: line)
            ) != nil
            XCTAssertEqual(hasModeKey, shouldHaveMode, "模式 \(mode.rawValue) 的 mode 键存在性不符")
        }
    }

    func testPersistedEffectiveModeSurvivesFailureAndStopWithoutText() async {
        // all 与 rewriteZh 记录不写 mode（ZH-L2），有效模式靠输出字段是否存在推断。
        // 失败或停止的路由没有任何文本时，输出字段必须以空字符串写入，
        // 否则读回后会被推断成 both、单路或 legacy。
        enum Behavior { case failImmediately, hangUntilCancelled }
        let cases: [(TranslationMode, Behavior, HistoryEffectiveMode, String)] = [
            (.all, .failImmediately, .all, "failed"),
            (.all, .hangUntilCancelled, .all, "stopped"),
            (.rewriteZh, .failImmediately, .rewriteZh, "failed"),
            (.rewriteZh, .hangUntilCancelled, .rewriteZh, "stopped")
        ]
        for (mode, behavior, expected, expectedStatus) in cases {
            let provider = TestConfigurationProvider()
            let store = makeStore(provider: provider)
            let workflow = TranslationWorkflow(
                configurationProvider: provider,
                historyStore: store,
                translateStream: { _, _, _, _ in
                    AsyncThrowingStream { continuation in
                        let task = Task {
                            switch behavior {
                            case .failImmediately:
                                continuation.finish(throwing: TranslationError.network("网络失败"))
                            case .hangUntilCancelled:
                                while !Task.isCancelled {
                                    try? await Task.sleep(nanoseconds: 20_000_000)
                                }
                                continuation.finish(throwing: CancellationError())
                            }
                        }
                        continuation.onTermination = { _ in task.cancel() }
                    }
                }
            )
            let run = Task {
                await workflow.run(request: .init(text: "t", mode: mode)) { _ in }
            }
            if behavior == .hangUntilCancelled {
                try? await Task.sleep(nanoseconds: 40_000_000)
                run.cancel()
            }
            _ = await run.value

            // 从文件读回，覆盖编码与解码两端
            let records = (await store.loadAll()).records
            XCTAssertEqual(records.count, 1, "模式 \(mode.rawValue) 应写一条记录")
            XCTAssertNil(records.first?.mode, "模式 \(mode.rawValue) 不写 mode")
            XCTAssertEqual(records.first?.status, expectedStatus)
            XCTAssertEqual(records.first?.effectiveMode, expected, "模式 \(mode.rawValue) 读回后的有效模式不符")
            XCTAssertEqual(records.first?.rewriteZhOutput, "")
        }
    }

    func testConfigurationFailureInAllModeKeepsEffectiveMode() async {
        // 配置不可用时三路都未发起，记录仍应按三路显示
        let provider = TestConfigurationProvider(snapshotError: .keychainUnavailable)
        let store = makeStore(provider: provider)
        let workflow = TranslationWorkflow(configurationProvider: provider, historyStore: store)
        _ = await workflow.run(request: .init(text: "t", mode: .all)) { _ in }
        let records = (await store.loadAll()).records
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.effectiveMode, .all)
    }

    private func rawHistoryLines(store: ProcessSafeHistoryStore) -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: store.historyDirURL, includingPropertiesForKeys: nil
        ) else { return [] }
        var lines: [String] = []
        for url in entries where url.lastPathComponent.hasSuffix(".jsonl") {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            lines.append(contentsOf: content.split(separator: "\n", omittingEmptySubsequences: true).map(String.init))
        }
        return lines
    }

    private func makeStore(provider: TestConfigurationProvider) -> ProcessSafeHistoryStore {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-tests-\(UUID().uuidString)", isDirectory: true)
        let lock = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-locks-\(UUID().uuidString)", isDirectory: true)
        return ProcessSafeHistoryStore(
            configurationProvider: provider,
            historyDirURL: temp,
            lockDirURL: lock
        )
    }
}

private final class TestConfigurationProvider: @unchecked Sendable, TranslationConfigurationProviding {
    private let lock = NSLock()
    private var historyEnabled = true
    private var loadCount = 0
    private let snapshot: TranslationConfigurationSnapshot
    private let snapshotError: ConfigurationProviderError?

    init(
        snapshot: TranslationConfigurationSnapshot = .init(
            apiBaseURL: "https://example.com/v1",
            modelName: "model",
            apiKey: "key",
            maxTokens: 2000,
            literalTemplate: "literal: {{text}}",
            rewriteTemplate: "rewrite: {{text}}",
            rewriteZhTemplate: "rewriteZh: {{text}}"
        ),
        snapshotError: ConfigurationProviderError? = nil
    ) {
        self.snapshot = snapshot
        self.snapshotError = snapshotError
    }

    var snapshotLoadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return loadCount
    }

    var currentSnapshot: TranslationConfigurationSnapshot { snapshot }

    func setHistoryEnabled(_ value: Bool) {
        lock.lock()
        historyEnabled = value
        lock.unlock()
    }

    func loadRequestSnapshot() throws -> TranslationConfigurationSnapshot {
        lock.lock()
        loadCount += 1
        lock.unlock()
        if let snapshotError {
            throw snapshotError
        }
        return snapshot
    }

    func isHistoryEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return historyEnabled
    }

    func deviceID() -> String {
        "12345678-test-device"
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let waiting = continuations
        continuations.removeAll()
        waiting.forEach { $0.resume() }
    }
}

private actor SnapshotObservations {
    struct Value {
        let route: TranslationRoute
        let snapshot: TranslationConfigurationSnapshot
        let configuration: ModelRequestConfiguration
    }

    private var captured: [Value] = []

    func record(
        route: TranslationRoute,
        snapshot: TranslationConfigurationSnapshot,
        configuration: ModelRequestConfiguration
    ) {
        captured.append(.init(route: route, snapshot: snapshot, configuration: configuration))
    }

    func values() -> [Value] { captured }
}

private actor EventRecorder {
    private var events: [TranslationEvent] = []

    func append(_ event: TranslationEvent) {
        events.append(event)
    }

    func values() -> [TranslationEvent] { events }
}

private actor RouteSet {
    private var routes: Set<TranslationRoute> = []

    func insert(_ route: TranslationRoute) {
        routes.insert(route)
    }

    func values() -> Set<TranslationRoute> { routes }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
