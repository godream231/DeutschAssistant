import SwiftUI

struct WordOverlay: View {
    let imageSize: CGSize
    let words: [TextQuadrilateral]

    var body: some View {
        Canvas { context, viewport in
            guard viewport.width > 0, viewport.height > 0 else { return }
            let transform = ImageViewport(imageSize: imageSize, viewport: viewport).transform
            let visible = CGRect(origin: .zero, size: viewport).applying(transform.inverted())
            let visibleWords = words.filter { visible.intersects($0.outline.boundingBoxOfPath) }
            let paths = WordOutlinePaths(words: visibleWords, transform: transform)
            context.stroke(Path(paths.whiteEdges), with: .color(WordOutlineStyle.white),
                           style: StrokeStyle(lineWidth: WordOutlineStyle.edgeWidth, lineJoin: .round))
            context.stroke(Path(paths.greenSegments), with: .color(WordOutlineStyle.green), lineWidth: WordOutlineStyle.underlineWidth)
            context.stroke(Path(paths.yellowSegments), with: .color(WordOutlineStyle.yellow), lineWidth: WordOutlineStyle.underlineWidth)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum WordOutlineStyle {
    static let white = Color.white.opacity(0.95)
    static let green = ReaderColors.green.opacity(0.72)
    static let yellow = ReaderColors.yellow.opacity(0.72)
    static let edgeWidth: CGFloat = 0.9
    static let underlineWidth: CGFloat = 2.4
}

struct WordOutlinePaths {
    let whiteEdges: CGPath
    let greenSegments: CGPath
    let yellowSegments: CGPath

    init(words: [TextQuadrilateral], transform: CGAffineTransform = .identity) {
        let white = CGMutablePath()
        let green = CGMutablePath()
        let yellow = CGMutablePath()
        for word in words {
            let bottomLeft = word.bottomLeft.applying(transform)
            let bottomRight = word.bottomRight.applying(transform)
            white.addLines(between: [
                bottomLeft, word.topLeft.applying(transform), word.topRight.applying(transform), bottomRight
            ])

            let length = hypot(bottomRight.x - bottomLeft.x, bottomRight.y - bottomLeft.y)
            let segments = max(2, Int((length / 6).rounded()))
            for index in 0..<segments {
                let start = bottomLeft.interpolated(to: bottomRight, fraction: CGFloat(index) / CGFloat(segments))
                let end = bottomLeft.interpolated(to: bottomRight, fraction: CGFloat(index + 1) / CGFloat(segments))
                let path = index.isMultiple(of: 2) ? green : yellow
                path.move(to: start)
                path.addLine(to: end)
            }
        }
        whiteEdges = white
        greenSegments = green
        yellowSegments = yellow
    }
}
