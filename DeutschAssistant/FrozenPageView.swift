import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct FrozenPageView: UIViewControllerRepresentable {
    let still: CameraStill
    let frame: ScannedFrame?
    let selectedWord: ScannedWord?
    let onWordTap: (ScannedWord, String) -> Void
    let onWordDoubleTap: (ScannedWord, String) -> Void
    let onDismiss: () -> Void

    func makeUIViewController(context: Context) -> PageController {
        PageController(page: self)
    }

    func updateUIViewController(_ controller: PageController, context: Context) {
        controller.update(from: self)
    }

    final class PageController: UIViewController, UIScrollViewDelegate {
        private static let maximumMagnification: CGFloat = 4
        private let scrollView = UIScrollView()
        private let pageView = UIView()
        private let imageSize: CGSize
        private let wordOverlay = CapturedWordOverlay()
        private var page: FrozenPageView

        init(page: FrozenPageView) {
            let image = page.still.image
            imageSize = CGSize(width: image.width, height: image.height)
            self.page = page
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            scrollView.delegate = self
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.showsVerticalScrollIndicator = false
            scrollView.accessibilityLabel = "Captured page"
            scrollView.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Return to live camera") { [weak self] _ in
                    guard let self else { return false }
                    self.page.onDismiss()
                    return true
                }
            ]
            view.addSubview(scrollView)

            pageView.frame = CGRect(origin: .zero, size: imageSize)
            let photo = UIImageView(image: UIImage(cgImage: page.still.image))
            photo.frame = pageView.bounds
            pageView.addSubview(photo)
            scrollView.addSubview(pageView)
            scrollView.contentSize = imageSize

            wordOverlay.backgroundColor = .clear
            wordOverlay.isOpaque = false
            wordOverlay.contentMode = .redraw
            wordOverlay.isUserInteractionEnabled = false
            wordOverlay.accessibilityElementsHidden = true
            view.addSubview(wordOverlay)
            update(from: page)

            let singleTap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            doubleTap.numberOfTapsRequired = 2
            singleTap.require(toFail: doubleTap)
            scrollView.addGestureRecognizer(singleTap)
            scrollView.addGestureRecognizer(doubleTap)
            let scrub = PageScrubGestureRecognizer(target: self, action: #selector(scrubbed))
            scrub.cancelsTouchesInView = false
            scrollView.addGestureRecognizer(scrub)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let viewport = view.bounds.size
            let previousViewport = scrollView.bounds.size
            guard viewport.width > 0, viewport.height > 0, viewport != previousViewport else { return }

            let wasLaidOut = previousViewport.width > 0 && previousViewport.height > 0
            let previousCenter = CGPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY)
            let focus = wasLaidOut ? scrollView.convert(previousCenter, to: pageView)
                : CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
            let relativeZoom = wasLaidOut ? scrollView.zoomScale / scrollView.minimumZoomScale : 1

            scrollView.frame = view.bounds
            wordOverlay.frame = view.bounds
            let margins = UIEdgeInsets(top: viewport.height * 0.31, left: viewport.width * 0.26,
                                       bottom: viewport.height * 0.31, right: viewport.width * 0.26)
            scrollView.contentInset = margins
            let baseZoom = ImageViewport(imageSize: imageSize, viewport: viewport).scale
            scrollView.minimumZoomScale = baseZoom
            scrollView.maximumZoomScale = baseZoom * Self.maximumMagnification
            scrollView.setZoomScale(baseZoom * min(max(relativeZoom, 1), Self.maximumMagnification), animated: false)

            let center = pageView.convert(focus, to: scrollView)
            scrollView.contentOffset = CGPoint(
                x: min(max(center.x - viewport.width / 2, -margins.left),
                       scrollView.contentSize.width - viewport.width + margins.right),
                y: min(max(center.y - viewport.height / 2, -margins.top),
                       scrollView.contentSize.height - viewport.height + margins.bottom)
            )
            updateWordOverlayPosition()
        }

        func update(from page: FrozenPageView) {
            self.page = page
            wordOverlay.update(words: page.frame?.wordBoxes ?? [], selectedWord: page.selectedWord)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { pageView }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { updateWordOverlayPosition() }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { updateWordOverlayPosition() }

        private func updateWordOverlayPosition() {
            // Draw into the visible viewport while keeping the paths in image coordinates.
            guard wordOverlay.superview != nil else { return }
            let origin = pageView.convert(CGPoint.zero, to: wordOverlay)
            let scale = scrollView.zoomScale
            wordOverlay.imageToViewport = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x, ty: origin.y)
        }

        @objc private func tapped(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: pageView)
            guard let hit = page.frame?.word(at: point, in: imageSize) else { return }
            if gesture.numberOfTapsRequired == 2 {
                page.onWordDoubleTap(hit.word, hit.text)
            } else {
                page.onWordTap(hit.word, hit.text)
            }
        }

        @objc private func scrubbed() {
            page.onDismiss()
        }
    }
}

private final class CapturedWordOverlay: UIView {
    private var paths = WordOutlinePaths(words: [])
    private var selection = CGPath(rect: .zero, transform: nil)
    var imageToViewport = CGAffineTransform.identity {
        didSet {
            if oldValue != imageToViewport { setNeedsDisplay() }
        }
    }

    func update(words: [TextQuadrilateral], selectedWord: ScannedWord?) {
        paths = WordOutlinePaths(words: words)
        let fill = CGMutablePath()
        for box in selectedWord?.boxes ?? [] {
            fill.addPath(box.outline)
        }
        selection = fill
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.concatenate(imageToViewport)
        context.setFillColor(UIColor(ReaderColors.green.opacity(0.35)).cgColor)
        context.addPath(selection)
        context.fillPath()
        context.setLineJoin(.round)
        stroke(paths.whiteEdges, color: WordOutlineStyle.white, width: WordOutlineStyle.edgeWidth, in: context)
        stroke(paths.greenSegments, color: WordOutlineStyle.green, width: WordOutlineStyle.underlineWidth, in: context)
        stroke(paths.yellowSegments, color: WordOutlineStyle.yellow, width: WordOutlineStyle.underlineWidth, in: context)
    }

    private func stroke(_ path: CGPath, color: Color, width: CGFloat, in context: CGContext) {
        context.addPath(path)
        context.setStrokeColor(UIColor(color).cgColor)
        context.setLineWidth(width)
        context.strokePath()
    }
}

private final class PageScrubGestureRecognizer: UIGestureRecognizer {
    private var touch: UITouch?
    private var scrub: PageDismissScrub?

    // Let the scroll view keep handling taps, drags and pinches while watching for a scrub.
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, touches.count == 1, let first = touches.first, let viewport = view?.superview else {
            state = .failed
            return
        }
        touch = first
        scrub = PageDismissScrub(start: first.location(in: viewport), at: sampleTime(for: first),
                                 viewport: viewport.bounds.size)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch), let viewport = view?.superview else { return }
        for sample in event.coalescedTouches(for: touch) ?? [touch] {
            if scrub?.advance(to: sample.location(in: viewport), at: sampleTime(for: sample)) == true {
                state = .recognized
                return
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        touchesMoved(touches, with: event)
        if state == .possible { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func reset() {
        super.reset()
        touch = nil
        scrub = nil
    }

    private func sampleTime(for touch: UITouch) -> Date {
        Date(timeIntervalSinceReferenceDate: touch.timestamp)
    }
}
