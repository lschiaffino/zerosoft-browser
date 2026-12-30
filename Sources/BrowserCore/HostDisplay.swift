import Foundation

/// International domain names in the address bar. WebKit hands us hosts in
/// their ASCII form (`xn--espaa-rta.es`), which is safe but unreadable for
/// anyone whose language isn't English. Rendering every one in Unicode is the
/// opposite mistake: `аpple.com` with a Cyrillic "а" looks exactly like the
/// real site. Like Chrome and Safari we show Unicode only when a host can't
/// pass for another one, and the `xn--` form otherwise — the odd-looking
/// address is the warning.
///
/// A host is shown in Unicode only if every `xn--` label:
/// - decodes as valid Punycode (RFC 3492) to a non-ASCII, NFC string that
///   encodes back to the same label;
/// - holds only lowercase letters, digits and `-` (no symbols, punctuation,
///   invisible or modifier characters, except the Japanese marks that need
///   them), and only one set of digits;
/// - uses one script, or Latin with the CJK scripts that are written
///   together (Japanese, Chinese with Bopomofo, Korean) — never Latin with
///   Cyrillic or Greek;
/// - has no combining marks over Latin, Greek or Cyrillic letters (their
///   accented letters are precomposed after NFC; a stacked mark is a trick);
/// - is not made only of Cyrillic or Greek letters that look Latin
///   (`раураl`), unless the domain is under a Cyrillic or Greek TLD;
/// - doesn't reduce, once lookalikes and accents are folded, to the name of
///   a well-known site (`gооgle`, `paypаl`, `mercadolíbre`).
public enum HostDisplay {
    /// The host as shown to people: Unicode when safe, else as given.
    public static func displayHost(_ host: String) -> String {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.contains(where: { $0.lowercased().hasPrefix("xn--") }) else { return host }
        var decoded: [String] = []
        for label in labels {
            guard label.lowercased().hasPrefix("xn--") else {
                // A raw Unicode label never got these checks: keep the host as is.
                guard label.unicodeScalars.allSatisfy(\.isASCII) else { return host }
                decoded.append(label)
                continue
            }
            guard let u = Punycode.decodeLabel(label) else { return host }
            decoded.append(u)
        }
        let tld = decoded.last ?? ""
        for (i, label) in labels.enumerated() where label.lowercased().hasPrefix("xn--") {
            if !isSafeLabel(decoded[i], tld: tld) { return host }
        }
        let shown = decoded.joined(separator: ".")
        // What's shown must open the same site when typed, pasted or
        // completed back: IDNA maps some letters elsewhere (`straße` →
        // `strasse`, `ſ` → `s`, `ª` → `a`), which would load another host.
        guard roundTrips(shown, to: host) else { return host }
        return shown
    }

    /// `shown`, typed as an address, reaches exactly `host`.
    static func roundTrips(_ shown: String, to host: String) -> Bool {
        URL(string: "https://\(shown)/")?.host?.lowercased() == host.lowercased()
    }

    /// `url`'s address as shown: user info dropped (see `URLUserInfo`) and
    /// the host in Unicode when `displayHost` allows it.
    public static func displayString(_ url: URL) -> String {
        let s = URLUserInfo.displayString(url)
        guard let host = url.host, host.lowercased().contains("xn--") else { return s }
        let shown = displayHost(host)
        guard shown != host, let r = s.range(of: "://") else { return s }
        let rest = s[r.upperBound...]
        // The authority starts with the host now that user info is gone.
        guard rest.hasPrefix(host),
              let end = rest.index(rest.startIndex, offsetBy: host.count, limitedBy: rest.endIndex) else { return s }
        return String(s[..<r.upperBound]) + shown + String(rest[end...])
    }

    // MARK: - Label checks

