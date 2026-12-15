import Foundation

enum SpokenIntent {
    static func clean(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Keep punctuation and capitalization in dictated content. Strip only
    /// the conversational lead-in to a fresh command.
    static func instruction(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:(?:hey|hi|okay|ok)[, ]+)?sky ?flo[ew][, ]+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(?:(?:(?:can|could|would) you|please)[, ]+)+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
    }

    static func silenceMilliseconds(after text: String) -> Int {
        if text == "stop" { return 240 }
        // Streaming recognition often emits the first operand separately,
        // especially just after the model starts. Give it time for the rest.
        let instruction = clean(instruction(text))
        if instruction.range(of: #"^(?:calculate|compute|multiply|divide|what is|what's|how much is|work out)\b"#,
                             options: .regularExpression) != nil,
           CalculatorRequest(instruction) == nil,
           instruction.range(of: #"\b(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten|hundred|thousand)$"#,
                             options: .regularExpression) != nil { return 2_100 }
        let trailing = ["to", "and", "then", "is", "a", "an", "the", "please", "for", "times", "plus", "minus", "by", "saying", "that", "um", "uh", "open", "type", "calculate", "go", "divided", "multiply", "equals", "hey", "skyfloe"]
        if let last = text.split(separator: " ").last, trailing.contains(String(last)) { return 1_500 }
        if appName(text) != nil || CalculatorRequest(text) != nil { return 570 }
        return 890
    }

