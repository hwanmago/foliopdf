/// Token emitted by `tokenize` from a decoded PDF content stream.
#[derive(Debug, Clone)]
pub struct StreamToken {
    pub raw_bytes: Vec<u8>,
    pub is_operator: bool,
}

impl StreamToken {
    pub fn text(&self) -> String {
        self.raw_bytes.iter().map(|&b| b as char).collect()
    }
}

/// Safe byte-level PDF content-stream lexer handling nested literal strings,
/// escaped backslashes (clamped against truncated streams), hex strings,
/// dictionaries, nested arrays, names, numbers, and operator keywords.
pub fn tokenize(bytes: &[u8]) -> Vec<StreamToken> {
    let mut tokens = Vec::new();
    let mut i = 0;
    let count = bytes.len();

    while i < count {
        let b = bytes[i];
        if is_whitespace(b) {
            i += 1;
            continue;
        }
        // Comment until EOL
        if b == b'%' {
            while i < count && bytes[i] != b'\n' && bytes[i] != b'\r' {
                i += 1;
            }
            continue;
        }
        // Literal string `(...)` with nested parens and clamped backslash escapes
        if b == b'(' {
            let start = i;
            i += 1;
            let mut depth = 1usize;
            while i < count && depth > 0 {
                if bytes[i] == b'\\' {
                    i = (i + 2).min(count);
                    continue;
                }
                if bytes[i] == b'(' {
                    depth += 1;
                } else if bytes[i] == b')' {
                    depth -= 1;
                }
                i += 1;
            }
            tokens.push(StreamToken {
                raw_bytes: bytes[start..i.min(count)].to_vec(),
                is_operator: false,
            });
            continue;
        }
        // Dictionary `<<...>>` or hex string `<...>`
        if b == b'<' {
            let start = i;
            if i + 1 < count && bytes[i + 1] == b'<' {
                i += 2;
                let mut depth = 1usize;
                while i < count && depth > 0 {
                    if i + 1 < count && bytes[i] == b'<' && bytes[i + 1] == b'<' {
                        depth += 1;
                        i += 2;
                    } else if i + 1 < count && bytes[i] == b'>' && bytes[i + 1] == b'>' {
                        depth -= 1;
                        i += 2;
                    } else {
                        i += 1;
                    }
                }
                tokens.push(StreamToken {
                    raw_bytes: bytes[start..i.min(count)].to_vec(),
                    is_operator: false,
                });
            } else {
                i += 1;
                while i < count && bytes[i] != b'>' {
                    i += 1;
                }
                if i < count {
                    i += 1;
                }
                tokens.push(StreamToken {
                    raw_bytes: bytes[start..i.min(count)].to_vec(),
                    is_operator: false,
                });
            }
            continue;
        }
        // Array `[...]` (may contain nested arrays/strings)
        if b == b'[' {
            let start = i;
            i += 1;
            let mut depth = 1usize;
            while i < count && depth > 0 {
                let cur = bytes[i];
                if cur == b'(' {
                    i += 1;
                    let mut p_depth = 1usize;
                    while i < count && p_depth > 0 {
                        if bytes[i] == b'\\' {
                            i = (i + 2).min(count);
                            continue;
                        }
                        if bytes[i] == b'(' {
                            p_depth += 1;
                        } else if bytes[i] == b')' {
                            p_depth -= 1;
                        }
                        i += 1;
                    }
                    continue;
                } else if cur == b'<' {
                    i += 1;
                    while i < count && bytes[i] != b'>' {
                        i += 1;
                    }
                    if i < count {
                        i += 1;
                    }
                    continue;
                } else if cur == b'[' {
                    depth += 1;
                } else if cur == b']' {
                    depth -= 1;
                }
                i += 1;
            }
            tokens.push(StreamToken {
                raw_bytes: bytes[start..i.min(count)].to_vec(),
                is_operator: false,
            });
            continue;
        }
        // Name `/Foo`
        if b == b'/' {
            let start = i;
            i += 1;
            while i < count && !is_whitespace(bytes[i]) && !is_delimiter(bytes[i]) {
                i += 1;
            }
            tokens.push(StreamToken {
                raw_bytes: bytes[start..i].to_vec(),
                is_operator: false,
            });
            continue;
        }
        // Number or operator word
        let start = i;
        while i < count && !is_whitespace(bytes[i]) && !is_delimiter(bytes[i]) {
            i += 1;
        }
        let slice = &bytes[start..i];
        tokens.push(StreamToken {
            raw_bytes: slice.to_vec(),
            is_operator: is_operator_token(slice),
        });
    }

    tokens
}

fn is_operator_token(bytes: &[u8]) -> bool {
    let Some(&first) = bytes.first() else {
        return false;
    };
    if first.is_ascii_digit() || first == b'-' || first == b'+' || first == b'.' {
        return false;
    }
    if bytes == b"true" || bytes == b"false" || bytes == b"null" {
        return false;
    }
    true
}

#[inline]
fn is_whitespace(b: u8) -> bool {
    matches!(b, 0x00 | 0x09 | 0x0A | 0x0C | 0x0D | 0x20)
}

#[inline]
fn is_delimiter(b: u8) -> bool {
    matches!(
        b,
        b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%'
    )
}
