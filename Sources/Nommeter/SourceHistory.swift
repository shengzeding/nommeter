import SwiftUI

/// Settings → Data: clear the saved history of one source, with a safety copy kept for 30 days.
enum SafetyCopies {
    static let keepDays = 30
    static var folder: URL { Ledger.url.deletingLastPathComponent().appendingPathComponent("Safety copies", isDirectory: true) }

    struct Copy: Identifiable {
        let url: URL
        let provider: String
        let created: Date
        var id: URL { url }
        var expires: Date { Calendar.current.date(byAdding: .day, value: keepDays, to: created) ?? created }
    }

    /// Names are "<Provider>-<unix seconds>.nommeter". Copies older than 30 days are deleted when this runs.
    static func list(now: Date = Date()) -> [Copy] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var copies: [Copy] = []
        for url in items where url.pathExtension == "nommeter" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count == 2, let seconds = TimeInterval(parts[1]) else { continue }
            let copy = Copy(url: url, provider: String(parts[0]), created: Date(timeIntervalSince1970: seconds))
            if now > copy.expires { try? FileManager.default.removeItem(at: url) } else { copies.append(copy) }
        }
        return copies.sorted { $0.created > $1.created }
    }

    static func newURL(for provider: Provider, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(provider.rawValue)-\(Int(now.timeIntervalSince1970)).nommeter")
    }
}

struct SourceHistorySection: View {
    @EnvironmentObject private var model: AppModel
    @State private var provider = Provider.opencode
    @State private var confirm = false
    @State private var showSheet = false
    @State private var message: String?
    @State private var copies = SafetyCopies.list()
    @State private var restoring: SafetyCopies.Copy?

    var body: some View {
        Section {
            LabeledContent {
                HStack {
                    Picker("Source", selection: $provider) {
                        ForEach(Provider.accountSources, id: \.self) { Text(verbatim: $0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Button("Clear…", role: .destructive) { confirm = true }.disabled(model.historyBusy)
                }
            } label: {
                Text("Clear one source")
                Text("Forgets the saved history of just that source. A safety copy is kept for 30 days and can be restored below.")
            }
            .confirmationDialog(AppLanguage.current.format("Clear the saved history of %@?", provider.displayName), isPresented: $confirm) {
                Button("Continue…", role: .destructive) { showSheet = true }
            } message: {
                Text("Only this source is cleared. A safety copy is saved first. Only wanting it out of the totals? Turn off “Count usage and cost” in Accounts instead; nothing is deleted.")
            }
            .sheet(isPresented: $showSheet) {
                ClearSourceSheet(provider: provider) { text in
                    showSheet = false
                    if let text { message = text }
                    copies = SafetyCopies.list()
                }
                .environment(\.locale, AppLanguage.current.locale)
            }
            ForEach(copies) { copy in
                LabeledContent {
                    Button("Restore…") { restoring = copy }.disabled(model.historyBusy)
                } label: {
                    Text(verbatim: copy.provider)
                    Text(AppLanguage.current.format("Cleared %@ · kept until %@",
                                                    copy.created.formatted(date: .abbreviated, time: .shortened),
                                                    copy.expires.formatted(date: .abbreviated, time: .omitted)))
                }
            }
            if let message { Text(verbatim: message).font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog(AppLanguage.current.format("Restore %@’s history?", restoring?.provider ?? ""),
                            isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Restore") { restore() }
            Button("Cancel", role: .cancel) { restoring = nil }
        } message: {
            Text("Only missing records are added. Existing history is kept.")
        }
    }

    private func restore() {
        guard let copy = restoring else { return }
        restoring = nil
        Task { @MainActor in
            do {
                let backup = try HistoryBackup.read(from: copy.url)
                let change = try await model.historyTask { try $0.restoreBackup(backup) }
                message = AppLanguage.current.format("Added %ld responses and %ld quota samples.", change.replies, change.samples)
            } catch {
                message = error.localizedDescription
            }
            model.refresh()
        }
    }
}

private struct ClearSourceSheet: View {
    let provider: Provider
    let done: (String?) -> Void
    @EnvironmentObject private var model: AppModel
    @State private var understood = false
    @State private var typed = ""
    @State private var saved: ScanStore.HistoryCounts?

    private var word: String { provider.displayName }
    private var ready: Bool { understood && typed.trimmingCharacters(in: .whitespaces).lowercased() == word.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(AppLanguage.current.format("Clear the saved history of %@?", provider.displayName), systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 6) {
                if let saved {
                    Text(AppLanguage.current.format("This will remove %ld saved responses and %ld quota samples.", saved.replies, saved.samples))
                } else {
                    ProgressView().controlSize(.small)
                }
                Text("Those still in logs on this Mac are read again. Those whose logs are gone are only kept in the safety copy.")
                Text(AppLanguage.current.format("A safety copy is saved first and kept for %ld days. Restore it in Settings → Data.", SafetyCopies.keepDays))
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle("I understand the history of this source will be removed from the totals.", isOn: $understood)
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLanguage.current.format("Type %@ to confirm:", word))
                TextField(word, text: $typed).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.defaultAction)
                Button("Clear History", role: .destructive) { clear() }
                    .disabled(saved == nil || !ready || model.historyBusy)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task {
            do { saved = try await model.historyTask { $0.historyCounts(for: provider) } }
            catch { done(error.localizedDescription) }
        }
    }

    private func clear() {
        Task { @MainActor in
            guard let saved else { return }
            let target = provider
            do {
                let url = try SafetyCopies.newURL(for: target)
                let removed = try await model.historyTask { try $0.clearHistory(of: target, safetyCopy: url, expected: saved) }
                done(removed == 0 && saved.samples == 0
                     ? AppLanguage.current.format("%@ had no saved history.", target.displayName)
                     : AppLanguage.current.format("Cleared %ld responses and %ld quota samples for %@. A safety copy is kept for %ld days.", removed, saved.samples, target.displayName, SafetyCopies.keepDays))
            } catch {
                done(error.localizedDescription)
            }
            model.refresh()
        }
    }
}
