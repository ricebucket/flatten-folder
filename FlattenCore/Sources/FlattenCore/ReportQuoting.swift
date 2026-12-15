/// How the report and messages write a name or path: as it is, unless something in it could be
/// misread by a person or a script; then in straight double quotes with escapes, the way git
/// shows such file names.
///
/// A name shown as it is never contains two spaces in a row, so two spaces can separate the
/// fields of a report line.
public enum ReportQuoting {
    /// A name or path as one field of a report line: as it is, or quoted.
    public static func field(_ name: String) -> String {
        needsQuotes(name) ? quoted(name) : name
    }

    /// A name inside a sentence: “name”, or quoted like a field when it needs quotes.
    public static func inline(_ name: String) -> String {
        needsQuotes(name) ? quoted(name) : "“" + name + "”"
    }

    /// True if `name` holds anything that could be misread: the report's own marks (→, straight
    /// or curly double quotes), a backslash, a control or invisible formatting character (line
    /// breaks, tabs, right-to-left marks, zero-width spaces), two spaces in a row, or a space at
    /// either end.
    public static func needsQuotes(_ name: String) -> Bool {
        let scalars = name.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else { return true }
        if first.properties.isWhitespace || last.properties.isWhitespace { return true }
        var previous: Unicode.Scalar?
        for scalar in scalars {
            switch scalar {
            case "\"", "\\", "“", "”", "→": return true
            case " " where previous == " ": return true
            default: if needsEscape(scalar) { return true }
            }
            previous = scalar
        }
        return false
    }

    /// `name` in straight double quotes. Inside, `\"` is a double quote, `\\` a backslash, `\n`
    /// a line break, `\r` a carriage return, `\t` a tab and `\u` with four hex digits any other
    /// control or invisible formatting character. Everything else is as it is, unnormalized.
    static func quoted(_ name: String) -> String {
        var out = "\""
        for scalar in name.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if needsEscape(scalar) {
                    // Above U+FFFF, two escapes (a UTF-16 surrogate pair), as JSON writes them.
                    for unit in String(Character(scalar)).utf16 {
                        let hex = String(unit, radix: 16, uppercase: true)
                        out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                    }
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// `text` with every character that could break or reorder a line replaced by a space: for
    /// messages, such as an error description from the system, that must stay on one line.
    static func oneLine(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            out.append(needsEscape(scalar) ? " " : scalar)
        }
        return String(out)
    }

    static func needsEscape(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F: return true  // control characters, line breaks and tabs among them
        case 0x2028, 0x2029: return true  // line and paragraph separators
        // Joiners and tag characters build emoji (👨‍👩‍👧, flags) and the letters of some scripts.
        case 0x200C, 0x200D, 0xE0020...0xE007F: return false
        // Every other invisible formatting character: text direction controls, zero-width spaces,
        // soft hyphens, byte order marks, …
        default: return scalar.properties.generalCategory == .format
        }
    }
}
