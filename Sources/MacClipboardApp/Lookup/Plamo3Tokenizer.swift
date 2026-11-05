#if arch(arm64) && canImport(MLXLLM)
import Foundation
import MLXLMCommon

// Built with PLaMo (PLaMo Community License; see XcodeSupport/AppStore/AdditionalNotices).
// Port of tokenization_plamo.py (Plamo3Tokenizer): a Unigram tokenizer over
// tokenizer.jsonl with byte fallback. Also builds PFML3 translation prompts,
// matching the model's chat_template.jinja for the options the app uses.

enum Plamo3TokenizerError: LocalizedError {
    case invalidVocabulary
    case missingTargetLanguage
    case invalidMessages
    case reservedToken

    var errorDescription: String? {
        switch self {
        case .invalidVocabulary:
            return "tokenizer.jsonl is not a valid PLaMo vocabulary."
        case .missingTargetLanguage:
            return "PLaMo translation requires a target language."
        case .invalidMessages:
            return "PLaMo translation expects alternating source and translation messages ending with the source."
        case .reservedToken:
            return "The selected text contains reserved PLaMo tokens (<|plamo:...|>)."
        }
    }
}

struct Plamo3Tokenizer: MLXLMCommon.Tokenizer {
    static let vocabularyFileName = "tokenizer.jsonl"

    private static let bos = "<|plamo:bos|>"
    private static let unknown = "<|plamo:unk|>"
    private static let reservedPrefix = "<|plamo:"
    /// Tokens transformers splits out before Unigram tokenization (added_tokens_decoder).
    private static let addedTokens = [unknown, bos, "<|plamo:eos|>", "<|plamo:pad|>", "<|plamo:tag|>"]

    private final class Storage: Sendable {
        let pieces: [String]
        let tokenIDs: [String: Int]
        let byteTokenIDs: [Int]
        let specialIDs: Set<Int>
        // Trie over Unicode scalars: key = node << 32 | scalar.
        let children: [UInt64: Int32]
        let nodeTokenIDs: [Int32]
        let nodeScores: [Int64]
        let breakAroundSpaces: Int?
        let breakAroundRepeats: Int?

        init(
            pieces: [String], tokenIDs: [String: Int], byteTokenIDs: [Int], specialIDs: Set<Int>,
            children: [UInt64: Int32], nodeTokenIDs: [Int32], nodeScores: [Int64],
            breakAroundSpaces: Int?, breakAroundRepeats: Int?
        ) {
            self.pieces = pieces
            self.tokenIDs = tokenIDs
            self.byteTokenIDs = byteTokenIDs
            self.specialIDs = specialIDs
            self.children = children
            self.nodeTokenIDs = nodeTokenIDs
            self.nodeScores = nodeScores
            self.breakAroundSpaces = breakAroundSpaces
            self.breakAroundRepeats = breakAroundRepeats
        }
    }

    private static let boundary = Unicode.Scalar(0xEE00)!
    private static let boundaryTokenID: Int32 = 10_000_000
    private static let invalidScore: Int64 = -20_000_000
    private static let unknownScore: Int64 = -10_000_000

    private let storage: Storage

