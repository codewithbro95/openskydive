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
            .replacingOccurrences(of: #"^(?:and then|and|then|now)[, ]+(?=(?:can you |please |open |go to |visit |search |look up |find |click |press |type |play |select |show |navigate |launch |switch |create |scroll ))"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(?:(?:hey|hi|hello|okay|ok)[, ]+)?sky ?flo[ew][, ]+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(?:hey|hi|hello|okay|ok)[, ]+(?=(?:(?:can|could|would) you |please |open |launch |switch to ))"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(?:(?:(?:can|could|would) you|please)[, ]+)+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(?:i (?:want|need) you to|i'd like you to|i would like you to)\s+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Only start a complete, reversible prefix once speech has progressed to
    /// another instruction. Literal content and provisional trailing words stay intact.
    static func clauses(_ request: String) -> [String] {
        let boundary = #"(?i)(?:[,.!?]\s+|\s+)(?:(?:and\s+)?then\s+|and\s+)?(?=(?:please\s+)?(?:open|launch|switch to|go to|visit|navigate to|search|look up|find|click|press|scroll|type|write|create|select|play|show|calculate|multiply|divide|add|subtract)\b)"#
        let input = instruction(request)
        if literalText(input) != nil || MailRequest(input) != nil { return [input] }
        guard let regex = try? NSRegularExpression(pattern: boundary) else { return [input] }
        var clauses = [String]()
        var start = input.startIndex
        for match in regex.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let range = Range(match.range, in: input) else { continue }
            let clause = String(input[start..<range.lowerBound])
            guard canStream(clause) else { break }
            clauses.append(clause)
            start = range.upperBound
        }
        clauses.append(String(input[start...]))
        return clauses
    }

    static func canStream(_ clause: String) -> Bool {
        let text = clean(instruction(clause))
        return appName(clause) != nil || text.range(of: #"^(?:go to|navigate to|visit) .+"#, options: .regularExpression) != nil
    }

    static func mathRequest(_ text: String) -> Bool {
        clean(text).range(of: #"\b(?:\d+|zero|one|two|three|four|five|six|seven|eight|nine|ten|hundred|thousand)\s*(?:times|plus|minus|divided by|multiplied by|×|÷|[+*/-]|x)\s*(?:\d|[a-z])"#, options: .regularExpression) != nil
    }

    enum Route { case conversation, screenQuestion, desktop }

    /// Conversation is the default. Mentioning an app is not permission to control it.
    static func route(_ request: String) -> Route {
        let text = clean(instruction(request))
        if mathRequest(text), text.range(of: #"^(?:what|how much|calculate|compute|multiply|divide|work out|[0-9]|zero|one|two|three|four|five|six|seven|eight|nine|ten)"#, options: .regularExpression) != nil { return .desktop }
        if isQuestion(text), refersToScreen(text) { return .screenQuestion }
        let commands = [
            #"open|launch|bring up|pull up|bring me to|go to|visit|browse to|take me to|navigate to|switch to"#,
            #"click|press|tap|point (?:me )?(?:to|at)|show me where|scroll|type|dictate|write here|select"#,
            #"calculate|compute|multiply|divide|add|subtract|work out"#,
            #"close|quit|minimize|maximize|resize|move (?:the|this) window|search|look up|find|create|play|show me the|fill|check|uncheck|copy|paste|undo|redo|save"#,
            #"(?:send|write|draft|compose|prepare) (?:me )?(?:an? |the )?(?:new )?(?:e-?mail|message)|e-?mail"#
        ]
        if text.range(of: #"^(?:start (?:a |an )?(?:conversation|story|joke)|check (?:this )?out|open up (?:to|about)|work out (?:with|at)|close (?:enough|call)|email is)\b"#, options: .regularExpression) != nil { return .conversation }
        if appName(text) != nil { return .desktop }
        let verbs = "^(?:" + commands.joined(separator: "|") + #")\b"#
        return text.range(of: verbs, options: .regularExpression) == nil ? .conversation : .desktop
    }

    static func quickReply(_ request: String) -> String? {
        let text = clean(instruction(request))
        if ["can you hear me", "hear me", "are you there"].contains(text) { return "Yes, I can hear you." }
        let greeting = text.replacingOccurrences(of: #"^(?:hey|hi|hello)(?: skyfloe)?[,! ]*"#,
                                                 with: "", options: .regularExpression)
        if ["how are you", "how are you doing", "how you doing", "how's it going", "what's up"].contains(greeting) {
            return "I’m here and ready. How are you doing?"
        }
        if ["hi", "hello", "hey", "hi skyfloe", "hello skyfloe", "hey skyfloe"].contains(text) {
            return "Hi! How’s it going?"
        }
        if ["good morning", "good afternoon", "good evening"].contains(greeting) { return greeting.capitalized + "!" }
        if ["i'm good", "i'm doing well", "i'm doing great", "i'm fine", "i'm good thanks", "i'm good, thanks"].contains(text) {
            return "Glad to hear it!"
        }
        if ["thanks", "thank you", "thanks skyfloe", "thank you skyfloe"].contains(text) { return "You’re welcome." }
        return nil
    }

    static func silenceMilliseconds(after text: String) -> Int {
        if text == "stop" { return 240 }
        if quickReply(text) != nil, !["hey", "hey skyfloe", "hi skyfloe"].contains(text) { return 410 }
        // Streaming recognition often emits the first operand separately,
        // especially just after the model starts. Give it time for the rest.
        let instruction = clean(instruction(text))
        if instruction.range(of: #"^(?:calculate|compute|multiply|divide|what is|what's|how much is|work out)\b"#,
                             options: .regularExpression) != nil,
           !mathRequest(instruction),
           instruction.range(of: #"\b(?:[0-9]+|zero|one|two|three|four|five|six|seven|eight|nine|ten|hundred|thousand)$"#,
                             options: .regularExpression) != nil { return 2_100 }
        let trailing = ["to", "and", "then", "is", "a", "an", "the", "please", "for", "times", "plus", "minus", "by", "saying", "that", "um", "uh", "open", "type", "calculate", "go", "divided", "multiply", "equals", "hey", "skyfloe"]
        if let last = text.split(separator: " ").last, trailing.contains(String(last)) { return 1_500 }
        if canStream(text) { return 390 }
        if mathRequest(text) { return 570 }
        return 890
    }

    static func isQuestion(_ request: String) -> Bool {
        let text = clean(request)
        return text.range(of: #"^(?:what|when|who|why|which|how|where|is|are|does|do you know|tell me|explain|can you tell me|could you tell me|define|give me a definition)\b"#, options: .regularExpression) != nil
    }

    static func refersToScreen(_ request: String) -> Bool {
        let text = clean(request)
        return text.range(of: #"\b(on (?:the|my|this) screen|this (?:screen|window|app|button|field|page)|my (?:screen|desktop)|visible|selected|selection|highlighted|looking at|where do i click|what do you see|what (?:is|does) (?:this|that))\b"#, options: .regularExpression) != nil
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
        let pattern = #"^(?:(?:hey[,]? skyfloe[,]? |(?:can|could|would) you |please ))*(?:open(?: up)?|launch|start|bring up|pull up|switch to|bring me to)\s+(?:(?:the|my|a)\s+)?([\p{L}\p{N}][\p{L}\p{N} .&+-]{0,60}?)(?:\s+app)?(?:[, ]+(?:please|for me))?[.!?]?$"#
        let text = instruction(request)
        guard let groups = captures(pattern, in: text), let candidate = groups.first,
              candidate.range(of: #"\b(and|then|with|after|before)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else {
            return nil
        }
        let aliases = ["calculator": "Calculator", "chrome": "Google Chrome", "text edit": "TextEdit", "settings": "System Settings",
                       "vs code": "Visual Studio Code", "v s code": "Visual Studio Code", "vscode": "Visual Studio Code",
                       "system preferences": "System Settings", "visual studio code": "Visual Studio Code"]
        if candidate.lowercased() == "whats", clean(text).hasSuffix("whats app") { return "WhatsApp" }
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
