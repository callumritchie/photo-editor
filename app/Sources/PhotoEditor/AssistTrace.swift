// A local log of Assist requests and what you did with each answer, for evals (evals/README.md).
// One JSON object per line in ~/Library/Application Support/Fixtone/assist-traces.jsonl:
//   {"type":"request", "id", "ts", "kind", "imageId", "fileName", "prompt", "history", "selection",
//    "settings", "model", "answer" (Claude's parsed answer, or "error"), "costUsd", "latencyMs"}
//   {"type":"outcome", "trace", "ts", "outcome": "applied" | "discarded" | "followedUp", "off", "amount"}
// It never holds image data, the API key or folder paths (only the file name). It stays on this Mac;
// Settings › AI turns it off, reveals it and clears it. Saved answers loaded for snapshots are not logged.

import AppKit
import Foundation

enum AssistTraceLog {
    private static let queue = DispatchQueue(label: "fixtone.assist-trace", qos: .utility)
    private static let key = "assistTraceLog"

    /// On unless turned off in Settings › AI.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// PE_TRACE_LOG=<file> (dev only) keeps test runs out of your real log.
    static var url: URL {
        if let p = ProcessInfo.processInfo.environment["PE_TRACE_LOG"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(BrandMigration.newName)/assist-traces.jsonl")
    }

    static var sizeDescription: String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return bytes == 0 ? "Empty" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// Log a request and its answer; returns the trace id for its outcome.
    @discardableResult
    static func request(kind: String, imageId: Int64?, fileName: String?, prompt: String, history: [[String: Any]] = [],
                        selection: [String: Any]? = nil, settings: Any? = nil, model: String, answer: String,
                        latency: TimeInterval) -> String? {
        guard enabled else { return nil }
        let id = UUID().uuidString
        var o: [String: Any] = ["type": "request", "id": id, "ts": ISO8601DateFormatter().string(from: Date()),
                                "kind": kind, "prompt": prompt, "model": model, "latencyMs": Int(latency * 1000)]
        if let imageId { o["imageId"] = imageId }
        if let fileName { o["fileName"] = fileName }
        if !history.isEmpty { o["history"] = history }
        if let selection { o["selection"] = selection }
        if let settings { o["settings"] = settings }
        if let parsed = try? JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any] {
            o["answer"] = parsed
            if let c = parsed["costUsd"] as? Double ?? (parsed["proposal"] as? [String: Any])?["costUsd"] as? Double { o["costUsd"] = c }
        } else {
            o["answer"] = ["error": answer]
        }
        append(o)
        return id
    }

    static func outcome(_ trace: String?, _ outcome: String, off: Set<String> = [], amount: Double = 1) {
        guard enabled, let trace else { return }
        append(["type": "outcome", "trace": trace, "ts": ISO8601DateFormatter().string(from: Date()),
                "outcome": outcome, "off": off.sorted(), "amount": amount])
    }

    /// Your thumbs on an answer or one of its suggestions (and, for a thumbs-down, why), for the evals.
    static func feedback(_ trace: String?, target: String, vote: Int?, text: String? = nil, reason: String? = nil) {
        guard enabled, let trace else { return }
        var o: [String: Any] = ["type": "feedback", "trace": trace, "ts": ISO8601DateFormatter().string(from: Date()),
                                "target": target, "vote": vote ?? 0]
        if let text { o["text"] = text }
        if let reason { o["reason"] = reason }
        append(o)
    }

    static func clear() {
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    static func reveal() {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private static func append(_ o: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(o), let data = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
        let target = url
        queue.async {
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let h = try? FileHandle(forWritingTo: target) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data + Data("\n".utf8))
            } else {
                try? (data + Data("\n".utf8)).write(to: target)
            }
        }
    }
}
