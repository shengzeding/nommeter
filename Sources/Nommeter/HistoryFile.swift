import Foundation

/// A history file the app keeps on its own (the ledger, the limit history). The logs these numbers came
/// from may be gone, so a file is never replaced by something the app could not read:
///  - records that fail to decode (written by a newer version, say) are skipped, and the original file is
///    copied aside before the next save drops them;
///  - a file that can't be read at all is renamed aside and the daily backup is used instead;
///  - if the file can't be moved aside either, saving stays off for this run.
final class HistoryFile {
    let url: URL
    private(set) var writable = true
    private(set) var notes: [String] = []
    static let backupAge: TimeInterval = 86_400

    init(_ url: URL) { self.url = url }

    var backupURL: URL { sibling("backup") }

    /// Every file of this history: the file itself, its backup, and copies set aside.
    var allFiles: [URL] {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent + "."
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return [url] + names.filter { $0 != url.lastPathComponent && $0.hasPrefix(stem) && $0.hasSuffix(".json") }.map { folder.appendingPathComponent($0) }
    }

    /// Reads the file. `decode` returns the value and how many records it had to skip; it throws when the
    /// file as a whole is unreadable. Returns nil when there is nothing usable (a fresh start).
    func load<T>(_ decode: (Data) throws -> (T, skipped: Int)) -> T? {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            do {
                let (value, skipped) = try decode(try Data(contentsOf: url))
                if skipped > 0 {
                    note("\(skipped) unreadable records skipped")
                    // One copy per version of the file: an unchanged file loaded again isn't copied again.
                    let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
                    let folder = url.deletingLastPathComponent()
                    let prefix = url.deletingPathExtension().lastPathComponent + ".skipped-"
                    let copied = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).contains { name in
                        name.hasPrefix(prefix) && ((try? fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int) ?? -2) == size
                            && fm.contentsEqual(atPath: folder.appendingPathComponent(name).path, andPath: url.path)
                    }
                    if !copied, (try? fm.copyItem(at: url, to: sibling("skipped-" + Self.stamp()))) == nil { writable = false }
                }
                return value
            } catch {
                NSLog("%@: %@", url.lastPathComponent, error.localizedDescription)
                if (try? fm.moveItem(at: url, to: sibling("unreadable-" + Self.stamp()))) == nil {
                    writable = false
                    note("unreadable and could not be set aside; saving is off")
                    return nil
                }
                note("unreadable, set aside")
            }
        }
        // No usable file: fall back to the daily backup (it is deleted along with the file by Clear History).
        guard fm.fileExists(atPath: backupURL.path) else { return nil }
        do {
            let (value, _) = try decode(try Data(contentsOf: backupURL))
            note("restored from backup")
            return value
        } catch {
            note("backup unreadable too")
            return nil
        }
    }

    /// Writes the file atomically. Once a day, the copy being replaced becomes the backup first.
    func save(_ data: Data) throws {
        guard writable else { throw CocoaError(.fileWriteNoPermission) }
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let backupDate = (try? fm.attributesOfItem(atPath: backupURL.path)[.modificationDate] as? Date) ?? nil
            if backupDate.map({ Date().timeIntervalSince($0) >= Self.backupAge }) ?? true {
                // A failed backup must not stop the save.
                if let current = try? Data(contentsOf: url) { try? current.write(to: backupURL, options: .atomic) }
            }
        }
        try data.write(to: url, options: .atomic)
    }

    /// Removes the file, its backup and any copies set aside (Clear History).
    func removeAll() throws {
        // Remove rotated copies first so an interrupted clear cannot revive an older backup.
        for file in allFiles.reversed() {
            do { try FileManager.default.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile { continue }
        }
        writable = true
        notes = []
    }

    private func sibling(_ tag: String) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "." + tag + ".json")
    }

    private func note(_ text: String) {
        let line = url.lastPathComponent + ": " + text
        notes.append(line)
        NSLog("%@", line)
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

/// Decodes a value when it can and nil when it can't, so one bad record doesn't sink the whole file.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