    static func isSafeLabel(_ label: String, tld: String) -> Bool {
        let scalars = Array(label.unicodeScalars)
        guard !scalars.isEmpty, !scalars.allSatisfy(\.isASCII) else { return false }
        guard label.precomposedStringWithCanonicalMapping == label else { return false }
        var scripts = Set<Script>()
        var digitZeros = Set<UInt32>()
        var hasMark = false
        var markScripts = Set<Script>() // scripts of marks that have one (not Inherited)
        var digitScripts = Set<Script>() // scripts of non-ASCII digits
        var hasCJKLookalike = false
        var previous: Script? // script of the letter just before (nil after anything else)
        for s in scalars {
            defer { if s.properties.generalCategory != .lowercaseLetter && s.properties.generalCategory != .otherLetter { previous = nil } }
            if s == "-" { continue }
            // Invisible: Hangul fillers, variation selectors, joiners, CGJ.
            if s.properties.isDefaultIgnorableCodePoint { return false }
            switch s.properties.generalCategory {
            case .lowercaseLetter, .otherLetter:
                if blockedLetters.contains(s.value)
                    || (blockedRanges.contains { $0.contains(s.value) } && !alphabetLetters.contains(s.value)) { return false }
                if cjkLatinLookalikes.contains(s.value) { hasCJKLookalike = true }
            case .modifierLetter:
                // Japanese marks (ー reads as a dash) only right after the
                // kana or kanji they extend, never after a Latin letter.
                guard let script = japaneseMarks[s.value], let previous,
                      previous == script || (s.value == 0x30FC && previous == .hiragana) else { return false }
                continue
            case .decimalNumber:
                // The zero of this digit's set: one set per label.
                guard let v = s.properties.numericValue else { return false }
                digitZeros.insert(s.value - UInt32(v))
                if !s.isASCII {
                    guard let script = Script.of(s) else { return false }
                    digitScripts.insert(script)
                }
                continue
            case .nonspacingMark, .spacingMark:
                hasMark = true
                if let script = Script.of(s) { markScripts.insert(script) }
                continue
            default:
                return false // uppercase, symbols, punctuation, spaces, invisible characters
            }
            guard let script = Script.of(s) else { return false }
            scripts.insert(script)
            previous = script
        }
        guard !scripts.isEmpty, digitZeros.count <= 1 else { return false }
        guard Script.allowedTogether(scripts) else { return false }
        // Non-ASCII digits (١ reads as l, ० as o) only in a label of their
        // own script, never next to Latin letters.
        if !digitScripts.isEmpty, scripts.count != 1 || digitScripts != scripts || scripts.contains(.latin) { return false }
        // Marks: never over Latin, Greek, Cyrillic or CJK letters (their
        // accented forms are precomposed), and only of the label's script.
        if hasMark, !scripts.isDisjoint(with: [.latin, .greek, .cyrillic, .han, .hangul, .hiragana, .katakana, .bopomofo])
            || !markScripts.isSubset(of: scripts) { return false }
        // CJK characters that read as Latin letters (ㅣ, 丨, ㅇ, 工) right next
        // to a Latin letter or digit, or a label whose only CJK characters
        // are such lookalikes. `lineマンガ` stays readable; `paypa丨` doesn't.
        if hasCJKLookalike, scripts.contains(.latin) {
            func latinish(_ s: Unicode.Scalar) -> Bool { (s.isASCII && s.properties.isAlphabetic) || ("0"..."9").contains(s) || Script.of(s) == .latin }
            var onlyLookalikes = true
            for (i, s) in scalars.enumerated() {
                guard s.value >= 0x2E80, !japaneseMarks.keys.contains(s.value) else { continue }
                guard cjkLatinLookalikes.contains(s.value) else { onlyLookalikes = false; continue }
                if (i > 0 && latinish(scalars[i - 1])) || (i + 1 < scalars.count && latinish(scalars[i + 1])) { return false }
            }
            if onlyLookalikes { return false }
        }
        if scripts == [.cyrillic], !cyrillicTLDs.contains(tld.lowercased()),
           label.unicodeScalars.allSatisfy({ $0 == "-" || $0.properties.numericType != nil || cyrillicLatinLookalikes.contains($0) }) {
            return false
        }
        if scripts == [.greek], !greekTLDs.contains(tld.lowercased()),
           label.unicodeScalars.allSatisfy({ $0 == "-" || $0.properties.numericType != nil || greekLatinLookalikes.contains($0) }) {
            return false
        }
        if wellKnownNames.contains(skeleton(label)) { return false }
        return true
    }

