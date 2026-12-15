import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let backupType = UTType(filenameExtension: "nommeter", conformingTo: .data) ?? .data

struct SaveBackupButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var outcome: String?

    var body: some View {
        Button("Save backup…") {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [backupType]
            let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
            panel.nameFieldStringValue = "Nommeter-\(stamp).nommeter"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try await model.historyTask { try $0.saveBackup(to: url) }
                    outcome = AppLanguage.current.format("Backup saved to %@", url.path)
                } catch {
                    outcome = error.localizedDescription
                }
            }
        }
        .disabled(model.result == nil || model.historyBusy)
        .alert("History backup", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } })) {
            Button("OK") { outcome = nil }
        } message: { Text(verbatim: outcome ?? "") }
    }
}

struct BackupSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var preview: HistoryBackup.Preview?
    @State private var outcome: String?

    var body: some View {
        Section("Backup & restore") {
            Text("Save usage and quota history separately from the app. The file is unencrypted and may include local paths. It excludes chats and sign-in credentials.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                SaveBackupButton()
                Button("Restore backup…", action: chooseBackup)
                    .disabled(model.historyBusy || model.result == nil)
                if model.historyBusy { ProgressView().controlSize(.small) }
            }
            if let outcome { Text(verbatim: outcome).font(.callout).textSelection(.enabled) }
        }
        .sheet(item: $preview) { item in
            VStack(alignment: .leading, spacing: 14) {
                Label("Restore history", systemImage: "clock.arrow.circlepath").font(.headline)
                LabeledContent("Backup created", value: item.backup.created.formatted(date: .abbreviated, time: .shortened))
                if let first = item.first, let last = item.last {
                    LabeledContent("Date range", value: first.formatted(date: .abbreviated, time: .omitted)
                                   + " – " + last.formatted(date: .abbreviated, time: .omitted))
                }
                Divider()
                LabeledContent("Missing responses", value: item.replies.formatted())
                LabeledContent("Missing quota samples", value: item.samples.formatted())
                if item.expired > 0 {
                    Text(AppLanguage.current.format("%ld older records fall outside your history retention period or the 90-day quota window.", item.expired))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Only missing records will be added. Existing history and settings are kept.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { preview = nil }.keyboardShortcut(.cancelAction)
                    Button("Restore") { restore(item) }
                        .disabled(item.replies + item.samples == 0 || model.historyBusy)
                }
            }
            .padding(22).frame(width: 420)
            .environment(\.locale, AppLanguage.current.locale)
        }
    }

    private func chooseBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [backupType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outcome = nil
        Task { @MainActor in
            do {
                preview = try await model.historyTask { try $0.previewBackup(from: url) }
            } catch {
                outcome = error.localizedDescription
            }
        }
    }

    private func restore(_ item: HistoryBackup.Preview) {
        preview = nil
        Task { @MainActor in
            do {
                let change = try await model.historyTask { try $0.restoreBackup(item.backup) }
                outcome = AppLanguage.current.format("Added %ld responses and %ld quota samples.", change.replies, change.samples)
            } catch {
                outcome = error.localizedDescription
            }
            model.refresh()
        }
    }
}
