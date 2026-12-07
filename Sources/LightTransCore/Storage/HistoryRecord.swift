import Foundation

public enum HistoryEffectiveMode: String, Sendable, Equatable {
    case legacy
    case literal
    case rewrite
    case rewriteZh
    case both
    case all
}

public struct HistoryRecord: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let time: String
    public let device: String
    public let model: String
    public let status: String
    public let input: String
    public let mode: TranslationMode?
    public let output: String?
    public let literalOutput: String?
    public let rewriteOutput: String?
    public let rewriteZhOutput: String?
    public let error: String?

    public init(
        id: String,
        time: String,
        device: String,
        model: String,
        status: String,
        input: String,
        mode: TranslationMode? = nil,
        output: String?,
        literalOutput: String?,
        rewriteOutput: String?,
        rewriteZhOutput: String? = nil,
        error: String?
    ) {
        self.id = id
        self.time = time
        self.device = device
        self.status = status
        self.input = input
        self.model = model
        self.mode = mode
        self.output = output
        self.literalOutput = literalOutput
        self.rewriteOutput = rewriteOutput
        self.rewriteZhOutput = rewriteZhOutput
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, device, model, status, input, mode
        case output, literalOutput, rewriteOutput, rewriteZhOutput, error
    }

    // 自定义解码：mode 取值无法识别时按缺失处理，不再使整行失败（设计 8.2）。
    // 其余字段的解码规则不变；未知键被 Codable 忽略。编码仍由编译器合成，
    // 可选字段以 encodeIfPresent 处理，mode 为 nil 时不写该键（约束 ZH-L2）。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        time = try container.decode(String.self, forKey: .time)
        device = try container.decode(String.self, forKey: .device)
        model = try container.decode(String.self, forKey: .model)
        status = try container.decode(String.self, forKey: .status)
        input = try container.decode(String.self, forKey: .input)
        // mode 取未知值时按缺失处理：先取原始字符串，再尝试映射到已知取值
        if let rawMode = try container.decodeIfPresent(String.self, forKey: .mode) {
            mode = TranslationMode(rawValue: rawMode)
        } else {
            mode = nil
        }
        output = try container.decodeIfPresent(String.self, forKey: .output)
        literalOutput = try container.decodeIfPresent(String.self, forKey: .literalOutput)
        rewriteOutput = try container.decodeIfPresent(String.self, forKey: .rewriteOutput)
        rewriteZhOutput = try container.decodeIfPresent(String.self, forKey: .rewriteZhOutput)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    // 有效模式推断顺序见设计 8.2
    public var effectiveMode: HistoryEffectiveMode {
        if let mode {
            switch mode {
            case .literal:
                return .literal
            case .rewrite:
                return .rewrite
            case .rewriteZh:
                return .rewriteZh
            case .both:
                return .both
            case .all:
                return .all
            }
        }
        if literalOutput != nil && rewriteOutput != nil && rewriteZhOutput != nil {
            return .all
        }
        if literalOutput != nil && rewriteOutput != nil {
            return .both
        }
        if literalOutput != nil && rewriteOutput == nil && rewriteZhOutput == nil {
            return .literal
        }
        if rewriteOutput != nil && literalOutput == nil && rewriteZhOutput == nil {
            return .rewrite
        }
        if rewriteZhOutput != nil && literalOutput == nil && rewriteOutput == nil {
            return .rewriteZh
        }
        return .legacy
    }
}

public enum HistoryWriteOutcome: Sendable, Equatable {
    case written
    case disabled
    case failed
}
