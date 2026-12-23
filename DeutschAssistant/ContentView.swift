import SwiftUI

struct ContentView: View {
    private enum KeyStatus {
        case loading, needed, saved, unavailable
    }

    @AppStorage("reader.lookupProvider") private var provider = LookupProvider.openAI
    @State private var keyStatus = KeyStatus.loading

    var body: some View {
        Group {
            switch keyStatus {
            case .loading:
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.ignoresSafeArea())
            case .needed:
                KeySetupView(provider: provider) { selected in
                    provider = selected
                    keyStatus = .saved
                }
            case .saved:
                ReaderView(provider: $provider, onKeyDeleted: loadKeyStatus)
            case .unavailable:
                ContentUnavailableView {
                    Label("Keychain unavailable", systemImage: "lock")
                } description: {
                    Text("Unlock your device and try again.")
                } actions: {
                    Button("Try again", action: loadKeyStatus)
                }
            }
        }
        .task {
            if keyStatus == .loading { loadKeyStatus() }
        }
    }

    private func loadKeyStatus() {
        do {
            keyStatus = try APIKeyStore.read(for: provider) == nil ? .needed : .saved
        } catch {
            keyStatus = .unavailable
        }
    }
}

private struct KeySetupView: View {
    let onSave: (LookupProvider) -> Void

    @State private var provider: LookupProvider
    @State private var draft = ""
    @State private var error: String?
    @State private var hasKey = false

    init(provider: LookupProvider, onSave: @escaping (LookupProvider) -> Void) {
        _provider = State(initialValue: provider)
        self.onSave = onSave
    }

    private var canStart: Bool { hasKey || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "book.closed.fill")
                    .font(.title2)
                    .padding(14)
                    .background(ReaderColors.yellow, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Deutsch Assistant")
                        .font(.system(.largeTitle, design: .serif, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose a lookup provider and save its API key in this device’s Keychain.")
                        .foregroundStyle(ReaderColors.mutedInk)
                }

                VStack(alignment: .leading, spacing: 10) {
                    LookupProviderPicker(provider: $provider)
                    if hasKey {
                        Label("API key saved on this device", systemImage: "lock.fill")
                    } else {
                        APIKeyField(provider: provider, draft: $draft, onSubmit: save)
                            .padding(14)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }

                Button(action: save) {
                    Text(hasKey ? "Start reading" : "Save and start")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(ReaderColors.yellow, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                .opacity(canStart ? 1 : 0.5)
            }
            .frame(maxWidth: 450, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(ReaderColors.ink)
        .background(ReaderColors.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
        .onChange(of: provider, initial: true) { _, selected in
            draft = ""
            error = nil
            do {
                hasKey = try APIKeyStore.read(for: selected) != nil
            } catch {
                hasKey = false
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        guard canStart else { return }
        do {
            if !hasKey { try APIKeyStore.save(draft, for: provider) }
            draft = ""
            onSave(provider)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ReaderColors {
    static let paper = Color(red: 0.98, green: 0.97, blue: 0.93)
    static let ink = Color(red: 0.12, green: 0.16, blue: 0.13)
    static let mutedInk = Color(red: 0.30, green: 0.34, blue: 0.30)
    static let yellow = Color(red: 1.00, green: 0.90, blue: 0.55)
    static let green = Color(red: 0.58, green: 0.95, blue: 0.66)
}
