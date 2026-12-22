import Foundation

/// Lightweight pure-Swift PDF binary object parser and classic xref table
/// rebuilder for flat normalized PDFs produced by CGPDFContext.
public struct PDFIndirectObject {
    public let number: Int
    public let generation: Int
    public var dictionaryText: String
    public var streamData: Data?
    public var hasStream: Bool
    public var nonStreamBody: Data

    public init(
        number: Int,
        generation: Int,
        dictionaryText: String,
        streamData: Data?,
        hasStream: Bool,
        nonStreamBody: Data
    ) {
        self.number = number
        self.generation = generation
        self.dictionaryText = dictionaryText
        self.streamData = streamData
        self.hasStream = hasStream
        self.nonStreamBody = nonStreamBody
    }
}

public struct PDFParsedDocument {
    public var header: Data
    public var objects: [Int: PDFIndirectObject]
    public var objectOrder: [Int]
    public var trailerDictText: String

    public init(
        header: Data,
        objects: [Int: PDFIndirectObject],
        objectOrder: [Int],
        trailerDictText: String
    ) {
        self.header = header
        self.objects = objects
        self.objectOrder = objectOrder
        self.trailerDictText = trailerDictText
    }
}

public enum PDFContentStreamTokenizer {
    public static func parseDocument(_ data: Data) -> PDFParsedDocument? {
        let bytes = [UInt8](data)
        let byteString = String(bytes.map { Character(UnicodeScalar($0)) })

        let headerEnd = findFirstLineEnd(in: bytes, fallback: min(16, bytes.count))
        var headerData = Data(bytes[0..<headerEnd])
        if headerData.last != 0x0A {
            headerData.append(0x0A)
        }
        // Preserve binary comment line if present.
        if headerEnd < bytes.count && bytes[headerEnd] == 0x25 {
            let binEnd = findFirstLineEnd(in: bytes, from: headerEnd, fallback: headerEnd)
            headerData = Data(bytes[0..<binEnd])
            if headerData.last != 0x0A {
                headerData.append(0x0A)
            }
        }

        guard let trailerDict = extractTrailerDictionary(from: byteString) else {
            return nil
        }

        var objects: [Int: PDFIndirectObject] = [:]
        var order: [Int] = []
        let endObjToken = Array("endobj".utf8)
        let streamToken = Array("stream".utf8)
        let endStreamToken = Array("endstream".utf8)
        let xrefToken = Array("xref".utf8)

        // Sequential object scanner: advances past raw stream payloads so binary data
        // containing `N G obj` never produces bogus parsed objects.
        var cursor = headerData.count
        let total = bytes.count
        while cursor < total {
            // Skip whitespace / comments
            while cursor < total && (bytes[cursor] == 0x20 || bytes[cursor] == 0x09 || bytes[cursor] == 0x0A || bytes[cursor] == 0x0D || bytes[cursor] == 0x0C || bytes[cursor] == 0x00) {
                cursor += 1
            }
            if cursor >= total { break }
            if bytes[cursor] == 0x25 {
                while cursor < total && bytes[cursor] != 0x0A && bytes[cursor] != 0x0D { cursor += 1 }
                continue
            }
            if cursor + xrefToken.count <= total && matches(bytes, xrefToken, at: cursor) {
                break
            }
            if let (objNum, genNum, bodyStart) = parseObjectHeader(bytes: bytes, at: cursor) {
                let (parsed, nextCursor) = parseObjectBodyWithEnd(
                    bytes: bytes,
                    bodyStart: bodyStart,
                    objNum: objNum,
                    genNum: genNum,
                    endObjToken: endObjToken,
                    streamToken: streamToken,
                    endStreamToken: endStreamToken
                )
                if let parsed {
                    if objects[objNum] == nil {
                        order.append(objNum)
                    }
                    objects[objNum] = parsed
                }
                cursor = max(nextCursor, bodyStart + 1)
                continue
            }
            while cursor < total && bytes[cursor] != 0x0A && bytes[cursor] != 0x0D { cursor += 1 }
        }

        return PDFParsedDocument(
            header: headerData,
            objects: objects,
            objectOrder: order,
            trailerDictText: trailerDict
        )
    }