    static func isQuestion(_ request: String) -> Bool {
        let text = clean(request)
        return text.range(of: #"^(?:what|when|who|why|which|how|where|is|are|does|do you know|tell me|explain|can you tell me|could you tell me|define|give me a definition)\b"#, options: .regularExpression) != nil
    }

    static func refersToScreen(_ request: String) -> Bool {
        let text = clean(request)
        return text.range(of: #"\b(this|that|these|those|here|there|visible|screen|window|app|button|field|selected|selection|desktop|page|highlighted|looking at|where do i click|what do you see)\b"#, options: .regularExpression) != nil
    }

    static func literalText(_ request: String) -> String? {
        let instruction = #"^(?:(?:could|can|would) you |please )*(?:type|dictate|write here)\s+(.+)$"#
        return captures(instruction, in: request)?.first
    }

    static func webAddress(_ request: String) -> (url: URL, browser: String?)? {
        let pattern = #"^(?:(?:can|could|would) you |please )*(?:open|go to|visit|browse to|take me to|navigate to)\s+(.+?)(?:\s+(?:in|using|on)\s+((?:google )?chrome|safari|firefox))?[?.!]?$"#
        guard let parts = captures(pattern, in: request), let value = parts.first else { return nil }
        let address = value.replacingOccurrences(of: " dot ", with: ".", options: .caseInsensitive)
            .replacingOccurrences(of: " slash ", with: "/", options: .caseInsensitive)
        let candidate = address.contains("://") ? address : "https://" + address
        guard !address.contains(where: \.isWhitespace), let url = URL(string: candidate),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host,
              host.range(of: #"^(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}$"#, options: .regularExpression) != nil,
              url.user == nil, url.password == nil else { return nil }
        let browser = parts.count == 2 ? parts[1] : nil
        return (url, browser?.lowercased() == "chrome" ? "Google Chrome" : browser)
    }

    static func appName(_ request: String) -> String? {
        let pattern = #"^(?:(?:hey[,]? skyfloe[,]? |(?:can|could|would) you |please ))*(?:open(?: up)?|launch|start|bring up|pull up)\s+(?:(?:the|my|a)\s+)?([\p{L}\p{N}][\p{L}\p{N} .&+-]{0,60}?)(?:\s+app)?(?:[, ]+(?:please|for me))?[.!?]?$"#
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let groups = captures(pattern, in: text), let candidate = groups.first,
              candidate.range(of: #"\b(and|then|with|after|before)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else {
            return nil
        }
        let aliases = ["calculator": "Calculator", "chrome": "Google Chrome", "text edit": "TextEdit", "settings": "System Settings"]
        return aliases[candidate.lowercased()] ?? candidate
    }

    static func captures(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}

struct CalculatorRequest: Equatable {
    let left: String
    let operation: String
    let right: String

    init?(_ raw: String) {
        let text = SpokenIntent.instruction(raw).lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: #"^open (?:the )?calculator[, ]+(?:and |then )*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)\s*x\s*(?=\d)"#, with: "×", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[a-z])-(?=[a-z])"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[, ]+(?:please|for me)[.!?]?$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^divide (.+?) by (.+)$"#, with: "$1 divided by $2", options: .regularExpression)
            .replacingOccurrences(of: #"^multiply (.+?) by (.+)$"#, with: "$1 times $2", options: .regularExpression)
        let pattern = #"^(?:(?:hey[,]? skyfloe[,]?|(?:can|could|would) you|please|calculate|compute|what is|what's|how much is|tell me|work out|in calculator)[, ]+)*(.+?)\s*(multiplied by|divided by|times|plus|minus|over|[×*÷/+−-]|\bx\b)\s*(.+?)(?:\s+(?:equals|equal|for me|in calculator))?[.!?]?$"#
        guard let parts = SpokenIntent.captures(pattern, in: text), parts.count == 3,
              let left = Self.number(parts[0]), let right = Self.number(parts[2]) else { return nil }
        self.left = left
        self.right = right
        switch parts[1] {
        case "times", "multiplied by", "×", "x", "*": operation = "Multiply"
        case "divided by", "over", "÷", "/": operation = "Divide"
        case "plus", "+": operation = "Add"
        default: operation = "Subtract"
        }
    }

    var symbol: String {
        switch operation {
        case "Multiply": "×"
        case "Divide": "÷"
        case "Add": "+"
        default: "−"
        }
    }

    /// Avoid announcing a stale display while Calculator finishes animating.
    /// The answer shown to the user still comes from the actual app.
    func matchesDisplay(_ value: String) -> Bool {
        guard let a = Double(left), let b = Double(right) else { return false }
        let expected: Double
        switch operation {
        case "Multiply": expected = a * b
        case "Divide": expected = a / b
        case "Add": expected = a + b
        default: expected = a - b
        }
        guard expected.isFinite else { return false }
        let text = value.replacingOccurrences(of: "−", with: "-").filter { !$0.isWhitespace }
        let candidates = [text.replacingOccurrences(of: ",", with: ""),
                          text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")]
        return candidates.compactMap(Double.init).contains { abs($0 - expected) <= max(abs(expected) * 1e-8, 1e-12) }
    }

    var buttons: [String] {
        ["All Clear"] + Self.keys(left) + [operation] + Self.keys(right) + ["Equals"]
    }

    private static func keys(_ operand: String) -> [String] {
        let digits = operand.drop(while: { $0 == "-" }).map { $0 == "." ? "Point" : String($0) }
        return operand.hasPrefix("-") ? digits + ["Change Sign"] : digits
    }

    private static let digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    private static let teens = ["ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                                "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    private static func number(_ input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespaces)
        if input.range(of: #"^-?[0-9]{1,9}(?:\.[0-9]{1,5})?$"#, options: .regularExpression) != nil { return input }
        var words = input.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        let negative = words.first == "negative"
        if negative { words.removeFirst() }
        let point = words.firstIndex(of: "point") ?? words.count
        let integer = Array(words.prefix(point)).filter { $0 != "and" }
        guard !integer.isEmpty, integer.count <= 12, let value = integerValue(integer) else { return nil }
        let sign = negative ? "-" : ""
        guard point < words.count else { return sign + String(value) }
        let fraction = words.dropFirst(point + 1)
        let numbers = fraction.compactMap { digits.firstIndex(of: $0) }
        guard (1...5).contains(numbers.count), numbers.count == fraction.count else { return nil }
        return sign + String(value) + "." + numbers.map(String.init).joined()
    }

    private static func integerValue(_ words: [String]) -> Int? {
        if words.count == 1, let digit = digits.firstIndex(of: words[0]) { return digit }
        if let thousand = words.firstIndex(of: "thousand") {
            guard thousand > 0, let head = underThousand(Array(words.prefix(thousand))), head > 0,
                  let tail = underThousand(Array(words.dropFirst(thousand + 1))) else { return nil }
            return head * 1_000 + tail
        }
        return underThousand(words)
    }

    private static func underThousand(_ words: [String]) -> Int? {
        if words.count >= 2, words[1] == "hundred", let hundreds = digits.firstIndex(of: words[0]), hundreds > 0,
           let tail = underHundred(Array(words.dropFirst(2))) {
            return hundreds * 100 + tail
        }
        return underHundred(words)
    }

    private static func underHundred(_ words: [String]) -> Int? {
        guard let first = words.first else { return 0 }
        if words.count == 1, let digit = digits.firstIndex(of: first) { return digit }
        if words.count == 1, let teen = teens.firstIndex(of: first) { return 10 + teen }
        if let ten = tens.firstIndex(of: first) {
            if words.count == 1 { return (ten + 2) * 10 }
            if words.count == 2, let digit = digits.firstIndex(of: words[1]), digit > 0 { return (ten + 2) * 10 + digit }
        }
        return nil
    }
}
