// <module id="HID.Evidence" version="1.0.0" domain="DOM-TOOLING" layer="LAY-IO">
//   <purpose>Evidence records for GRACE 7: one JSON line per fact that proves an invariant (requirement -> expectation -> invariant -> log). The checkers in scripts/grace7 read these lines; tests assert on them.</purpose>
//   <context>Lives in HID, the lowest module, so HID and Core can both emit. No sink = no file and almost no cost (a lock and a nil check), which matters because some proof points sit on the render path. The sink comes from AKP_EVIDENCE_DIR (swift test via scripts/grace7/regression_gate.py, or the app launched with it for a manual hardware run) or from configure(file:). Ported from Datum's EAModel.Evidence.</context>
//   <depends>Foundation</depends>
//   <map>
//     <symbol name="EvidenceRecord">one JSON line: ts, seq, run, event, module, inv, req, exp, verdict, data, human</symbol>
//     <symbol name="EvidenceRecord.Verdict">pass, fail or info</symbol>
//     <symbol name="Evidence.configure">set or clear the sink file</symbol>
//     <symbol name="Evidence.currentSink">the file evidence goes to now (nil = off)</symbol>
//     <symbol name="Evidence.emit">append a record when a sink exists; returns it</symbol>
//     <symbol name="Evidence.read">decode the records of a JSONL file</symbol>
//   </map>
//   <invariant id="INV-TOOLING-EVIDENCE-1" checks="REQ-TOOLING-EVIDENCE" accepts="EXP-TOOLING-EVIDENCE" proof="evidence.self-test" logs="evidence"/>
//   <changes>[v1.0.0 — GRACE 7 port: created]</changes>
// </module>

import Foundation

public struct EvidenceRecord: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable { case pass, fail, info }
    public var ts: String
    public var seq: Int
    public var run: String
    public var event: String
    public var module: String
    public var inv: String
    public var req: String
    public var exp: String
    public var verdict: Verdict
    public var data: [String: String]
    public var human: String
}

public enum Evidence {
    private static let lock = NSLock()
    private static var sink: URL?
    private static var seq = 0
    private static var envChecked = false
    public static let run = UUID().uuidString

    /// The file evidence goes to now, resolving AKP_EVIDENCE_DIR on first use (nil = off).
    public static var currentSink: URL? {
        lock.lock(); defer { lock.unlock() }
        resolveEnv()
        return sink
    }

    private static func resolveEnv() {
        guard !envChecked else { return }
        envChecked = true
        if let dir = ProcessInfo.processInfo.environment["AKP_EVIDENCE_DIR"], !dir.isEmpty {
            let d = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            sink = d.appendingPathComponent("evidence-\(run).jsonl")
        }
    }

    /// Set the JSONL file evidence goes to (nil = off). Creates the folder.
    public static func configure(file: URL?) {
        lock.lock(); defer { lock.unlock() }
        envChecked = true
        sink = file
        if let f = file {
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
    }

    /// Append one record when a sink exists. Never throws: evidence must not break the work it observes.
    @discardableResult
    public static func emit(_ event: String, module: String, inv: String, req: String, exp: String,
                            verdict: EvidenceRecord.Verdict, data: [String: String] = [:],
                            human: String) -> EvidenceRecord? {
        lock.lock(); defer { lock.unlock() }
        resolveEnv()
        guard let url = sink else { return nil }
        seq += 1
        let r = EvidenceRecord(ts: ISO8601DateFormatter().string(from: Date()), seq: seq, run: run,
                               event: event, module: module, inv: inv, req: req, exp: exp,
                               verdict: verdict, data: data, human: human)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var line = try? enc.encode(r) else { return nil }
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: line)
        } else {
            try? line.write(to: url)
        }
        return r
    }

    /// Records of one JSONL file (unreadable lines are skipped).
    public static func read(_ url: URL) -> [EvidenceRecord] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap {
            try? JSONDecoder().decode(EvidenceRecord.self, from: Data($0.utf8))
        }
    }
}