    /// What a label looks like to a reader: accents dropped, letters from
    /// other scripts that look Latin mapped to that letter, 0 and 1 to o
    /// and l.
    public static func skeleton(_ label: String) -> String {
        var out = String.UnicodeScalarView()
        for s in label.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            if s.properties.generalCategory == .nonspacingMark { continue }
            if let m = lookalike[s] { out.append(contentsOf: m.unicodeScalars) } else { out.append(s) }
        }
        return String(out)
    }

    // MARK: - Tables

    /// Second-level names of sites people are phished for most: global,
    /// plus the banks and shops of Latin America where this browser's
    /// first users are. A Unicode label whose skeleton equals one of these
    /// is shown as `xn--`.
    static let wellKnownNames: Set<String> = [
        "google", "gmail", "youtube", "facebook", "instagram", "whatsapp", "twitter", "apple", "icloud",
        "microsoft", "live", "outlook", "office", "office365", "amazon", "paypal", "netflix", "linkedin",
        "github", "gitlab", "wikipedia", "yahoo", "bing", "ebay", "dropbox", "adobe", "spotify", "steam",
        "steampowered", "steamcommunity", "discord", "telegram", "tiktok", "reddit", "zoom", "slack",
        "notion", "openai", "chatgpt", "claude", "anthropic", "booking", "airbnb", "uber", "stripe",
        "shopify", "cloudflare", "visa", "mastercard", "americanexpress", "wise", "revolut", "binance",
        "coinbase", "kraken", "metamask", "blockchain", "ledger", "chase", "bankofamerica", "wellsfargo",
        "citibank", "hsbc", "santander", "bbva", "itau", "bradesco", "nubank", "mercadolibre",
        "mercadopago", "mercadolivre", "galicia", "bancogalicia", "macro", "bancomacro", "bna", "brubank",
        "uala", "naranjax", "afip", "arca", "anses", "rappi", "pedidosya", "despegar", "falabella",
        "bancolombia", "banorte", "banamex", "bcp", "interbank", "lemon", "belo", "zerosoft",
    ]

    /// Letters that read as Latin ones in most fonts (Unicode's confusables,
    /// trimmed to the ones seen in phishing).
    static let lookalike: [Unicode.Scalar: String] = {
        var m: [Unicode.Scalar: String] = [:]
        let pairs: [(String, String)] = [
            // Cyrillic
            ("а", "a"), ("в", "b"), ("ь", "b"), ("с", "c"), ("ԁ", "d"), ("е", "e"), ("ё", "e"), ("һ", "h"),
            ("н", "h"), ("і", "i"), ("ї", "i"), ("ј", "j"), ("к", "k"), ("ӏ", "l"), ("м", "m"), ("о", "o"),
            ("р", "p"), ("ԛ", "q"), ("ѕ", "s"), ("т", "t"), ("у", "y"), ("ү", "y"), ("ԝ", "w"), ("х", "x"),
            ("п", "n"), ("г", "r"), ("ө", "o"), ("ԍ", "g"), ("ɢ", "g"), ("ѵ", "v"), ("ѡ", "w"), ("ҽ", "e"), ("ъ", "b"),
            // Greek
            ("α", "a"), ("β", "b"), ("ε", "e"), ("η", "n"), ("ι", "i"), ("κ", "k"), ("ν", "v"), ("ο", "o"),
            ("ρ", "p"), ("τ", "t"), ("υ", "u"), ("χ", "x"), ("ω", "w"), ("ϲ", "c"),
            // Latin letters without a decomposition
            ("ı", "i"), ("ł", "l"), ("ŀ", "l"), ("ø", "o"), ("đ", "d"), ("ħ", "h"), ("ƅ", "b"), ("ɩ", "i"),
            ("ĸ", "k"), ("ɑ", "a"), ("ɡ", "g"), ("ß", "ss"), ("æ", "ae"), ("œ", "oe"), ("ð", "d"),
            ("0", "o"), ("1", "l"), ("١", "l"), ("۱", "l"), ("०", "o"), ("٥", "o"), ("ȷ", "j"),
        ]
        for (k, v) in pairs { m[k.unicodeScalars.first!] = v }
        return m
    }()

    /// Cyrillic letters that alone can spell a Latin-looking word.
    static let cyrillicLatinLookalikes: Set<Unicode.Scalar> =
        Set("аьвсԁеёһнііјкӏмортԛѕуүԝхпгөԍѵѡҽъ".unicodeScalars)
    static let greekLatinLookalikes: Set<Unicode.Scalar> = Set("αβεηικνορτυχωϲ".unicodeScalars)

    /// TLDs where an all-Cyrillic or all-Greek name is the norm.
    static let cyrillicTLDs: Set<String> = [
        "ru", "su", "by", "ua", "kz", "kg", "bg", "rs", "mk", "mn", "tj", "uz",
        "рф", "бел", "укр", "қаз", "срб", "мкд", "мон", "бг", "рус", "онлайн", "сайт", "орг", "ком",
    ]
    static let greekTLDs: Set<String> = ["gr", "cy", "ελ", "ευ"]

    /// Letters that have no place in a domain name or are known spoofs:
    /// ĸ (kra), ǀ ǁ ǂ ǃ (click letters that read as | and !), ʻ-like letters
    /// are already excluded as modifier letters.
    static let blockedLetters: Set<UInt32> = [0x0138, 0x01C0, 0x01C1, 0x01C2, 0x01C3, 0x0237]

    /// Latin letters no language writes domains with that read as others:
    /// IPA (ɑ ɡ ɪ ʟ), phonetic small capitals (ᴏ ᴄ ᴡ) and Latin Extended-D
    /// (ꜱ ꞯ).
    static let blockedRanges: [ClosedRange<UInt32>] = [0x0250...0x02AF, 0x1D00...0x1DBF, 0xA720...0xA7FF]

    /// Letters in those ranges that living alphabets use: ɔ ə ɛ
    /// (Azerbaijani, Akan, Ewe and other West African languages).
    static let alphabetLetters: Set<UInt32> = [0x0254, 0x0259, 0x025B]

    /// Hangul, Bopomofo, kana and Han characters that look like Latin
    /// letters or a dash: shown only in labels without Latin.
    static let cjkLatinLookalikes: Set<UInt32> = [
        0x3163, 0x3147, 0x3161, 0x3134, 0x3131, 0x3137, 0x3139, 0x3141, 0x3142, 0x315C, // ㅣ ㅇ ㅡ ㄴ ㄱ ㄷ ㄹ ㅁ ㅂ ㅜ
        0x3127, 0x3112, 0x3128, 0x3107, 0x3108, // ㄧ ㄒ ㄨ ㄇ ㄈ
        0x3145, // ㅅ
        0x4E28, 0x4E00, 0x53E3, 0x5DE5, 0x4E8C, 0x535C, 0x4E36, 0x4E3F, 0x3007, 0x5341, // 丨 一 口 工 二 卜 丶 丿 〇 十
        0x4EBA, 0x51E0, 0x4E01, // 人 几 丁
        0x30CE, 0x30BD, 0x30F3, 0x30CB, 0x30A8, 0x30ED, 0x30D8, 0x3078, 0x30A4, 0x30C8, 0x30CF, 0x30BB, // ノ ソ ン ニ エ ロ ヘ へ イ ト ハ セ
    ]

    /// Modifier letters Japanese names need (ー, 々, ゝ ゞ, ヽ ヾ).
    static let japaneseMarks: [UInt32: Script] = [
        0x30FC: .katakana, 0x30FD: .katakana, 0x30FE: .katakana, 0x309D: .hiragana, 0x309E: .hiragana, 0x3005: .han,
    ]
}

