import Foundation

/// Cloud translation backends the user can opt into with their own API key.
/// When none is active, the app falls back to the local LLM.
public enum CloudTranslationProvider: String, CaseIterable, Codable, Sendable {
    case openAI
    case google
    case claude

    public var displayName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .google: return "Google"
        case .claude: return "Claude"
        }
    }

    /// Keychain account name used to store this provider's API key.
    public var keychainAccount: String {
        "translation.apiKey.\(rawValue)"
    }

    /// UserDefaults key used to store this provider's model name override.
    public var modelDefaultsKey: String {
        "settings.cloudTranslation.model.\(rawValue)"
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o"
        case .google: return "gemini-2.5-flash"
        case .claude: return "claude-opus-4-8"
        }
    }

    /// Short in-field placeholder hint for the API key (key format only).
    public var apiKeyHint: String {
        switch self {
        case .openAI: return "sk-..."
        case .google: return "AIza..."
        case .claude: return "sk-ant-..."
        }
    }
}
