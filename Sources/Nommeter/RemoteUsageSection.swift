import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RemoteUsageSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var review: RemoteUsage.Review?
    @State private var outcome: String?
    @State private var host = ""
    @State private var copied = false

    private var command: String? {
        guard let script = Bundle.main.url(forResource: "export-codex-usage", withExtension: "py")
        else { return nil }
        return RemoteUsage.exportCommand(host: host.trimmingCharacters(in: .whitespacesAndNewlines), script: script)
    }

    var body: some View {
        Section("Remote usage (Experimental)") {
            Text("Preview a Codex usage export before adding it to history. Imported usage is listed under Remote Codex (unassigned).")
                .font(.callout).foregroundStyle(.secondary)
            LabeledContent {
                HStack {
                    TextField("SSH host alias", text: $host)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 180)
                        .onChange(of: host) { _ in copied = false }
                    Button(copied ? "Copied" : "Copy export command") {
                        guard let command else { return }
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(command, forType: .string)
                    }
                    .disabled(command == nil)
                }
            } label: {
                Text("1. Export from an SSH host")
                Text("Enter an SSH alias you already use, then paste the command into Terminal on this Mac.")
            }
            LabeledContent {
                Button("Preview remote usage…", action: choose)
                    .disabled(model.result == nil || model.historyBusy)
            } label: {
                Text("2. Preview the export")
                Text("Find the JSON file in Nommeter Exports in your home folder.")
            }
            if let outcome { Text(verbatim: outcome).font(.callout).textSelection(.enabled) }
        }
        .sheet(item: $review) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("Remote usage (Experimental)").font(.headline)
                LabeledContent("Missing responses", value: item.entries.count.formatted())
                LabeledContent("Tokens to add", value: item.tokens.formatted())
                LabeledContent("Duplicates skipped", value: item.duplicates.formatted())
                LabeledContent("Conflicts skipped", value: item.conflicts.formatted())
                if item.expired > 0 { LabeledContent("Outside history retention", value: item.expired.formatted()) }
                if item.package.skippedFiles > 0 { LabeledContent("Unreadable source logs", value: item.package.skippedFiles.formatted()) }
                HStack {
                    Spacer()
                    Button("Cancel") { review = nil }.keyboardShortcut(.cancelAction)
                    Button("Import usage") { add(item) }.disabled(item.entries.isEmpty || model.historyBusy)
                }
            }
            .padding(22).frame(width: 420)
            .environment(\.locale, AppLanguage.current.locale)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        let folder = realHome.appendingPathComponent(RemoteUsage.exportFolder, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outcome = nil
        Task { @MainActor in
            do { review = try await model.historyTask { try $0.previewRemoteUsage(from: url) } }
            catch { outcome = error.localizedDescription }
        }
    }

    private func add(_ item: RemoteUsage.Review) {
        review = nil
        Task { @MainActor in
            do {
                let added = try await model.historyTask { try $0.importRemoteUsage(item) }
                outcome = AppLanguage.current.format("Added %ld remote responses.", added)
                model.refresh()
            } catch { outcome = error.localizedDescription }
        }
    }
}
