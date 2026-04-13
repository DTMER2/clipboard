import ClipboardCore
import Foundation
import Testing

struct ClipboardHashingTests {
    @Test
    func sameTextGeneratesSameHash() {
        let lhs = ClipboardHashing.hash(text: "hello")
        let rhs = ClipboardHashing.hash(text: "hello")
        #expect(lhs == rhs)
    }

    @Test
    func differentPrefixesGenerateDifferentHashes() {
        let data = Data([0x10, 0x20])
        let imageHash = ClipboardHashing.hash(binary: data, prefix: "image")
        let fileHash = ClipboardHashing.hash(binary: data, prefix: "file")
        #expect(imageHash != fileHash)
    }

    @Test
    func fileHashReflectsPath() {
        let hashA = ClipboardHashing.hash(url: URL(fileURLWithPath: "/tmp/a.txt"))
        let hashB = ClipboardHashing.hash(url: URL(fileURLWithPath: "/tmp/b.txt"))
        #expect(hashA != hashB)
    }

    @Test
    func textHashIncludesFormattingPayload() {
        let plain = ClipboardHashing.hash(
            text: "hello",
            formattedTextType: nil,
            formattedTextData: nil
        )
        let rich = ClipboardHashing.hash(
            text: "hello",
            formattedTextType: "public.rtf",
            formattedTextData: Data([0x01, 0x02, 0x03])
        )
        #expect(plain != rich)
    }
}
