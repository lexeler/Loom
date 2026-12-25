extension LoomRegex {
    package static func problem(in pattern: String) -> String? {
        var parser = Pattern(pattern)
        if pattern.utf8.count <= patternLimit, parser.expression() != nil, parser.current == nil { return nil }
        guard pattern.utf8.count <= patternLimit else { return "it is longer than \(patternLimit) bytes" }
        var search = ProblemSearch(scalars: Array(pattern.unicodeScalars))
        return search.run() ?? "its counts make it longer than \(patternLimit) bytes"
    }

    private struct ProblemSearch {
        let scalars: [Unicode.Scalar]
        var place = 0
        var open: [Int] = []

        private func at(_ index: Int) -> Unicode.Scalar? { index < scalars.count ? scalars[index] : nil }

        private func found(_ message: String, _ index: Int) -> String { "\(message) (character \(index + 1))" }

        mutating func run() -> String? {
            var isRepeatable = false, isRepeated = false
            while let scalar = at(place) {
                let start = place
                place += 1
                switch scalar {
                case "(":
                    if at(place) == "?" { return found(group(place + 1), start) }
                    open.append(start)
                    if open.count > 16 { return found("groups nest deeper than 16", start) }
                    (isRepeatable, isRepeated) = (false, false)
                case ")":
                    guard open.popLast() != nil else { return found("a ) has no (", start) }
                    (isRepeatable, isRepeated) = (true, false)
                case "[":
                    if let message = characterClass(start) { return message }
                    (isRepeatable, isRepeated) = (true, false)
                case "\\":
                    if let message = escape(start, isInClass: false) { return message }
                    let isAssertion = at(start + 1) == "b" || at(start + 1) == "B"
                    (isRepeatable, isRepeated) = (!isAssertion, false)
                case "?", "*", "+", "{":
                    if isRepeated {
                        let kind = scalar == "?" ? "a lazy repetition is" : scalar == "+" ? "a possessive repetition is" : "two repetitions in a row are"
                        return found("\(kind) not supported", start)
                    }
                    guard isRepeatable else { return found(scalar == "{" ? "a { as text is written \\\\{" : "\(scalar) has nothing to repeat", start) }
                    if scalar == "{", !readsCount() { return found("a count is written {2}, {2,} or {2,5}, and a { as text \\\\{", start) }
                    (isRepeatable, isRepeated) = (false, true)
                case "]", "}":
                    return found("a \(scalar) as text is written \\\\\(scalar)", start)
                case "|", "^", "$":
                    (isRepeatable, isRepeated) = (false, false)
                default:
                    (isRepeatable, isRepeated) = (true, false)
                }
            }
            return open.last.map { found("a ( has no )", $0) }
        }

        private func group(_ index: Int) -> String {
            switch at(index) {
            case ":": return "groups without a capture (?:…) are not supported, write (…)"
            case "=", "!": return "looking ahead is not supported"
            case "<" where at(index + 1) == "=" || at(index + 1) == "!": return "looking behind is not supported"
            case "<", "P", "'": return "groups with a name are not supported, write (…)"
            case let letter? where letter == "-" || ("a"..."z").contains(letter): return "flags such as (?i) are not supported"
            default: return "(? is not supported"
            }
        }

        private mutating func readsCount() -> Bool {
            func number() -> Int? {
                let start = place
                var value = 0
                while let digit = at(place)?.value, (48...57).contains(digit), value <= patternLimit { (value, place) = (value * 10 + Int(digit - 48), place + 1) }
                return place > start && value <= patternLimit ? value : nil
            }
            guard let least = number() else { return false }
            if at(place) == "," {
                place += 1
                if at(place) != "}" { guard let most = number(), most >= least else { return false } }
            }
            guard at(place) == "}" else { return false }
            place += 1
            return true
        }

        private mutating func characterClass(_ start: Int) -> String? {
            if at(place) == "^" { place += 1 }
            if at(place) == "]" { return found("a class needs a character, and a ] in it is written \\\\]", start) }
            var low: UInt32?, isRange = false
            while let scalar = at(place), scalar != "]" {
                let item = place
                place += 1
                var value: UInt32? = scalar.value
                if scalar == "\\" {
                    if let message = escape(item, isInClass: true) { return message }
                    let letter = at(item + 1) ?? "\\"
                    value = ["d", "w", "s", "p"].contains(letter) ? nil : ["n": 10, "r": 13, "t": 9][letter] ?? letter.value
                }
                if isRange {
                    guard let from = low, let to = value, from <= to else { return found("a range in a class goes from a lower to a higher character", item) }
                    (low, isRange) = (nil, false)
                } else {
                    low = value
                    if at(place) == "-", let next = at(place + 1), next != "]" { (place, isRange) = (place + 1, true) }
                }
            }
            guard at(place) == "]" else { return found("a [ has no ]", start) }
            place += 1
            return nil
        }

        private mutating func escape(_ start: Int, isInClass: Bool) -> String? {
            guard let scalar = at(place) else { return found("a backslash at the end stands for nothing", start) }
            place += 1
            switch scalar {
            case "d", "w", "s", "n", "r", "t", "\\", ".", "[", "]", "(", ")", "{", "}", "|", "?", "*", "+", "^", "$", "-":
                return nil
            case "p", "P":
                if isInClass, scalar == "P" { return found("\\\\P is not supported in a class", start) }
                guard at(place) == "{", let kind = at(place + 1), ["L", "M", "N"].contains(kind), at(place + 2) == "}" else {
                    return found("only \\\\p{L}, \\\\p{M} and \\\\p{N} are supported", start)
                }
                place += 3
                return nil
            case "D", "W", "S":
                return isInClass ? found("\\\\\(scalar) is not supported in a class, for any character write (.|\\\\n|\\\\r)", start) : nil
            case "b" where !isInClass, "B" where !isInClass:
                return nil
            case "A" where !isInClass, "Z" where !isInClass, "z" where !isInClass:
                return found("\\\\\(scalar) is not supported, write \(scalar == "A" ? "^" : "$")", start)
            case "0"..."9":
                return found("references such as \\\\1 are not supported", start)
            case "a"..."z", "A"..."Z":
                return found("\\\\\(scalar) is not supported", start)
            default:
                return found("\(scalar) needs no backslash", start)
            }
        }
    }
}