    static func isAvailable(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(vocabularyFileName).path)
    }

    init(directory: URL) throws {
        let data = try Data(contentsOf: directory.appendingPathComponent(Self.vocabularyFileName))
        var config: [String: Any] = [:]
        if let configData = try? Data(contentsOf: directory.appendingPathComponent("tokenizer_config.json")),
           let decoded = try? JSONSerialization.jsonObject(with: configData) as? [String: Any] {
            config = decoded
        }
        // Parse every line at once by turning the JSON lines into one JSON array.
        let lines = data.split(separator: UInt8(ascii: "\n")).filter { !$0.allSatisfy { $0 == 13 || $0 == 32 } }
        var joined = Data("[".utf8)
        for (index, line) in lines.enumerated() {
            if index > 0 { joined.append(UInt8(ascii: ",")) }
            joined.append(line)
        }
        joined.append(UInt8(ascii: "]"))
        guard let rows = try JSONSerialization.jsonObject(with: joined) as? [[Any]] else {
            throw Plamo3TokenizerError.invalidVocabulary
        }

        var pieces: [String] = []
        pieces.reserveCapacity(rows.count)
        var tokenIDs: [String: Int] = [:]
        var byteTokenIDs = [Int](repeating: -1, count: 256)
        var trieTokens: [String: (id: Int32, score: Int64)] = [:]
        for (id, row) in rows.enumerated() {
            guard let piece = row.first as? String, row.count >= 2, let score = (row[1] as? NSNumber)?.doubleValue else {
                throw Plamo3TokenizerError.invalidVocabulary
            }
            pieces.append(piece)
            tokenIDs[piece] = id
            if row.count > 2, row[2] as? String == "BYTE" {
                guard piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">"),
                      let byte = Int(piece.dropFirst(3).prefix(2), radix: 16) else {
                    throw Plamo3TokenizerError.invalidVocabulary
                }
                byteTokenIDs[byte] = id
                continue
            }
            let scaled = (score * 1e4).rounded(.toNearestOrEven)
            trieTokens[piece] = (Int32(id), scaled.isFinite ? Int64(scaled) : Self.invalidScore)
        }
        guard !byteTokenIDs.contains(-1) else { throw Plamo3TokenizerError.invalidVocabulary }
        trieTokens[String(Character(Self.boundary))] = (Self.boundaryTokenID, 0)

        var children: [UInt64: Int32] = [:]
        children.reserveCapacity(trieTokens.count * 4)
        var nodeTokenIDs: [Int32] = [-1]
        var nodeScores: [Int64] = [0]
        for (piece, token) in trieTokens {
            var node: Int32 = 0
            for scalar in piece.unicodeScalars {
                let key = UInt64(UInt32(node)) << 32 | UInt64(scalar.value)
                if let next = children[key] {
                    node = next
                } else {
                    let next = Int32(nodeTokenIDs.count)
                    children[key] = next
                    nodeTokenIDs.append(-1)
                    nodeScores.append(0)
                    node = next
                }
            }
            nodeTokenIDs[Int(node)] = token.id
            nodeScores[Int(node)] = token.score
        }

        storage = Storage(
            pieces: pieces,
            tokenIDs: tokenIDs,
            byteTokenIDs: byteTokenIDs,
            specialIDs: Set(Self.addedTokens.compactMap { tokenIDs[$0] }),
            children: children,
            nodeTokenIDs: nodeTokenIDs,
            nodeScores: nodeScores,
            breakAroundSpaces: config["break_around_consecutive_spaces_threshold"] as? Int,
            breakAroundRepeats: config["break_around_repeated_chars_threshold"] as? Int
        )
    }

    var bosToken: String? { Self.bos }
    // tokenizer_config.json declares bos as eos; generation stops via generation_config.json ids.
    var eosToken: String? { Self.bos }
    var unknownToken: String? { Self.unknown }

    func convertTokenToId(_ token: String) -> Int? { storage.tokenIDs[token] }

    func convertIdToToken(_ id: Int) -> String? {
        storage.pieces.indices.contains(id) ? storage.pieces[id] : nil
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        var ids: [Int] = []
        if addSpecialTokens, let bos = storage.tokenIDs[Self.bos] { ids.append(bos) }
        // Like transformers, split out added special tokens before Unigram tokenization.
        var segment = Substring(text)
        while let (range, token) = firstAddedToken(in: segment) {
            ids += encodeSegment(segment[..<range.lowerBound])
            if let id = storage.tokenIDs[token] { ids.append(id) }
            segment = segment[range.upperBound...]
        }
        ids += encodeSegment(segment)
        return ids
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        var bytes: [UInt8] = []
        for id in tokenIds {
            guard storage.pieces.indices.contains(id) else { continue }
            if skipSpecialTokens && storage.specialIDs.contains(id) { continue }
            let piece = storage.pieces[id]
            if piece.hasPrefix("<0x"), let byte = UInt8(piece.dropFirst(3).prefix(2), radix: 16) {
                bytes.append(byte)
            } else {
                bytes.append(contentsOf: piece.utf8)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Builds a PFML3 prompt. additionalContext: target_lang (required), source_lang, context, form.
    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        guard let target = additionalContext?["target_lang"] as? String, !target.isEmpty else {
            throw Plamo3TokenizerError.missingTargetLanguage
        }
        let sourceLanguage = additionalContext?["source_lang"] as? String
        let contents: [String] = try messages.enumerated().map { index, message in
            let expectedRole = index.isMultiple(of: 2) ? "user" : "assistant"
            guard message["role"] as? String == expectedRole,
                  let content = message["content"] as? String,
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Plamo3TokenizerError.invalidMessages
            }
            guard !content.contains(Self.reservedPrefix) else { throw Plamo3TokenizerError.reservedToken }
            return content
        }
        guard contents.count % 2 == 1 else { throw Plamo3TokenizerError.invalidMessages }

        func input() -> String {
            "<|plamo:tag|>input" + (sourceLanguage.map { "<|plamo:key|>lang<|plamo:val|>" + $0 } ?? "")
        }
        var prompt = Self.bos + "<|plamo:tag|>dataset<|plamo:msg|>translation"
        if let context = additionalContext?["context"] as? String, !context.isEmpty {
            guard !context.contains(Self.reservedPrefix) else { throw Plamo3TokenizerError.reservedToken }
            prompt += "<|plamo:tag|>context<|plamo:msg|>" + context
        }
        for (index, content) in contents.dropLast().enumerated() {
            prompt += index.isMultiple(of: 2) ? input() : "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>" + target
            prompt += "<|plamo:msg|>" + content
        }
        prompt += input() + "<|plamo:msg|>" + contents[contents.count - 1]
        prompt += "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>" + target
        if let form = additionalContext?["form"] as? String, target == "ja", ["polite", "plain"].contains(form) {
            prompt += "<|plamo:key|>form<|plamo:val|>" + form
        }
        prompt += "<|plamo:msg|>"
        return encode(text: prompt, addSpecialTokens: false)
    }

    // MARK: - Unigram encoding

    private func firstAddedToken(in text: Substring) -> (Range<Substring.Index>, String)? {
        guard let start = text.range(of: Self.reservedPrefix) else { return nil }
        var searchStart = start.lowerBound
        while searchStart < text.endIndex {
            let rest = text[searchStart...]
            for token in Self.addedTokens where rest.hasPrefix(token) {
                return (searchStart ..< rest.index(searchStart, offsetBy: token.count), token)
            }
            guard let next = text[text.index(after: searchStart)...].range(of: Self.reservedPrefix) else { return nil }
            searchStart = next.lowerBound
        }
        return nil
    }

    private func encodeSegment(_ text: Substring) -> [Int] {
        guard !text.isEmpty else { return [] }
        let data = insertRepeatBoundaries(insertReservedTokenBoundaries(Array(text.unicodeScalars)))
        let count = data.count
        var best = [Int64](repeating: 1 << 60, count: count + 1)
        best[count] = 0
        var pathLength = [Int](repeating: 0, count: count + 1)
        var pathToken = [Int32](repeating: -1, count: count + 1)
        var matches: [(length: Int, node: Int32)] = []

        for position in stride(from: count - 1, through: 0, by: -1) {
            matches.removeAll(keepingCapacity: true)
            var node: Int32 = 0
            var cursor = position
            while cursor < count,
                  let next = storage.children[UInt64(UInt32(node)) << 32 | UInt64(data[cursor].value)] {
                node = next
                cursor += 1
                if storage.nodeTokenIDs[Int(node)] >= 0 { matches.append((cursor - position, node)) }
            }
            // Longest piece wins ties, as in the Python table order.
            for match in matches.reversed() {
                let score = storage.nodeScores[Int(match.node)]
                guard score > Self.invalidScore else { continue }
                let candidate = best[position + match.length] - score
                if candidate < best[position] {
                    best[position] = candidate
                    pathLength[position] = match.length
                    pathToken[position] = storage.nodeTokenIDs[Int(match.node)]
                }
            }
            let unknown = best[position + 1] - Self.unknownScore
            if unknown < best[position] {
                best[position] = unknown
                pathLength[position] = 1
                pathToken[position] = -1
            }
        }

        var ids: [Int] = []
        var position = 0
        while position < count {
            let token = pathToken[position]
            if token == Self.boundaryTokenID {
                // Boundary markers are not emitted.
            } else if token >= 0 {
                ids.append(Int(token))
            } else {
                for byte in String(Character(data[position])).utf8 {
                    ids.append(storage.byteTokenIDs[Int(byte)])
                }
            }
            position += max(1, pathLength[position])
        }
        return ids
    }

    /// Python: re.sub(r"(<\|plamo:[^|\s]{,64}\|>)", BOUNDARY + r"\1" + BOUNDARY, text)
    private func insertReservedTokenBoundaries(_ data: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let prefix = Array(Self.reservedPrefix.unicodeScalars)
        var output: [Unicode.Scalar] = []
        output.reserveCapacity(data.count)
        var index = 0
        while index < data.count {
            if data.count - index >= prefix.count + 2, Array(data[index ..< index + prefix.count]) == prefix {
                var end = index + prefix.count
                var length = 0
                while end < data.count, length < 64, data[end] != "|", !Self.isPythonWhitespace(data[end]) {
                    end += 1
                    length += 1
                }
                if end + 1 < data.count, data[end] == "|", data[end + 1] == ">" {
                    output.append(Self.boundary)
                    output.append(contentsOf: data[index ... end + 1])
                    output.append(Self.boundary)
                    index = end + 2
                    continue
                }
            }
            output.append(data[index])
            index += 1
        }
        return output
    }

    /// Python: re.sub(r"((.)\2{N-1,}| {M,})", BOUNDARY + r"\1" + BOUNDARY, text)
    private func insertRepeatBoundaries(_ data: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard storage.breakAroundRepeats != nil || storage.breakAroundSpaces != nil else { return data }
        var output: [Unicode.Scalar] = []
        output.reserveCapacity(data.count)
        var index = 0
        while index < data.count {
            let scalar = data[index]
            var end = index + 1
            while end < data.count, data[end] == scalar { end += 1 }
            let length = end - index
            let repeated = storage.breakAroundRepeats.map { scalar != "\n" && length >= $0 } ?? false
            let spaces = storage.breakAroundSpaces.map { scalar == " " && length >= $0 } ?? false
            if repeated || spaces {
                output.append(Self.boundary)
                output.append(contentsOf: data[index ..< end])
                output.append(Self.boundary)
            } else {
                output.append(contentsOf: data[index ..< end])
            }
            index = end
        }
        return output
    }

    private static func isPythonWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C ... 0x1F).contains(scalar.value)
    }
}
#endif
