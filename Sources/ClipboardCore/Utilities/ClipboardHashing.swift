import CryptoKit
import Foundation

public enum ClipboardHashing {
    public static func hash(text: String) -> String {
        hash(data: Data(text.utf8), prefix: "text")
    }

    public static func hash(text: String, formattedTextType: String?, formattedTextData: Data?) -> String {
        var payload = Data(text.utf8)
        if let formattedTextType {
            payload.append(0x00)
            payload.append(Data(formattedTextType.utf8))
        }
        if let formattedTextData {
            payload.append(0x00)
            payload.append(formattedTextData)
        }
        return hash(data: payload, prefix: "text")
    }

    public static func hash(binary: Data, prefix: String) -> String {
        hash(data: binary, prefix: prefix)
    }

    public static func hash(url: URL) -> String {
        hash(data: Data(url.path.utf8), prefix: "file")
    }

    private static func hash(data: Data, prefix: String) -> String {
        var prefixed = Data(prefix.utf8)
        prefixed.append(data)
        let digest = SHA256.hash(data: prefixed)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
