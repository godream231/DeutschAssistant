import SwiftUI

struct KeySettingsView: View {
    @Binding var provider: LookupProvider
    let onKeyDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedProvider: LookupProvider
    @State private var draft = ""
    @State private var hasKey = false
    @State private var confirmDelete = false
    @State private var error: String?

    init(provider: Binding<LookupProvider>, onKeyDeleted: @escaping () -> Void) {
        _provider = provider
        _selectedProvider = State(initialValue: provider.wrappedValue)
        self.onKeyDeleted = onKeyDeleted
    }

    private var canUseProvider: Bool { hasKey || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LookupProviderPicker(provider: $selectedProvider)
                } header: {
                    Text("Lookup provider")
                } footer: {
                    Text(selectedProvider.modelDescription)
                    if selectedProvider != provider {
                        Text("Currently using \(provider.name)")
                    }
                }

                Section("\(selectedProvider.name) API key") {
                    if hasKey {
                        Label("Saved on this device", systemImage: "lock.fill")
                    } else {
                        APIKeyField(provider: selectedProvider, draft: $draft, onSubmit: useProvider)
                    }
                    if !hasKey || selectedProvider != provider {
                        Button(hasKey ? "Use \(selectedProvider.name)" : "Save and use \(selectedProvider.name)",
                               action: useProvider)
                            .disabled(!canUseProvider)
                    }
                    if hasKey {
                        Button("Delete API key", role: .destructive) { confirmDelete = true }
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Delete the saved \(selectedProvider.name) API key?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete API key", role: .destructive, action: delete)
            }
            .onChange(of: selectedProvider, initial: true) { _, selected in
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
        .presentationDetents([.medium, .large])
    }

    private func useProvider() {
        guard canUseProvider else { return }
        do {
            if !hasKey { try APIKeyStore.save(draft, for: selectedProvider) }
            draft = ""
            provider = selectedProvider
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() {
        do {
            try APIKeyStore.delete(for: selectedProvider)
            hasKey = false
            error = nil
            if selectedProvider == provider {
                dismiss()
                onKeyDeleted()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LookupProviderPicker: View {
    @Binding var provider: LookupProvider

    var body: some View {
        Picker("Lookup provider", selection: $provider) {
            ForEach(LookupProvider.allCases) { option in
                Text(option.name).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }
}

struct APIKeyField: View {
    let provider: LookupProvider
    @Binding var draft: String
    let onSubmit: () -> Void

    var body: some View {
        SecureField("\(provider.name) API key", text: $draft)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.go)
            .onSubmit(onSubmit)
    }
}
