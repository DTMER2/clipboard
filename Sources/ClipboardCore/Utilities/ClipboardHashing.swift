import CryptoKit
import Foundation

public enum ClipboardHashing {
    public static func hash(text: String) -> String {
        var hasher = SHA256()
        update(&hasher, string: "text")
        update(&hasher, string: text)
        return finalize(hasher)
    }

    public static func hash(text: String, formattedTextType: String?, formattedTextData: Data?) -> String {
        var hasher = SHA256()
        update(&hasher, string: "text")
        update(&hasher, string: text)
        if let formattedTextType {
            updateSeparator(&hasher)
            update(&hasher, string: formattedTextType)
        }
        if let formattedTextData {
            updateSeparator(&hasher)
            hasher.update(data: formattedTextData)
        }
        return finalize(hasher)
    }

    public static func hash(binary: Data, prefix: String) -> String {
        var hasher = SHA256()
        update(&hasher, string: prefix)
        hasher.update(data: binary)
        return finalize(hasher)
    }

    public static func hash(url: URL) -> String {
        var hasher = SHA256()
        update(&hasher, string: "file")
        update(&hasher, string: url.path)
        return finalize(hasher)
    }

    private static func update(_ hasher: inout SHA256, string: String) {
        hasher.update(data: Data(string.utf8))
    }

    private static func updateSeparator(_ hasher: inout SHA256) {
        hasher.update(data: [0x00])
    }

    private static func finalize(_ hasher: SHA256) -> String {
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
