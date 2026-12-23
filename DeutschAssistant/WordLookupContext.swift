import CoreGraphics
import Foundation
import NaturalLanguage

nonisolated struct ScannedWord: Sendable {
    let text: String
    let boxes: [TextQuadrilateral]
    let range: NSRange
    let bounds: CGRect

    init(text: String, box: TextQuadrilateral, range: NSRange) {
        self.init(text: text, boxes: [box], range: range)
    }

    init(text: String, boxes: [TextQuadrilateral], range: NSRange) {
        self.text = text
        self.boxes = boxes
        self.range = range
        self.bounds = boxes.reduce(CGRect.null) { $0.union($1.outline.boundingBoxOfPath) }
    }

    func contains(_ point: CGPoint) -> Bool {
        bounds.contains(point) && boxes.contains { $0.contains(point) }
    }
}

nonisolated struct WordLookupContext: Sendable {
    let word: String
    let sourceSentence: String
    let markedContext: String
    let sentenceContext: String

    private static let contextCharacterLimit = 280

    init?(word: ScannedWord, text: String) {
        guard let selection = Range(word.range, in: text), !selection.isEmpty else { return nil }

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(.german)
        let sentence = tokenizer.tokenRange(for: selection)
        let lowerBound = min(sentence.lowerBound, selection.lowerBound)
        let upperBound = max(sentence.upperBound, selection.upperBound)

        self.word = word.text
        let sourceSentence = text[lowerBound..<upperBound].trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceSentence = sourceSentence
        // Mark the exact occurrence so repeated spellings retain the right context.
        let markedSentence = (String(text[lowerBound..<selection.lowerBound])
            + "<target>" + text[selection] + "</target>"
            + text[selection.upperBound..<upperBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var previousSentence: String?
        var nextSentence: String?
        var remaining = Self.contextCharacterLimit - sourceSentence.count
        if remaining > 1 {
            let ranges = tokenizer.tokens(for: text.startIndex..<text.endIndex)
            if let range = ranges.last(where: { $0.upperBound <= lowerBound }) {
                let previous = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
                if !previous.isEmpty, previous.count < remaining {
                    previousSentence = previous
                    remaining -= previous.count + 1
                }
            }
            if let range = ranges.first(where: { $0.lowerBound >= upperBound }) {
                let next = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
                if !next.isEmpty, next.count < remaining {
                    nextSentence = next
                }
            }
        }
        self.markedContext = [previousSentence, markedSentence, nextSentence].compactMap { $0 }.joined(separator: "\n")
        self.sentenceContext = [previousSentence, "<sentence>\(sourceSentence)</sentence>", nextSentence]
            .compactMap { $0 }.joined(separator: "\n")
    }
}
