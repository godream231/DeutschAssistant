import AVFoundation
import Combine
import SwiftUI

struct ReaderView: View {
    @Binding var provider: LookupProvider
    let onKeyDeleted: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var camera = ReaderCamera()
    @State private var captureRequest: UUID?
    @State private var still: CameraStill?
    @State private var frozen: ScannedFrame?
    @State private var selectedWord: ScannedWord?
    @State private var captureMessage: String?
    @State private var lookup: Lookup?
    @State private var lookupRequest: LookupRequest?
    @State private var showSettings = false

    private struct LookupRequest {
        let id = UUID()
        let context: WordLookupContext
        let kind: LookupKind
    }

    private enum LookupKind {
        case word, sentence
    }

    private enum Lookup {
        case loading
        case definition(WordDefinition)
        case translation(String)
        case failed(String)
    }

    private var shouldScan: Bool { scenePhase == .active && still == nil && !showSettings }

    var body: some View {
        GeometryReader { controls in
            ZStack(alignment: .top) {
                cameraView.ignoresSafeArea()

                topOverlay(maxHeight: controls.size.height)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task(id: shouldScan) { await camera.setActive(shouldScan) }
        .task(id: captureRequest) {
            if let captureRequest { await capturePage(request: captureRequest) }
        }
        .task(id: still?.id) {
            if let still, frozen == nil { await recognizePage(still) }
        }
        .task(id: lookupRequest?.id) {
            if let lookupRequest { await performLookup(lookupRequest) }
        }
        .onChange(of: shouldScan) { _, isLive in
            if !isLive, still == nil { captureRequest = nil }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: AVCaptureSession.wasInterruptedNotification,
            object: camera.scanner.session
        ).receive(on: DispatchQueue.main)) { _ in
            camera.clearLiveWords()
        }
        .onDisappear { camera.stop() }
        .sheet(isPresented: $showSettings) {
            KeySettingsView(provider: $provider) {
                camera.stop()
                onKeyDeleted()
            }
        }
    }

    private func topOverlay(maxHeight: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                if still != nil, let lookup, let lookupRequest {
                    result(lookup, request: lookupRequest, maxHeight: min(170, maxHeight * 0.46))
                        .id(lookupRequest.id)
                }
                if let instruction {
                    Text(instruction)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 12))
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: 420, alignment: .leading)
            Spacer(minLength: 0)
            if still == nil, captureRequest == nil {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
        }
    }

    private var cameraView: some View {
        ZStack {
            Color.black
            if let still {
                FrozenPageView(
                    still: still,
                    frame: frozen,
                    selectedWord: selectedWord,
                    onWordTap: { lookUp($0, in: $1, kind: .word) },
                    onWordDoubleTap: { lookUp($0, in: $1, kind: .sentence) },
                    onDismiss: scanAgain
                )
                .id(still.id)
            } else {
                CameraPreview(scanner: camera.scanner) { angle in
                    // UIKit can report a rotation during a SwiftUI update.
                    Task { @MainActor in camera.updateRotation(angle) }
                }
                .overlay {
                    if let frame = camera.liveFrame {
                        WordOverlay(imageSize: frame.size, words: frame.words)
                    }
                }
                if camera.status == .ready {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: beginCapture)
                        .accessibilityLabel("Live camera")
                        .accessibilityHint("Tap to capture text.")
                } else {
                    cameraStatus.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func beginCapture() {
        guard shouldScan, camera.status == .ready, captureRequest == nil else { return }
        captureMessage = nil
        captureRequest = UUID()
    }

    private var cameraStatus: some View {
        VStack(spacing: 8) {
            switch camera.status {
            case .starting:
                ProgressView().tint(.white)
            case .denied:
                Text("Allow camera access to scan a page.")
                    .multilineTextAlignment(.center)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.bordered)
                .tint(ReaderColors.yellow)
            case .unavailable:
                Text("A rear camera is required to scan a page.")
                    .multilineTextAlignment(.center)
            case .ready:
                EmptyView()
            }
        }
        .padding(16)
        .foregroundStyle(.white)
    }

    private var instruction: String? {
        if let captureMessage { return captureMessage }
        if captureRequest != nil { return "Capturing the page…" }
        guard still != nil else { return nil }
        guard let frozen else { return "Recognizing the captured page…" }
        if !frozen.documents.contains(where: { !$0.words.isEmpty }) {
            return "No words found. Move your thumb back and forth quickly to scan again."
        }
        return selectedWord == nil ? "Pinch to zoom. Tap for a word or double-tap for its sentence. Swipe back and forth quickly to scan again." : nil
    }

    private func lookUp(_ word: ScannedWord, in text: String, kind: LookupKind) {
        guard let context = WordLookupContext(word: word, text: text) else { return }
        selectedWord = word
        lookup = .loading
        lookupRequest = LookupRequest(context: context, kind: kind)
    }

    private func result(_ lookup: Lookup, request: LookupRequest, maxHeight: CGFloat) -> some View {
        let word = request.context.word
        let content = VStack(alignment: .leading, spacing: 6) {
            switch lookup {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(request.kind == .word ? "Looking up \(word)…" : "Translating sentence…")
                }
            case .definition(let definition):
                Text(definition.translation)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                let dictionaryForm = [definition.article, definition.lemma].filter { !$0.isEmpty }.joined(separator: " ")
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(dictionaryForm)
                        .font(.headline)
                    if word != definition.lemma {
                        Text(word)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                Text(definition.grammar)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                Text(definition.example)
                    .font(.subheadline)
            case .translation(let translation):
                Text(translation)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(request.context.sourceSentence)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
            case .failed(let message):
                Text(message)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)

        return ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: maxHeight)
        .foregroundStyle(.white)
        .background(.black.opacity(0.83), in: RoundedRectangle(cornerRadius: 14))
    }

    private func scanAgain() {
        lookupRequest = nil
        lookup = nil
        frozen = nil
        selectedWord = nil
        still = nil
        captureMessage = nil
    }

    private func capturePage(request: UUID) async {
        // Give the phone a moment to settle after the tap before taking the next camera frame.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, captureRequest == request, shouldScan else { return }
        let page = await camera.scanner.captureStill()
        guard !Task.isCancelled, captureRequest == request, shouldScan else { return }
        captureRequest = nil
        if let page {
            camera.stop()
            still = page
        } else {
            captureMessage = "Couldn’t capture the page. Tap the camera preview to try again."
        }
    }

    private func recognizePage(_ still: CameraStill) async {
        do {
            let frame = try await still.recognize()
            guard !Task.isCancelled, self.still?.id == still.id else { return }
            frozen = frame
        } catch {
            guard !Task.isCancelled, self.still?.id == still.id else { return }
            captureMessage = "Couldn’t recognize the page. Move your thumb back and forth quickly to try again."
        }
    }

    private func performLookup(_ request: LookupRequest) async {
        guard !Task.isCancelled, lookupRequest?.id == request.id else { return }
        let provider = provider
        do {
            guard let key = try APIKeyStore.read(for: provider) else {
                lookup = .failed("Open Settings from the camera to add your \(provider.name) API key.")
                return
            }
            let service = WordLookupService(provider: provider)
            let result: Lookup
            switch request.kind {
            case .word:
                result = .definition(try await service.lookup(request.context, using: key))
            case .sentence:
                result = .translation(try await service.translateSentence(request.context, using: key))
            }
            try Task.checkCancellation()
            guard lookupRequest?.id == request.id else { return }
            lookup = result
        } catch {
            guard !Task.isCancelled, lookupRequest?.id == request.id else { return }
            lookup = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn’t read your saved API key. Unlock your device and try again.")
        }
    }
}

private final class ReaderCamera: ObservableObject {
    enum Status {
        case starting, ready, denied, unavailable
    }

    @Published var status = Status.starting
    @Published private(set) var liveFrame: LiveWordFrame?
    private var rotation: CGFloat = 90
    private var receivingFrames = false

    lazy var scanner = CameraScanner(
        onFrame: { [weak self] frame in
            guard let self, self.receivingFrames, frame.rotation == self.rotation else { return }
            self.liveFrame = frame
        },
        onFailure: { [weak self] in self?.status = .unavailable }
    )

    func setActive(_ active: Bool) async {
        guard active else {
            stop()
            return
        }

        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
        default: allowed = false
        }
        guard !Task.isCancelled else { return }
        guard allowed else {
            status = .denied
            return
        }
        status = .ready
        receivingFrames = true
        scanner.setRunning(true)
    }

    func updateRotation(_ angle: CGFloat) {
        guard angle != rotation else { return }
        rotation = angle
        clearLiveWords()
        scanner.setRotation(angle)
    }

    func clearLiveWords() {
        liveFrame = nil
    }

    func stop() {
        receivingFrames = false
        scanner.setRunning(false)
        clearLiveWords()
    }
}
