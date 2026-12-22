import Foundation

/// Token emitted by `PDFStreamLexer` from a decoded PDF content stream.
struct PDFStreamToken {
    let rawBytes: [UInt8]
    let isOperator: Bool

    var text: String {
        String(rawBytes.map { Character(UnicodeScalar($0)) })
    }
}

/// Safe byte-level PDF content-stream lexer handling nested literal strings,
/// escaped backslashes (clamped against truncated streams), hex strings,
/// dictionaries, arrays, names, numbers, and operator keywords.
enum PDFStreamLexer {
    static func tokenize(_ bytes: [UInt8]) -> [PDFStreamToken] {
        var tokens: [PDFStreamToken] = []
        var i = 0
        let count = bytes.count

        while i < count {
            let b = bytes[i]
            if isWhitespace(b) {
                i += 1
                continue
            }
            // Comment until EOL
            if b == 0x25 {
                while i < count && bytes[i] != 0x0A && bytes[i] != 0x0D { i += 1 }
                continue
            }
            // Literal string `(...)` with nested parens and clamped backslash escapes
            if b == 0x28 {
                let start = i
                i += 1
                var depth = 1
                while i < count && depth > 0 {
                    if bytes[i] == 0x5C {
                        i = min(i + 2, count)
                        continue
                    }
                    if bytes[i] == 0x28 { depth += 1 }
                    else if bytes[i] == 0x29 { depth -= 1 }
                    i += 1
                }
                tokens.append(PDFStreamToken(rawBytes: Array(bytes[start..<min(i, count)]), isOperator: false))
                continue
            }
            // Dictionary `<<...>>` or hex string `<...>`
            if b == 0x3C {
                let start = i
                if i + 1 < count && bytes[i + 1] == 0x3C {
                    i += 2
                    var depth = 1
                    while i < count && depth > 0 {
                        if i + 1 < count && bytes[i] == 0x3C && bytes[i + 1] == 0x3C {
                            depth += 1
                            i += 2
                        } else if i + 1 < count && bytes[i] == 0x3E && bytes[i + 1] == 0x3E {
                            depth -= 1
                            i += 2
                        } else {
                            i += 1
                        }
                    }
                    tokens.append(PDFStreamToken(rawBytes: Array(bytes[start..<min(i, count)]), isOperator: false))
                } else {
                    i += 1
                    while i < count && bytes[i] != 0x3E { i += 1 }
                    if i < count { i += 1 }
                    tokens.append(PDFStreamToken(rawBytes: Array(bytes[start..<min(i, count)]), isOperator: false))
                }
                continue
            }
            // Array `[...]` (may contain nested arrays/strings)
            if b == 0x5B {
                let start = i
                i += 1
                var depth = 1
                while i < count && depth > 0 {
                    let cur = bytes[i]
                    if cur == 0x28 {
                        i += 1
                        var pDepth = 1
                        while i < count && pDepth > 0 {
                            if bytes[i] == 0x5C { i = min(i + 2, count); continue }
                            if bytes[i] == 0x28 { pDepth += 1 }
                            else if bytes[i] == 0x29 { pDepth -= 1 }
                            i += 1
                        }
                        continue
                    } else if cur == 0x3C {
                        i += 1
                        while i < count && bytes[i] != 0x3E { i += 1 }
                        if i < count { i += 1 }
                        continue
                    } else if cur == 0x5B {
                        depth += 1
                    } else if cur == 0x5D {
                        depth -= 1
                    }
                    i += 1
                }
                tokens.append(PDFStreamToken(rawBytes: Array(bytes[start..<min(i, count)]), isOperator: false))
                continue
            }
            // Name `/Foo`
            if b == 0x2F {
                let start = i
                i += 1
                while i < count && !isWhitespace(bytes[i]) && !isDelimiter(bytes[i]) { i += 1 }
                tokens.append(PDFStreamToken(rawBytes: Array(bytes[start..<i]), isOperator: false))
                continue
            }
            // Number or operator word
            let start = i
            while i < count && !isWhitespace(bytes[i]) && !isDelimiter(bytes[i]) { i += 1 }
            let slice = Array(bytes[start..<i])
            tokens.append(PDFStreamToken(rawBytes: slice, isOperator: isOperatorToken(slice)))
        }
        return tokens
    }

    private static func isOperatorToken(_ bytes: [UInt8]) -> Bool {
        guard let first = bytes.first else { return false }
        if (first >= 0x30 && first <= 0x39) || first == 0x2D || first == 0x2B || first == 0x2E {
            return false
        }
        if bytes == Array("true".utf8) || bytes == Array("false".utf8) || bytes == Array("null".utf8) {
            return false
        }
        return true
    }

    private static func isWhitespace(_ b: UInt8) -> Bool {
        b == 0x00 || b == 0x09 || b == 0x0A || b == 0x0C || b == 0x0D || b == 0x20
    }

    private static func isDelimiter(_ b: UInt8) -> Bool {
        b == 0x28 || b == 0x29 || b == 0x3C || b == 0x3E || b == 0x5B || b == 0x5D || b == 0x7B || b == 0x7D || b == 0x2F || b == 0x25
    }
}