/// The writing systems a domain label may use.
enum Script: String, CaseIterable {
    case latin = "Latin", greek = "Greek", cyrillic = "Cyrillic", armenian = "Armenian", hebrew = "Hebrew"
    case arabic = "Arabic", syriac = "Syriac", thaana = "Thaana", devanagari = "Devanagari", bengali = "Bengali"
    case gurmukhi = "Gurmukhi", gujarati = "Gujarati", oriya = "Oriya", tamil = "Tamil", telugu = "Telugu"
    case kannada = "Kannada", malayalam = "Malayalam", sinhala = "Sinhala", thai = "Thai", lao = "Lao"
    case tibetan = "Tibetan", myanmar = "Myanmar", georgian = "Georgian", hangul = "Hangul", ethiopic = "Ethiopic"
    case khmer = "Khmer", mongolian = "Mongolian", hiragana = "Hiragana", katakana = "Katakana"
    case bopomofo = "Bopomofo", han = "Han"

    private static let patterns: [(Script, NSRegularExpression)] = allCases.compactMap { s in
        (try? NSRegularExpression(pattern: "^\\p{Script=\(s.rawValue)}$")).map { (s, $0) }
    }

    /// The script of a letter, or nil for one outside these (or Common).
    static func of(_ scalar: Unicode.Scalar) -> Script? {
        let str = String(scalar)
        let range = NSRange(str.startIndex..., in: str)
        return patterns.first { $0.1.firstMatch(in: str, range: range) != nil }?.0
    }