    public static func nextAvailableObjectNumber(in doc: PDFParsedDocument) -> Int {
        (doc.objectOrder.max() ?? 0) + 1
    }

    public static func appendObject(_ obj: PDFIndirectObject, to doc: inout PDFParsedDocument) {
        if doc.objects[obj.number] == nil {
            doc.objectOrder.append(obj.number)
        }
        doc.objects[obj.number] = obj
    }

    public static func addingXObjectEntry(name: String, refNum: Int, inResourcesDict resourcesDict: String) -> String {
        let entry = " /\(name) \(refNum) 0 R "
        if let inlineXObj = extractInlineDictionary(afterKey: "/XObject", in: resourcesDict),
           let closeRange = inlineXObj.range(of: ">>", options: .backwards) {
            var updated = inlineXObj
            updated.insert(contentsOf: entry, at: closeRange.lowerBound)
            return resourcesDict.replacingOccurrences(of: inlineXObj, with: updated)
        }
        if let closeRange = resourcesDict.range(of: ">>", options: .backwards) {
            var updated = resourcesDict
            updated.insert(contentsOf: " /XObject <<\(entry)>> ", at: closeRange.lowerBound)
            return updated
        }
        return resourcesDict
    }

    public static func serializeDocument(_ doc: PDFParsedDocument) -> Data {
        var out = doc.header
        var offsets: [Int: Int] = [:]
        let maxObj = doc.objectOrder.max() ?? 0

        for objNum in doc.objectOrder {
            guard let obj = doc.objects[objNum] else { continue }
            offsets[objNum] = out.count
            out.append(contentsOf: "\(obj.number) \(obj.generation) obj\n".utf8)
            if obj.hasStream, let streamBytes = obj.streamData {
                let updatedDict = replacingLength(in: obj.dictionaryText, with: streamBytes.count)
                out.append(contentsOf: updatedDict.utf8)
                out.append(contentsOf: "\nstream\n".utf8)
                out.append(streamBytes)
                out.append(contentsOf: "\nendstream\nendobj\n".utf8)
            } else {
                out.append(obj.nonStreamBody)
                if out.last != 0x0A {
                    out.append(0x0A)
                }
                out.append(contentsOf: "endobj\n".utf8)
            }
        }

        let xrefOffset = out.count
        let tableSize = maxObj + 1
        out.append(contentsOf: "xref\n0 \(tableSize)\n".utf8)
        out.append(contentsOf: "0000000000 65535 f \n".utf8)
        for index in 1..<tableSize {
            if let offset = offsets[index] {
                let line = String(format: "%010d 00000 n \n", offset)
                out.append(contentsOf: line.utf8)
            } else {
                out.append(contentsOf: "0000000000 65535 f \n".utf8)
            }
        }

        let trailer = updatingTrailerSize(doc.trailerDictText, size: tableSize)
        out.append(contentsOf: "trailer\n\(trailer)\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8)
        return out
    }

    public static func decodeStreamData(of obj: PDFIndirectObject) -> Data? {
        guard let raw = obj.streamData else { return nil }
        guard let filters = parseFilterNames(in: obj.dictionaryText) else {
            return raw
        }
        if filters.isEmpty { return raw }
        if filters.count == 1 && filters[0] == "FlateDecode" {
            // Reject /DecodeParms predictors we don't implement rather than silently mis-decoding.
            if obj.dictionaryText.contains("/Predictor") { return nil }
            return PDFBinaryCodec.inflateZlib(raw)
        }
        return nil
    }

    public static func encodeStreamData(_ plain: Data, for obj: inout PDFIndirectObject) {
        let filters = parseFilterNames(in: obj.dictionaryText) ?? []
        if filters.count == 1 && filters[0] == "FlateDecode",
           !obj.dictionaryText.contains("/Predictor"),
           let compressed = PDFBinaryCodec.deflateZlib(plain) {
            obj.streamData = compressed
        } else {
            obj.dictionaryText = removingFilterKey(in: obj.dictionaryText)
            obj.streamData = plain
        }
        obj.dictionaryText = replacingLength(in: obj.dictionaryText, with: obj.streamData?.count ?? 0)
    }

    private static func parseFilterNames(in dict: String) -> [String]? {
        let range = NSRange(location: 0, length: dict.utf16.count)
        if let arrRegex = try? NSRegularExpression(pattern: #"/Filter\s*\[([^\]]*)\]"#, options: []),
           let match = arrRegex.firstMatch(in: dict, options: [], range: range),
           let inner = substring(dict, nsRange: match.range(at: 1)) {
            let nameRegex = try? NSRegularExpression(pattern: #"/([A-Za-z0-9_]+)"#, options: [])
            let innerRange = NSRange(location: 0, length: inner.utf16.count)
            return nameRegex?.matches(in: inner, options: [], range: innerRange).compactMap {
                substring(inner, nsRange: $0.range(at: 1))
            } ?? []
        }
        if let singleRegex = try? NSRegularExpression(pattern: #"/Filter\s*/([A-Za-z0-9_]+)"#, options: []),
           let match = singleRegex.firstMatch(in: dict, options: [], range: range),
           let name = substring(dict, nsRange: match.range(at: 1)) {
            return [name]
        }
        return nil
    }

    public static func extractFirstRef(afterKey key: String, in dict: String) -> Int? {
        let pattern = NSRegularExpression.escapedPattern(for: key) + #"\s+(\d+)\s+\d+\s+R"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(location: 0, length: dict.utf16.count)
        guard let match = regex.firstMatch(in: dict, options: [], range: range),
              let str = substring(dict, nsRange: match.range(at: 1)) else {
            return nil
        }
        return Int(str)
    }

    public static func extractAllRefs(in text: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"(\d+)\s+\d+\s+R"#, options: []) else { return [] }
        let range = NSRange(location: 0, length: text.utf16.count)
        return regex.matches(in: text, options: [], range: range).compactMap {
            substring(text, nsRange: $0.range(at: 1)).flatMap(Int.init)
        }
    }

    public static func extractInlineDictionary(afterKey key: String, in dict: String) -> String? {
        guard let keyRange = dict.range(of: key) else { return nil }
        let after = dict[keyRange.upperBound...]
        guard let start = after.range(of: "<<")?.lowerBound else { return nil }
        var depth = 0
        var idx = start
        while idx < dict.endIndex {
            let next = dict.index(after: idx)
            if next < dict.endIndex {
                if dict[idx] == "<" && dict[next] == "<" {
                    depth += 1
                    idx = dict.index(after: next)
                    continue
                }
                if dict[idx] == ">" && dict[next] == ">" {
                    depth -= 1
                    if depth == 0 {
                        let end = dict.index(after: next)
                        return String(dict[start..<end])
                    }
                    idx = dict.index(after: next)
                    continue
                }
            }
            idx = next
        }
        return nil
    }

    public static func extractNumberArray(afterKey key: String, in dict: String) -> [Double]? {
        let pattern = NSRegularExpression.escapedPattern(for: key) + #"\s*\[\s*([^\]]+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(location: 0, length: dict.utf16.count)
        guard let match = regex.firstMatch(in: dict, options: [], range: range),
              let inner = substring(dict, nsRange: match.range(at: 1)) else {
            return nil
        }
        let values = inner.split(whereSeparator: { $0.isWhitespace }).compactMap { Double($0) }
        return values.isEmpty ? nil : values
    }

    private static func parseObjectHeader(bytes: [UInt8], at start: Int) -> (Int, Int, Int)? {
        var i = start
        let total = bytes.count
        guard i < total && bytes[i] >= 0x30 && bytes[i] <= 0x39 else { return nil }
        var objNum = 0
        while i < total && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
            objNum = objNum * 10 + Int(bytes[i] - 0x30)
            i += 1
        }
        guard i < total && isPDFDelimiterOrSpace(bytes[i]) else { return nil }
        while i < total && isPDFDelimiterOrSpace(bytes[i]) { i += 1 }
        guard i < total && bytes[i] >= 0x30 && bytes[i] <= 0x39 else { return nil }
        var genNum = 0
        while i < total && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
            genNum = genNum * 10 + Int(bytes[i] - 0x30)
            i += 1
        }
        guard i < total && isPDFDelimiterOrSpace(bytes[i]) else { return nil }
        while i < total && isPDFDelimiterOrSpace(bytes[i]) { i += 1 }
        guard i + 3 <= total,
              bytes[i] == 0x6F, bytes[i + 1] == 0x62, bytes[i + 2] == 0x6A,
              (i + 3 == total || isPDFDelimiterOrSpace(bytes[i + 3])) else {
            return nil
        }
        var bodyStart = i + 3
        while bodyStart < total && (bytes[bodyStart] == 0x20 || bytes[bodyStart] == 0x09 || bytes[bodyStart] == 0x0D || bytes[bodyStart] == 0x0A) {
            bodyStart += 1
        }
        return (objNum, genNum, bodyStart)
    }

    private static func parseObjectBodyWithEnd(
        bytes: [UInt8],
        bodyStart: Int,
        objNum: Int,
        genNum: Int,
        endObjToken: [UInt8],
        streamToken: [UInt8],
        endStreamToken: [UInt8]
    ) -> (PDFIndirectObject?, Int) {
        guard let streamPos = findSubsequence(bytes, streamToken, from: bodyStart, stopBefore: endObjToken) else {
            guard let endObjPos = findSubsequence(bytes, endObjToken, from: bodyStart) else { return (nil, bodyStart + 1) }
            let rawBody = trimTrailingWhitespace(bytes[bodyStart..<endObjPos])
            let dictText = String(rawBody.map { Character(UnicodeScalar($0)) })
            let obj = PDFIndirectObject(
                number: objNum,
                generation: genNum,
                dictionaryText: dictText,
                streamData: nil,
                hasStream: false,
                nonStreamBody: Data(rawBody)
            )
            return (obj, endObjPos + endObjToken.count)
        }

        let dictSlice = trimTrailingWhitespace(bytes[bodyStart..<streamPos])
        let dictText = String(dictSlice.map { Character(UnicodeScalar($0)) })
        var dataStart = streamPos + streamToken.count
        if dataStart < bytes.count && bytes[dataStart] == 0x0D { dataStart += 1 }
        if dataStart < bytes.count && bytes[dataStart] == 0x0A { dataStart += 1 }

        var dataEnd: Int?
        var afterStream = dataStart
        if let declaredLength = extractDirectLength(in: dictText),
           dataStart + declaredLength <= bytes.count {
            var probe = dataStart + declaredLength
            while probe < bytes.count && (bytes[probe] == 0x0D || bytes[probe] == 0x0A || bytes[probe] == 0x20) {
                probe += 1
            }
            if probe + endStreamToken.count <= bytes.count && matches(bytes, endStreamToken, at: probe) {
                dataEnd = dataStart + declaredLength
                afterStream = probe + endStreamToken.count
            }
        }
        if dataEnd == nil, let foundEnd = findSubsequence(bytes, endStreamToken, from: dataStart) {
            var end = foundEnd
            if end > dataStart && bytes[end - 1] == 0x0A { end -= 1 }
            if end > dataStart && bytes[end - 1] == 0x0D { end -= 1 }
            dataEnd = end
            afterStream = foundEnd + endStreamToken.count
        }
        guard let resolvedEnd = dataEnd, resolvedEnd >= dataStart else {
            return (nil, bodyStart + 1)
        }
        let endObjPos = findSubsequence(bytes, endObjToken, from: afterStream)
        let nextCursor = endObjPos.map { $0 + endObjToken.count } ?? afterStream

        let obj = PDFIndirectObject(
            number: objNum,
            generation: genNum,
            dictionaryText: dictText,
            streamData: Data(bytes[dataStart..<resolvedEnd]),
            hasStream: true,
            nonStreamBody: Data()
        )
        return (obj, nextCursor)
    }

    private static func extractDirectLength(in dict: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"/Length\s+(\d+)(?!\s+\d+\s+R)"#, options: []) else {
            return nil
        }
        let range = NSRange(location: 0, length: dict.utf16.count)
        guard let match = regex.firstMatch(in: dict, options: [], range: range),
              let str = substring(dict, nsRange: match.range(at: 1)) else {
            return nil
        }
        return Int(str)
    }

    private static func replacingLength(in dict: String, with length: Int) -> String {
        if let regex = try? NSRegularExpression(pattern: #"/Length\s+\d+(?:\s+\d+\s+R)?"#, options: []) {
            let range = NSRange(location: 0, length: dict.utf16.count)
            if regex.firstMatch(in: dict, options: [], range: range) != nil {
                return regex.stringByReplacingMatches(in: dict, options: [], range: range, withTemplate: "/Length \(length)")
            }
        }
        if let closeRange = dict.range(of: ">>", options: .backwards) {
            var copy = dict
            copy.insert(contentsOf: " /Length \(length) ", at: closeRange.lowerBound)
            return copy
        }
        return dict
    }

    private static func removingFilterKey(in dict: String) -> String {
        let patterns = [
            #"/Filter\s*\[[^\]]*\]"#,
            #"/Filter\s*/[A-Za-z0-9_]+"#
        ]
        var result = dict
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(location: 0, length: result.utf16.count)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return result
    }

    private static func updatingTrailerSize(_ dict: String, size: Int) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"/Size\s+\d+"#, options: []) else { return dict }
        let range = NSRange(location: 0, length: dict.utf16.count)
        return regex.stringByReplacingMatches(in: dict, options: [], range: range, withTemplate: "/Size \(size)")
    }

