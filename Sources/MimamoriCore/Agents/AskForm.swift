import Foundation

/// OMP's `ask` tool takes one HTML `<form>` rather than a list of questions: each `<fieldset>`'s
/// `<legend>` is a question, and its radio buttons, checkboxes or `<select>` options are the
/// answers it offers. This reads them back as questions, to show what the agent asks. Answering
/// stays in the agent's own dialog.
public enum AskForm {
    /// The form's questions, in order; nil when it has none. A question with a text field rather
    /// than options has no options.
    public static func questions(in html: String) -> [AgentQuestion]? {
        var questions = fieldsets(in: html).compactMap(question(in:))
        if questions.isEmpty { questions = looseQuestions(in: html) }
        return questions.isEmpty ? nil : questions
    }

    /// The text of the form's first paragraph, to say what it's about when it has no questions.
    public static func lead(in html: String) -> String? {
        guard let paragraph = elements("p", in: html).first else { return nil }
        let text = plainText(paragraph)
        return text.isEmpty ? nil : text
    }

    private static func question(in fieldset: String) -> AgentQuestion? {
        guard let legend = elements("legend", in: fieldset).first else { return nil }
        let text = plainText(legend)
        guard !text.isEmpty else { return nil }
        var options: [AgentQuestion.Option] = []
        var multiSelect = false
        for label in elements("label", in: fieldset) {
            guard let input = firstTag("input", in: label),
                  let type = attribute("type", in: input)?.lowercased(), type == "radio" || type == "checkbox" else { continue }
            if type == "checkbox" { multiSelect = true }
            if let option = option(plainText(label), value: attribute("value", in: input)) { options.append(option) }
        }
        for select in elements("select", in: fieldset) {
            if firstTag("select", in: select).flatMap({ attribute("multiple", in: $0) }) != nil { multiSelect = true }
            for item in elements("option", in: select) {
                if let option = option(plainText(item), value: nil) { options.append(option) }
            }
        }
        return AgentQuestion(question: text, multiSelect: multiSelect, options: options)
    }

    /// A form without fieldsets: radio buttons and checkboxes grouped by name, each group asking
    /// what the text just before it says, a `<label>` of its own or a paragraph. Each option reads
    /// as its `<label>`, or the text after its button.
    private static func looseQuestions(in html: String) -> [AgentQuestion] {
        let pattern = #"(?is)<label\b[^>]*>(.*?)</label>|<p\b[^>]*>(.*?)</p>|<input\b[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var prompt: String?
        var groups: [(name: String, question: AgentQuestion)] = []
        func add(_ input: String, text: String) {
            guard let type = attribute("type", in: input)?.lowercased(), type == "radio" || type == "checkbox",
                  let option = option(text, value: attribute("value", in: input)) else { return }
            let name = attribute("name", in: input) ?? ""
            if let index = groups.firstIndex(where: { $0.name == name }) {
                groups[index].question.options.append(option)
                if type == "checkbox" { groups[index].question.multiSelect = true }
            } else if let prompt {
                groups.append((name, AgentQuestion(question: prompt, multiSelect: type == "checkbox", options: [option])))
            }
        }
        let range = NSRange(html.startIndex..., in: html)
        for match in regex.matches(in: html, range: range) {
            guard let whole = Range(match.range, in: html) else { continue }
            let token = String(html[whole])
            if let inner = Range(match.range(at: 1), in: html) {
                let label = String(html[inner])
                if let input = firstTag("input", in: label) {
                    add(input, text: plainText(label))
                } else if case let text = plainText(label), !text.isEmpty {
                    prompt = text
                }
            } else if let inner = Range(match.range(at: 2), in: html) {
                if case let text = plainText(String(html[inner])), !text.isEmpty { prompt = text }
            } else {
                // The text after the button, up to the next element that isn't formatting.
                let after = html[whole.upperBound...]
                let end = after.range(of: #"<(?!/?(?:b|i|em|strong|code|span|a)\b)"#, options: [.regularExpression, .caseInsensitive])?
                    .lowerBound ?? after.endIndex
                add(token, text: plainText(String(after[..<end])))
            }
        }
        return groups.map(\.question)
    }

    /// An option's label, with what follows a dash as its description: agents write
    /// "Run now — much better link", and OMP joins a label and its description that way.
    /// A dash inside parentheses stays in the label.
    private static func option(_ text: String, value: String?) -> AgentQuestion.Option? {
        let text = text.isEmpty ? (value.map(decodeEntities) ?? "") : text
        guard !text.isEmpty else { return nil }
        if let dash = text.range(of: " — ") {
            let label = text[..<dash.lowerBound].trimmingCharacters(in: .whitespaces)
            let description = text[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, label.filter({ $0 == "(" }).count == label.filter({ $0 == ")" }).count {
                return AgentQuestion.Option(label: label, description: description.isEmpty ? nil : description)
            }
        }
        return AgentQuestion.Option(label: text)
    }

    // MARK: Reading the HTML

    private static func fieldsets(in html: String) -> [String] { elements("fieldset", in: html) }

    /// The whole of each `<name …>…</name>` element in `html`, tags included, outermost first.
    /// Forms from agents are small and regular, so this matches tags rather than parsing a tree.
    static func elements(_ name: String, in html: String) -> [String] {
        var found: [String] = []
        var rest = html[...]
        while let open = openTag(name, in: rest) {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "</\(name)>", options: .caseInsensitive) else {
                found.append(String(rest[open.lowerBound...]))
                break
            }
            found.append(String(rest[open.lowerBound..<close.upperBound]))
            rest = rest[close.upperBound...]
        }
        return found
    }

    /// The first `<name>` or `<name …>` tag, not one whose name only starts with `name`.
    private static func openTag(_ name: String, in text: Substring) -> Range<Substring.Index>? {
        var rest = text
        while let start = rest.range(of: "<\(name)", options: .caseInsensitive) {
            let next = rest[start.upperBound...].first
            if next == nil || next == ">" || next == "/" || next!.isWhitespace {
                guard let end = rest[start.upperBound...].firstIndex(of: ">") else { return nil }
                return start.lowerBound..<rest.index(after: end)
            }
            rest = rest[start.upperBound...]
        }
        return nil
    }

    private static func firstTag(_ name: String, in html: String) -> String? {
        openTag(name, in: html[...]).map { String(html[$0]) }
    }

    /// An attribute's value in a tag, quoted or not; "" for one with no value, such as `multiple`.
    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"(?i)[\s"']"# + NSRegularExpression.escapedPattern(for: name)
            + #"(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?(?=[\s/>])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) }
        }
        return ""
    }

    /// The text a person reads: tags gone, entities decoded, runs of space made one.
    static func plainText(_ html: String) -> String {
        let stripped = html.replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        return decodeEntities(stripped)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            // Tags next to punctuation left a space before it.
            .replacingOccurrences(of: #" ([,.;:!?)])"#, with: "$1", options: .regularExpression)
    }

    private static let namedEntities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                                        "mdash": "—", "ndash": "–", "hellip": "…", "rarr": "→", "larr": "←", "times": "×"]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[rest.index(after: amp)...]
            if let semi = tail.prefix(10).firstIndex(of: ";") {
                let name = String(tail[..<semi])
                var decoded: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if name.hasPrefix("#") {
                    decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
                } else {
                    decoded = namedEntities[name]
                }
                if let decoded {
                    out += decoded
                    rest = tail[tail.index(after: semi)...]
                    continue
                }
            }
            out += "&"
            rest = tail
        }
        return out + rest
    }
}