    /// One script, or Latin with the CJK sets written together.
    static func allowedTogether(_ scripts: Set<Script>) -> Bool {
        if scripts.count <= 1 { return true }
        let rest = scripts.subtracting([.latin])
        let japanese: Set<Script> = [.han, .hiragana, .katakana]
        return rest.isSubset(of: japanese) || rest.isSubset(of: [.han, .bopomofo]) || rest.isSubset(of: [.han, .hangul])
    }
}

/// RFC 3492, for one DNS label.
public enum Punycode {
    private static let base = 36, tMin = 1, tMax = 26, skew = 38, damp = 700, initialBias = 72, initialN = 128

    /// `xn--…` to Unicode. Nil if it isn't valid, decodes to plain ASCII,
    /// or doesn't encode back to the same label (two spellings of a name
    /// must not exist).
    public static func decodeLabel(_ label: String) -> String? {
        guard label.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
        let lower = label.lowercased()
        guard lower.hasPrefix("xn--"), lower.count <= 63 else { return nil }
        let input = Array(lower.dropFirst(4).unicodeScalars)
        guard !input.isEmpty else { return nil }
        var output: [Unicode.Scalar] = []
        var pos = 0
        if let d = input.lastIndex(of: "-") {
            output = Array(input[..<d])
            pos = d + 1
        }
        var n = initialN, i = 0, bias = initialBias
        while pos < input.count {
            let oldi = i
            var w = 1, k = base
            while true {
                guard pos < input.count, let digit = digitValue(input[pos]) else { return nil }
                pos += 1
                guard digit <= (Int.max - i) / w else { return nil }
                i += digit * w
                let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                if digit < t { break }
                guard w <= Int.max / (base - t) else { return nil }
                w *= base - t
                k += base
            }
            let count = output.count + 1
            bias = adapt(i - oldi, count, oldi == 0)
            guard i / count <= 0x10FFFF - n else { return nil }
            n += i / count
            i %= count
            guard let s = Unicode.Scalar(UInt32(n)) else { return nil }
            output.insert(s, at: i)
            i += 1
        }
        guard !output.allSatisfy(\.isASCII) else { return nil }
        let result = String(String.UnicodeScalarView(output))
        guard encodeLabel(result)?.lowercased() == lower else { return nil }
        return result
    }

    /// Unicode to `xn--…` (no IDNA mapping; the caller lowercases). Plain
    /// ASCII comes back unchanged.
    public static func encodeLabel(_ label: String) -> String? {
        let input = Array(label.unicodeScalars)
        guard !input.allSatisfy(\.isASCII) else { return label }
        var output = String(String.UnicodeScalarView(input.filter(\.isASCII)))
        let b = output.unicodeScalars.count
        var h = b
        if b > 0 { output.append("-") }
        var n = initialN, delta = 0, bias = initialBias
        while h < input.count {
            guard let m = input.map({ Int($0.value) }).filter({ $0 >= n }).min() else { return nil }
            delta += (m - n) * (h + 1)
            n = m
            for c in input.map({ Int($0.value) }) {
                if c < n { delta += 1 }
                if c == n {
                    var q = delta, k = base
                    while true {
                        let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                        if q < t { break }
                        output.append(digitChar(t + (q - t) % (base - t)))
                        q = (q - t) / (base - t)
                        k += base
                    }
                    output.append(digitChar(q))
                    bias = adapt(delta, h + 1, h == b)
                    delta = 0
                    h += 1
                }
            }
            delta += 1
            n += 1
        }
        return "xn--" + output
    }

    private static func adapt(_ delta: Int, _ numPoints: Int, _ first: Bool) -> Int {
        var delta = first ? delta / damp : delta / 2
        delta += delta / numPoints
        var k = 0
        while delta > ((base - tMin) * tMax) / 2 {
            delta /= base - tMin
            k += base
        }
        return k + ((base - tMin + 1) * delta) / (delta + skew)
    }

    private static func digitValue(_ c: Unicode.Scalar) -> Int? {
        switch c.value {
        case 0x61...0x7A: return Int(c.value - 0x61)
        case 0x30...0x39: return Int(c.value - 0x30) + 26
        default: return nil
        }
    }

    private static func digitChar(_ d: Int) -> Character {
        Character(Unicode.Scalar(UInt8(d < 26 ? 0x61 + d : 0x30 + d - 26)))
    }
}
