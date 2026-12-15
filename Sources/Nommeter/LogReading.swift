import Foundation

/// The user's real home folder (inside the sandbox, NSHomeDirectory() points at the app container).
let realHome: URL = {
    if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
        return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
}()

/// Calls `body` for each complete line (ending in a line break) that contains at least one string in `any`.
/// Returns the bytes up to and including the last line break, and the last line if it has no line break
/// yet and passes the filter.
func forEachLine(in data: Data, any: [String], _ body: (Data) -> Void) -> (complete: Int, partial: Data?) {
    let anyBytes = any.map { Array($0.utf8) }
    return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (Int, Data?) in
        guard let base = raw.baseAddress else { return (0, nil) }
        let count = raw.count
        var start = 0
        while start < count {
            guard let nl = memchr(base + start, 0x0A, count - start) else { break }
            let end = base.distance(to: UnsafeRawPointer(nl))
            let length = end - start
            if length > 0 {
                let line = base + start
                if anyBytes.isEmpty || anyBytes.contains(where: { nb in
                    nb.withUnsafeBytes { memmem(line, length, $0.baseAddress, $0.count) } != nil
                }) {
                    body(Data(bytes: line, count: length))
                }
            }
            start = end + 1
        }
        guard start < count else { return (start, nil) }
        let line = base + start, length = count - start
        let passes = anyBytes.isEmpty || anyBytes.contains { nb in
            nb.withUnsafeBytes { memmem(line, length, $0.baseAddress, $0.count) } != nil
        }
        return (start, passes ? Data(bytes: line, count: length) : nil)
    }
}

private let isoFrac: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

private let earliestLogDate = Date(timeIntervalSince1970: 1_577_836_800)   // 2020-01-01

func parseTimestamp(_ s: String?) -> Date? {
    guard let s, let date = isoFrac.date(from: s) ?? isoPlain.date(from: s) else { return nil }
    return validLogDate(date)
}

func parseFutureTimestamp(_ s: String?) -> Date? {
    guard let s, let date = isoFrac.date(from: s) ?? isoPlain.date(from: s) else { return nil }
    // Quota reset times can legitimately sit days or weeks ahead of now.
    return date >= earliestLogDate && date <= Date().addingTimeInterval(35 * 86_400) ? date : nil
}

func validLogDate(_ date: Date) -> Date? {
    // Outlier dates would stretch every chart.
    return date >= earliestLogDate && date <= Date().addingTimeInterval(86_400) ? date : nil
}

func double(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

/// Accesses individual JSON fields without materializing a whole transcript record.
/// Message content and tool output are never decoded by the scanner.
struct LogObject: Decodable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    private let values: KeyedDecodingContainer<Key>

    init(from decoder: any Decoder) throws {
        values = try decoder.container(keyedBy: Key.self)
    }

    func object(_ key: String) -> LogObject? { decode(LogObject.self, key) }
    func objects(_ key: String) -> [LogObject]? { decode([LogObject].self, key) }
    func string(_ key: String) -> String? { decode(String.self, key) }
    func bool(_ key: String) -> Bool? { decode(Bool.self, key) }
    func number(_ key: String) -> Double? { decode(Double.self, key) }
    func integer(_ key: String) -> Int {
        if let value = decode(Int.self, key) { return value }
        return number(key).flatMap { Int(exactly: $0.rounded(.towardZero)) } ?? 0
    }

    /// A token count, kept within 0…2⁴⁰ so a malformed value can't overflow (and crash) later sums.
    func tokens(_ key: String) -> Int { min(max(integer(key), 0), 1 << 40) }

    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        try? values.decodeIfPresent(type, forKey: Key(stringValue: key))
    }
}

struct LogFile {
    var url: URL
    var size: Int
    var mtime: Date
}

/// Other providers have their own file formats and must not receive Codex archives.
func listLogFiles(in folders: [URL], includeCodexZstd: Bool = false) -> [LogFile] {
    var out: [LogFile] = []
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    for folder in folders {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { continue }
        for case let url as URL in e {
            // Logs lie a few folders down (sessions/2026/12/01, projects/<project>/<session>/subagents/workflows/<run>,
            // six levels); deeper than ten is no log layout, only a runaway tree.
            if e.level > 10 { e.skipDescendants(); continue }
            guard url.pathExtension == "jsonl" || (includeCodexZstd && url.lastPathComponent.hasSuffix(".jsonl.zst")) else { continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            out.append(LogFile(url: url, size: v.fileSize ?? 0, mtime: v.contentModificationDate ?? .distantPast))
        }
    }
    return out
}