    private static func extractTrailerDictionary(from text: String) -> String? {
        guard let trailerRange = text.range(of: "trailer", options: .backwards) else { return nil }
        let tail = String(text[trailerRange.upperBound...])
        guard let start = tail.range(of: "<<")?.lowerBound else { return nil }
        var depth = 0
        var idx = start
        while idx < tail.endIndex {
            let next = tail.index(after: idx)
            if next < tail.endIndex {
                if tail[idx] == "<" && tail[next] == "<" {
                    depth += 1
                    idx = tail.index(after: next)
                    continue
                }
                if tail[idx] == ">" && tail[next] == ">" {
                    depth -= 1
                    if depth == 0 {
                        return String(tail[start..<tail.index(after: next)])
                    }
                    idx = tail.index(after: next)
                    continue
                }
            }
            idx = next
        }
        return nil
    }

    private static func findFirstLineEnd(in bytes: [UInt8], from start: Int = 0, fallback: Int) -> Int {
        for i in start..<bytes.count {
            if bytes[i] == 0x0A { return i + 1 }
            if bytes[i] == 0x0D {
                return (i + 1 < bytes.count && bytes[i + 1] == 0x0A) ? i + 2 : i + 1
            }
        }
        return fallback
    }

    private static func findSubsequence(
        _ haystack: [UInt8],
        _ needle: [UInt8],
        from start: Int,
        stopBefore: [UInt8]? = nil
    ) -> Int? {
        guard !needle.isEmpty, start + needle.count <= haystack.count else { return nil }
        let limit = haystack.count - needle.count
        var i = start
        while i <= limit {
            if let stop = stopBefore, i + stop.count <= haystack.count, matches(haystack, stop, at: i) {
                return nil
            }
            if matches(haystack, needle, at: i) {
                // Ensure `stream` is not preceded by `end` (i.e., avoid matching `endstream`).
                if needle.count == 6 && needle[0] == 0x73 && i >= 3 && haystack[i - 3] == 0x65 && haystack[i - 2] == 0x6E && haystack[i - 1] == 0x64 {
                    i += 1
                    continue
                }
                // Ensure keyword boundary after `stream` or `obj`
                let after = i + needle.count
                if after < haystack.count && !isPDFDelimiterOrSpace(haystack[after]) && needle != Array("endobj".utf8) && needle != Array("endstream".utf8) {
                    i += 1
                    continue
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func matches(_ haystack: [UInt8], _ needle: [UInt8], at index: Int) -> Bool {
        for offset in 0..<needle.count {
            if haystack[index + offset] != needle[offset] { return false }
        }
        return true
    }

    private static func isPDFDelimiterOrSpace(_ byte: UInt8) -> Bool {
        byte == 0x0A || byte == 0x0D || byte == 0x20 || byte == 0x09 || byte == 0x00 || byte == 0x0C
    }

    private static func trimTrailingWhitespace(_ slice: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var end = slice.endIndex
        while end > slice.startIndex && isPDFDelimiterOrSpace(slice[end - 1]) {
            end -= 1
        }
        return slice[slice.startIndex..<end]
    }

    private static func substring(_ string: String, nsRange: NSRange) -> String? {
        guard let range = Range(nsRange, in: string) else { return nil }
        return String(string[range])
    }
}
