import CoreImage
import Foundation
import Vision

nonisolated struct ScannedDocument: Sendable {
    let text: String
    let words: [ScannedWord]

    static func recognize(in image: CIImage) async throws -> [ScannedDocument] {
        let recognized = try await recognizeDocuments(in: image)
        let size = image.extent.size
        return recognized.map { observation in
            // Use the full document text, including lines outside paragraph groupings.
            let lines = recognizedLines(in: observation.document.text, imageSize: size)
            return ScannedDocument(lines: lines)
        }
    }

    struct Line {
        let bounds: TextQuadrilateral
        let text: String
        let words: [ScannedWord]

        func isNear(_ previous: Line) -> Bool {
            let earlier = previous.bounds
            let height = max(bounds.height, earlier.height)
            let offset = bounds.leading.offset(from: earlier.leading)
            let advance = offset.dot(earlier.normal)
            let indent = offset.dot(earlier.direction)
            return bounds.direction.dot(earlier.direction) >= 0.9
                && advance >= 0.35 * height && advance <= 3.5 * height
                && abs(indent) <= 3 * height
        }
    }

    private struct NativeWord {
        let text: String
        let box: TextQuadrilateral
    }

    fileprivate static func recognizedLines(
        in source: DocumentObservation.Container.Text,
        imageSize: CGSize
    ) -> [Line] {
        let observations = source.lines
        let lines = observations.map { TextQuadrilateral($0, imageSize: imageSize) }
        guard !lines.isEmpty else { return [] }
        var words = Array(repeating: [NativeWord](), count: lines.count)

        for word in source.words ?? [] {
            let box = TextQuadrilateral(word, imageSize: imageSize)
            guard box.width > 0, box.height > 0,
                  let line = lines.indices.min(by: {
                      lines[$0].squaredDistanceToCenterline(from: box.center)
                          < lines[$1].squaredDistanceToCenterline(from: box.center)
                  }) else { continue }
            words[line].append(NativeWord(text: word.transcript, box: box))
        }

        return lines.indices.compactMap { index in
            let line = lines[index]
            guard line.width > 0, line.height > 0 else { return nil }
            let observation = observations[index]
            let native = words[index]
            let candidate = observation.topCandidates(1).first
            let text = candidate?.string ?? observation.transcript
            let detailed = wordHits(in: text, candidate: candidate, native: native, line: line, imageSize: imageSize)
            return Line(bounds: line, text: text, words: detailed)
        }
    }

    private static func wordHits(
        in text: String,
        candidate: RecognizedText?,
        native: [NativeWord],
        line: TextQuadrilateral,
        imageSize: CGSize
    ) -> [ScannedWord] {
        let tokens = text.split(whereSeparator: \.isWhitespace).compactMap(wordRange)
        let direction = line.direction
        let ordered = native.sorted { $0.box.center.projection(onto: direction) < $1.box.center.projection(onto: direction) }
        let aligned = tokens.count == ordered.count && zip(tokens, ordered).allSatisfy { token, word in
            guard let nativeRange = wordRange(word.text[...]) else { return false }
            return text[token].lowercased() == word.text[nativeRange].lowercased()
        }

        return tokens.enumerated().map { index, range in
            let offset = NSRange(range, in: text)
            let box: TextQuadrilateral
            if aligned {
                box = ordered[index].box
            } else if let bounds = candidate?.boundingBox(for: range).map({ TextQuadrilateral($0, imageSize: imageSize) }),
                      bounds.width > 0, bounds.height > 0, tokens.count == 1 || bounds.width < 0.95 * line.width {
                box = bounds
            } else if tokens.count == 1 {
                box = line
            } else {
                // Vision can read a word even when it supplies only the line's geometry.
                let length = CGFloat(text.utf16.count)
                box = line.segment(from: CGFloat(offset.location) / length, to: CGFloat(NSMaxRange(offset)) / length)
            }
            return ScannedWord(text: String(text[range]), box: box, range: offset)
        }
    }

    private static func wordRange(_ token: Substring) -> Range<String.Index>? {
        guard let first = token.firstIndex(where: { $0.isLetter || $0.isNumber }),
              let last = token.lastIndex(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return first..<token.index(after: last)
    }

    init(lines: [Line]) {
        var text = ""
        var words: [ScannedWord] = []
        var previousLine: Line?
        for line in lines {
            guard let start = line.text.firstIndex(where: { !$0.isWhitespace }),
                  let end = line.text.lastIndex(where: { !$0.isWhitespace }) else { continue }
            let trimmed = line.text[start...end]
            let leadingWhitespace = NSRange(line.text.startIndex..<start, in: line.text).length
            let join = previousLine.map { line.isNear($0) } == true
                ? Self.hyphenatedWord(atEndOf: text, continuingIn: trimmed) : nil

            if let join {
                if !join.keepHyphen { text.removeLast() }
            } else if !text.isEmpty {
                text.append(" ")
            }
            let offset = text.utf16.count
            text += trimmed
            var lineWords = line.words.map { word in
                ScannedWord(text: word.text, boxes: word.boxes, range: NSRange(
                    location: offset + word.range.location - leadingWhitespace, length: word.range.length
                ))
            }
            if let join {
                let range = NSRange(location: join.start, length: offset - join.start + join.suffixLength)
                var boxes: [TextQuadrilateral] = []
                if words.last?.range.location == join.start { boxes = words.removeLast().boxes }
                if lineWords.first?.range.location == offset { boxes += lineWords.removeFirst().boxes }
                if let selection = Range(range, in: text), !boxes.isEmpty {
                    words.append(ScannedWord(text: String(text[selection]), boxes: boxes, range: range))
                }
            }
            words += lineWords
            previousLine = line
        }
        self.text = text
        self.words = words
    }

    private struct HyphenatedWord {
        let start: Int
        let suffixLength: Int
        let keepHyphen: Bool
    }

    private static func hyphenatedWord(atEndOf text: String, continuingIn next: Substring) -> HyphenatedWord? {
        guard let hyphen = text.last, ["-", "\u{00AD}", "\u{2010}", "\u{2011}"].contains(hyphen),
              let first = next.first, first.isLetter || first.isNumber else { return nil }
        let beforeHyphen = text.dropLast()
        guard beforeHyphen.last?.isLetter == true || beforeHyphen.last?.isNumber == true else { return nil }

        let prefixStart = beforeHyphen.lastIndex(where: \.isWhitespace).map { beforeHyphen.index(after: $0) }
            ?? beforeHyphen.startIndex
        let nextTokenEnd = next.firstIndex(where: \.isWhitespace) ?? next.endIndex
        guard let prefix = wordRange(beforeHyphen[prefixStart...]),
              let suffix = wordRange(next[..<nextTokenEnd]) else { return nil }
        // A suspended compound such as "Vor- und Nachteile" retains its space.
        if ["und", "oder", "bzw", "sowie"].contains(next[suffix].lowercased()) { return nil }

        let keepHyphen = hyphen == "\u{2011}" || (hyphen != "\u{00AD}"
            && (first.isUppercase || first.isNumber || !beforeHyphen[prefix].contains(where: \.isLowercase)))
        return HyphenatedWord(start: NSRange(prefix, in: text).location,
                              suffixLength: next[suffix].utf16.count, keepHyphen: keepHyphen)
    }
}

nonisolated struct LiveWordFrame: Sendable {
    let size: CGSize
    let rotation: CGFloat
    let words: [TextQuadrilateral]

    static func recognize(in image: CIImage, rotation: CGFloat) async -> LiveWordFrame {
        let size = image.extent.size
        let documents = (try? await recognizeDocuments(in: image)) ?? []
        let words = documents.flatMap { ScannedDocument.recognizedLines(in: $0.document.text, imageSize: size) }
            .flatMap(\.words).flatMap(\.boxes)
        return LiveWordFrame(size: size, rotation: rotation, words: words)
    }
}

private nonisolated func recognizeDocuments(in image: CIImage) async throws -> [DocumentObservation] {
    var request = RecognizeDocumentsRequest()
    request.textRecognitionOptions.recognitionLanguages = [.init(identifier: "de-DE")]
    request.barcodeDetectionOptions.enabled = false
    return try await ImageRequestHandler(image).perform(request)
}

private extension TextQuadrilateral {
    nonisolated init(_ observation: some QuadrilateralProviding, imageSize: CGSize) {
        self.init(
            topLeft: observation.topLeft.toImageCoordinates(imageSize, origin: .upperLeft),
            topRight: observation.topRight.toImageCoordinates(imageSize, origin: .upperLeft),
            bottomRight: observation.bottomRight.toImageCoordinates(imageSize, origin: .upperLeft),
            bottomLeft: observation.bottomLeft.toImageCoordinates(imageSize, origin: .upperLeft)
        )
    }

    nonisolated func segment(from start: CGFloat, to end: CGFloat) -> TextQuadrilateral {
        TextQuadrilateral(
            topLeft: topLeft.interpolated(to: topRight, fraction: start),
            topRight: topLeft.interpolated(to: topRight, fraction: end),
            bottomRight: bottomLeft.interpolated(to: bottomRight, fraction: end),
            bottomLeft: bottomLeft.interpolated(to: bottomRight, fraction: start)
        )
    }
}

nonisolated struct ScannedFrame: Sendable {
    let size: CGSize
    let documents: [ScannedDocument]

    var wordBoxes: [TextQuadrilateral] { documents.flatMap(\.words).flatMap(\.boxes) }

    func word(at point: CGPoint, in viewport: CGSize) -> (word: ScannedWord, text: String)? {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        let pointInImage = point.applying(ImageViewport(imageSize: size, viewport: viewport).transform.inverted())
        for document in documents {
            if let word = document.words.first(where: { $0.contains(pointInImage) }) {
                return (word, document.text)
            }
        }
        return nil
    }
}

nonisolated struct ImageViewport {
    let scale: CGFloat
    let transform: CGAffineTransform

    init(imageSize: CGSize, viewport: CGSize) {
        let scale = max(viewport.width / imageSize.width, viewport.height / imageSize.height)
        self.scale = scale
        let displayedSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: (viewport.width - displayedSize.width) / 2,
            ty: (viewport.height - displayedSize.height) / 2
        )
    }
}
