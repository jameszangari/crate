import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The same palette as Bounce: graphite neutrals, hairline borders and macOS blue.
let accent = Color(red: 10 / 255, green: 132 / 255, blue: 1)
enum Theme {
    static let background = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)
    static let surface = Color(red: 0x18 / 255, green: 0x18 / 255, blue: 0x1b / 255)
    static let raised = Color(red: 0x1f / 255, green: 0x1f / 255, blue: 0x23 / 255)
    static let control = Color(red: 0x27 / 255, green: 0x27 / 255, blue: 0x2c / 255)
    static let controlHover = Color(red: 0x2c / 255, green: 0x2c / 255, blue: 0x32 / 255)
    static let secondaryText = Color(red: 0xa1 / 255, green: 0xa1 / 255, blue: 0xaa / 255)
}

/// Bounce's secondary button: graphite fill, hairline border and a white label. Blue is kept for the main action
/// (.borderedProminent) and for links.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { StyledButton(configuration: configuration) }

    private struct StyledButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        @State private var hovered = false

        var body: some View {
            let large = size == .large
            let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
            configuration.label
                .foregroundStyle(Color.primary)
                .padding(.horizontal, large ? 14 : 10)
                .padding(.vertical, large ? 7 : 4)
                .background(shape.fill(configuration.isPressed ? Theme.raised : hovered && enabled ? Theme.controlHover : Theme.control))
                .overlay(shape.strokeBorder(Color.white.opacity(0.14)))
                .opacity(enabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}

extension View {
    /// Small uppercase heading over a section, as in Bounce's sidebars.
    func sectionTitle() -> some View {
        font(.system(size: 11, weight: .semibold)).tracking(0.55).textCase(.uppercase).foregroundStyle(Theme.secondaryText)
    }
}
let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Crate")
let minorKeys = ["Abm", "Ebm", "Bbm", "Fm", "Cm", "Gm", "Dm", "Am", "Em", "Bm", "F#m", "C#m"]
let majorKeys = ["B", "F#", "C#", "Ab", "Eb", "Bb", "F", "C", "G", "D", "A", "E"]

/// Lower bound of the tempo range half/double-time estimates are folded into; the upper bound is twice this.
/// Whether finished scans are cross-checked against the released song's catalog key and tempo.
var verifyCatalog: Bool { UserDefaults.standard.object(forKey: "verifyCatalog") as? Bool ?? true }

var tempoMinimum: Double { UserDefaults.standard.object(forKey: "tempoMinimum") as? Double ?? 85 }

func formatBPM(_ value: Double?) -> String {
    value.map { String(format: "%.2f", $0).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) } ?? ""
}

/// Camelot wheel position for a normalized key such as “Fm” or “C#”, e.g. (4, "A").
func camelot(_ key: String?) -> (number: Int, letter: String)? {
    guard let key else { return nil }
    if let index = minorKeys.firstIndex(of: key) { return (index + 1, "A") }
    if let index = majorKeys.firstIndex(of: key) { return (index + 1, "B") }
    return nil
}

/// A modal dialog, kept for messages that must stop the user, such as at quit; everything else is a toast.
func alert(_ title: String, _ message: String) {
    let dialog = NSAlert()
    dialog.messageText = title
    dialog.informativeText = message
    dialog.addButton(withTitle: "OK")
    dialog.runModal()
}

// MARK: - Toasts

/// Notifications shown as toasts in the window's top-right corner.
final class Toasts: ObservableObject {
    enum Style { case info, success, warning, error }

    struct Toast: Identifiable {
        let id = UUID()
        let style: Style
        let title: String
        let message: String
    }

    static let shared = Toasts()
    @Published private(set) var items: [Toast] = []
    /// Toasts under the pointer, which stay until it leaves.
    var hovered: Set<UUID> = []

    func show(_ style: Style, _ title: String, _ message: String) {
        let toast = Toast(style: style, title: title, message: message)
        withAnimation(.snappy) {
            items.removeAll { $0.title == title && $0.message == message }
            items.append(toast)
            if items.count > 4 { items.removeFirst(items.count - 4) }
        }
        // Errors stay until closed; the rest fade, warnings a little later.
        if style != .error { expire(toast.id, after: style == .warning ? 8 : 5) }
    }

    private func expire(_ id: UUID, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            if self.hovered.contains(id) { self.expire(id, after: 2) } else { self.dismiss(id) }
        }
    }

    func dismiss(_ id: UUID) {
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
        hovered.remove(id)
    }
}

func toast(_ style: Toasts.Style, _ title: String, _ message: String = "") {
    if Thread.isMainThread { Toasts.shared.show(style, title, message) } else { DispatchQueue.main.async { Toasts.shared.show(style, title, message) } }
}

struct ToastView: View {
    let toast: Toasts.Toast
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(color).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(toast.title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if !toast.message.isEmpty {
                    if expanded {
                        ScrollView { Text(toast.message).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(maxHeight: 260)
                    } else {
                        Text(toast.message).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Only the text expands; a tap anywhere on the toast would also swallow the close button's click.
            .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
            Button { Toasts.shared.dismiss(toast.id) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(12)
        .frame(width: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.35)))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .onHover { inside in if inside { Toasts.shared.hovered.insert(toast.id) } else { Toasts.shared.hovered.remove(toast.id) } }
        .help(toast.message.count > 140 && !expanded ? "Click to show everything" : "")
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString([toast.title, toast.message].filter { !$0.isEmpty }.joined(separator: "\n\n"), forType: .string)
            }
            Button("Dismiss") { Toasts.shared.dismiss(toast.id) }
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var symbol: String {
        switch toast.style {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch toast.style {
        case .info: accent
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}

struct ToastStack: View {
    @ObservedObject var toasts = Toasts.shared

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(toasts.items) { item in ToastView(toast: item) }
        }
        .padding(16)
    }
}

func abbreviate(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
}

// MARK: - Audio engine

/// Runs one backend.py operation in the bundled Python runtime and streams its JSON-line events.
final class Engine {
    let process = Process()
    let session: URL
    let cancelURL: URL
    private(set) var receivedError = false

    static func newSession() throws -> URL {
        let session = support.appendingPathComponent("Sessions/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        return session
    }

    /// Removes per-job scratch folders older than a week.
    static func pruneSessions() {
        let sessions = support.appendingPathComponent("Sessions")
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        for folder in (try? FileManager.default.contentsOfDirectory(at: sessions, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let modified = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified < cutoff {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    init(_ operation: String, arguments: [String], session: URL, onEvent: @escaping ([String: Any]) -> Void, onExit: @escaping (Int32, String) -> Void) throws {
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        self.session = session
        cancelURL = session.appendingPathComponent("cancel")
        process.executableURL = resources.appendingPathComponent("runtime/bin/python3")
        process.arguments = [resources.appendingPathComponent("backend.py").path, operation] + arguments + ["--cancel", cancelURL.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONPATH"] = ""
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        environment["OPENBLAS_NUM_THREADS"] = "1"
        environment["OMP_NUM_THREADS"] = "1"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        let logURL = session.appendingPathComponent("\(operation)-stderr.log")
        FileManager.default.createFile(atPath: logURL.path, contents: Data())
        let log = try? FileHandle(forWritingTo: logURL)
        process.standardError = log
        try? FileManager.default.removeItem(at: cancelURL)
        try process.run()
        let worker = process
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: newline)
                    buffer.removeSubrange(...newline)
                    if let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] {
                        DispatchQueue.main.async {
                            if event["event"] as? String == "error" { self?.receivedError = true }
                            onEvent(event)
                        }
                    }
                }
            }
            worker.waitUntilExit()
            try? log?.close()
            let detail = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            DispatchQueue.main.async { onExit(worker.terminationStatus, String(detail.suffix(2500))) }
        }
    }

    /// Asks the backend to stop at its next safe point.
    func cancel() { FileManager.default.createFile(atPath: cancelURL.path, contents: Data()) }

    func terminate() { process.terminate() }
}

// MARK: - Downloads

struct SavedFile: Identifiable {
    let id = UUID()
    let url: URL
    let key: String?
    let bpm: Double?
    let warnings: [String]
    let catalog: [String: Any]?
}

/// A seal showing whether a song's key/BPM matched its catalog listing; hidden for beats and unmatched songs.
struct CatalogBadge: View {
    let catalog: [String: Any]?

    var body: some View {
        if let catalog, let match = catalog["match"] as? String, let status = catalog["status"] as? String {
            let key = catalog["key"] as? String ?? "?"
            let bpm = formatBPM(catalog["bpm"] as? Double)
            let verified = status == "verified"
            Label(verified ? "Verified" : status == "tempo verified" ? "BPM verified" : "Check", systemImage: verified ? "checkmark.seal.fill" : status == "tempo verified" ? "checkmark.seal" : "exclamationmark.bubble")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(verified ? Color.green : status == "tempo verified" ? Color.secondary : Color.orange)
                .help("Catalog listing for \(match): \(key) · \(bpm) BPM.\n" + (verified ? "Matches this scan." : status == "tempo verified" ? "Tempo matches. The catalog key is a separate automatic estimate and often mislabels minor songs as major, so the scan's key is kept." : "Tempo disagrees; check by ear. The scan's values are kept."))
        }
    }
}

func catalogSummary(_ catalog: [String: Any]?) -> String? {
    guard let catalog, let match = catalog["match"] as? String else { return nil }
    return "Catalog (\(catalog["status"] as? String ?? "")): \(catalog["key"] as? String ?? "?") · \(formatBPM(catalog["bpm"] as? Double)) BPM for \(match)"
}

final class DownloadJob: ObservableObject, Identifiable {
    enum State { case queued, running, done, failed, cancelled }
    let id = UUID()
    let link: String
    let format: String
    @Published var title: String
    @Published var channel = ""
    @Published var thumbnail: URL?
    @Published var phase = "Waiting"
    @Published var fraction: Double?
    @Published var detail = ""
    @Published var state = State.queued
    @Published var files: [SavedFile] = []
    @Published var error: String?
    @Published var notice: String?
    @Published var count = 1
    var engine: Engine?

    init(link: String, format: String) {
        self.link = link
        self.format = format
        title = link
    }

    var finished: Bool { [.done, .failed, .cancelled].contains(state) }
}

final class DownloadStore: ObservableObject {
    @Published var jobs: [DownloadJob] = []
    @Published var link = ""
    @Published var format = UserDefaults.standard.string(forKey: "downloadFormat") ?? "mp3" {
        didSet { UserDefaults.standard.set(format, forKey: "downloadFormat") }
    }
    @Published var destination = UserDefaults.standard.string(forKey: "downloadDirectory") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path {
        didSet { UserDefaults.standard.set(destination, forKey: "downloadDirectory") }
    }
    @Published var cookiesBrowser = UserDefaults.standard.string(forKey: "cookiesBrowser") ?? "" {
        didSet { UserDefaults.standard.set(cookiesBrowser, forKey: "cookiesBrowser") }
    }
    let simultaneous = 2

    var running: Bool { jobs.contains { $0.state == .running } }

    /// Every http(s) link in free text, so several pasted links queue at once.
    static func links(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter {
            guard let url = URL(string: $0), let scheme = url.scheme?.lowercased(), url.host != nil else { return false }
            return scheme == "http" || scheme == "https"
        }
    }

    var pendingLinks: [String] { Self.links(in: link) }

    func submit() {
        let found = pendingLinks
        guard !found.isEmpty else { NSSound.beep(); return }
        for item in found { jobs.insert(DownloadJob(link: item, format: format), at: 0) }
        link = ""
        pump()
    }

    func pump() {
        var active = jobs.filter { $0.state == .running }.count
        for job in jobs.reversed() where job.state == .queued && active < simultaneous {
            start(job)
            active += 1
        }
    }

    private func start(_ job: DownloadJob) {
        job.state = .running
        job.phase = "Starting"
        job.fraction = nil
        job.error = nil
        job.files = []
        do {
            let session = try Engine.newSession()
            var request: [String: Any] = ["url": job.link, "format": job.format, "output_directory": destination, "tempo_minimum": tempoMinimum, "verify": verifyCatalog]
            if !cookiesBrowser.isEmpty { request["cookies_browser"] = cookiesBrowser }
            let requestURL = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request, options: [.prettyPrinted]).write(to: requestURL, options: .atomic)
            job.engine = try Engine("download", arguments: ["--request", requestURL.path], session: session, onEvent: { [weak job] event in
                guard let job else { return }
                Self.handle(event, for: job)
            }, onExit: { [weak self, weak job] status, log in
                guard let self, let job else { return }
                job.engine = nil
                if job.state == .running {
                    if status == 2 || job.state == .cancelled { job.state = .cancelled; job.phase = "Cancelled" }
                    else if status == 0 && !job.files.isEmpty { job.state = .done }
                    else {
                        job.state = .failed
                        job.error = job.error ?? (log.isEmpty ? "The downloader stopped unexpectedly." : log)
                        job.phase = "Failed"
                    }
                }
                self.objectWillChange.send()
                self.pump()
            })
        } catch {
            job.state = .failed
            job.error = error.localizedDescription
            job.phase = "Failed"
        }
    }

    private static func handle(_ event: [String: Any], for job: DownloadJob) {
        switch event["event"] as? String {
        case "download_info":
            job.title = event["title"] as? String ?? job.title
            job.channel = event["channel"] as? String ?? ""
            job.thumbnail = (event["thumbnail"] as? String).flatMap(URL.init(string:))
            job.count = event["count"] as? Int ?? 1
        case "download_progress":
            job.phase = event["phase"] as? String ?? job.phase
            job.fraction = event["fraction"] as? Double
            var parts: [String] = []
            if let speed = event["speed"] as? Double { parts.append(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s") }
            if let eta = event["eta"] as? Int, eta > 0 { parts.append(eta >= 60 ? "\(eta / 60)m \(eta % 60)s left" : "\(eta)s left") }
            job.detail = parts.joined(separator: " · ")
        case "downloaded":
            let file = SavedFile(url: URL(fileURLWithPath: event["path"] as? String ?? ""), key: event["key"] as? String, bpm: event["bpm"] as? Double, warnings: event["warnings"] as? [String] ?? [], catalog: event["catalog"] as? [String: Any])
            job.files.append(file)
            job.phase = "Saved"
            job.detail = ""
            job.fraction = 1
        case "download_notice":
            job.notice = event["message"] as? String
        case "cancelled":
            job.state = .cancelled
            job.phase = "Cancelled"
        case "error":
            job.state = .failed
            job.phase = "Failed"
            job.error = event["message"] as? String ?? "Unknown error"
        default: break
        }
    }

    func cancel(_ job: DownloadJob) {
        if job.state == .queued {
            job.state = .cancelled
            job.phase = "Cancelled"
        } else if let engine = job.engine {
            job.phase = "Stopping…"
            engine.terminate()
        }
    }

    func retry(_ job: DownloadJob) {
        job.state = .queued
        job.error = nil
        job.notice = nil
        job.phase = "Waiting"
        pump()
    }

    func remove(_ job: DownloadJob) {
        guard job.finished else { return }
        jobs.removeAll { $0.id == job.id }
    }

    /// Queues a link from elsewhere in the app, such as a YouTube search for an acapella, as MP3.
    func enqueue(_ link: String, title: String) {
        let job = DownloadJob(link: link, format: "mp3")
        job.title = title
        jobs.insert(job, at: 0)
        pump()
    }

    func clearFinished() { jobs.removeAll { $0.finished } }

    func stopAll() {
        for job in jobs where !job.finished { cancel(job) }
    }

    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Downloads are saved here, already named with their BPM and key."
        panel.directoryURL = URL(fileURLWithPath: destination)
        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
    }
}

// MARK: - Organize

final class OrganizeStore: ObservableObject {
    @Published var paths: [String] = []
    @Published var records: [[String: Any]] = []
    @Published var plan: [String: Any]?
    @Published var engine: Engine?
    @Published var operation = ""
    @Published var status = "Your originals stay untouched until you apply."
    @Published var progress = 0.0
    @Published var outputDirectory = UserDefaults.standard.string(forKey: "outputDirectory") {
        didSet { UserDefaults.standard.set(outputDirectory, forKey: "outputDirectory") }
    }
    @Published var backupDirectory = UserDefaults.standard.string(forKey: "backupDirectory") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Crate Backups").path {
        didSet { UserDefaults.standard.set(backupDirectory, forKey: "backupDirectory") }
    }
    @Published var force = false
    @Published var sort = false
    @Published var skipUncertain = false
    @Published var needsNameOnly = false
    @Published var search = ""
    @Published var reportFolder: URL?
    @Published var lastManifest: String?
    private var planURL: URL?

    var busy: Bool { engine != nil }

    init() { loadLastRun() }

    /// The record at a table row's index, or an empty one if the batch changed underneath the row.
    func record(_ index: Int) -> [String: Any] { records.indices.contains(index) ? records[index] : [:] }

    func needsName(_ record: [String: Any]) -> Bool {
        guard record["grouped"] as? Bool == true else { return false }
        let artist = (record["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (record["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return artist.isEmpty || artist.lowercased() == "unknown artist" || title.isEmpty
    }

    var visibleIndices: [Int] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return records.indices.filter { index in
            let record = records[index]
            if needsNameOnly && !needsName(record) { return false }
            if query.isEmpty { return true }
            return [record["source"], record["artist"], record["title"], record["key"]].compactMap { $0 as? String }.contains { $0.lowercased().contains(query) }
        }
    }

    var readyIndices: [Int] {
        let incomplete = Set(records.filter { needsName($0) }.compactMap { $0["group_id"] as? String })
        let flagged = Set(records.filter { !($0["warnings"] as? [String] ?? []).isEmpty }.compactMap { $0["group_id"] as? String })
        return records.indices.filter {
            let record = records[$0]
            let group = record["group_id"] as? String ?? ""
            return !needsName(record) && !incomplete.contains(group) && (!skipUncertain || (record["warnings"] as? [String] ?? []).isEmpty && !flagged.contains(group))
        }
    }

    var missingCount: Int { records.filter { needsName($0) }.count }
    var verifiedCount: Int { records.filter { ($0["catalog"] as? [String: Any])?["status"] as? String == "verified" }.count }
    var reviewCount: Int { records.filter { !($0["warnings"] as? [String] ?? []).isEmpty }.count }
    var groupCount: Int { Set(records.compactMap { $0["group_id"] as? String }).count }
    var canApply: Bool { !busy && plan != nil && !readyIndices.isEmpty }

    func accept(_ urls: [URL]) {
        guard !busy else {
            toast(.info, "Please wait", "A job is running. Let it finish or press Cancel before adding more.")
            return
        }
        paths = Array(Set(paths + urls.filter(\.isFileURL).map { $0.path })).sorted()
        guard !paths.isEmpty else { return }
        startScan()
    }

    func chooseFiles() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add & Analyze"
        panel.message = "Select audio files to add to the batch. Use Add Folders for recursive folder scans."
        if panel.runModal() == .OK { accept(panel.urls) }
    }

    func chooseFolders() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folders"
        panel.message = "Select folders to combine with your current selection. Existing song folders can be reprocessed."
        if panel.runModal() == .OK { accept(panel.urls) }
    }

    func clear() {
        guard !busy else { return }
        paths = []
        records = []
        plan = nil
        needsNameOnly = false
        search = ""
        status = "Your originals stay untouched until you apply."
        progress = 0
    }

    func chooseOutput() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.message = "Organized files move here after a verified backup. Keep the backup folder separate from input and output."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outputDirectory = url.path
        for index in records.indices where records[index]["grouped"] as? Bool == true {
            records[index]["group_root"] = url.path
        }
    }

    func chooseBackup() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use for Backups"
        panel.message = "Each run creates a verified backup here. Choose a location separate from your input and output folders."
        if panel.runModal() == .OK, let url = panel.url { backupDirectory = url.path }
    }

    func resetOutput() {
        guard !busy else { return }
        outputDirectory = nil
        if !paths.isEmpty { startScan() }
    }

    /// Re-detecting and category sorting change the scan itself, so the preview is rebuilt to match.
    func scanSettingChanged() {
        guard !paths.isEmpty else { return }
        startScan()
    }

    func startScan() {
        guard !busy, !paths.isEmpty else { return }
        do {
            let session = try Engine.newSession()
            let planURL = session.appendingPathComponent("plan.json")
            self.planURL = planURL
            var request: [String: Any] = ["paths": paths, "force": force, "organize": sort, "backup_directory": backupDirectory, "tempo_minimum": tempoMinimum, "verify": verifyCatalog]
            if let outputDirectory { request["output_directory"] = outputDirectory }
            let requestURL = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request, options: [.prettyPrinted]).write(to: requestURL, options: .atomic)
            records = []
            plan = nil
            run("scan", arguments: ["--request", requestURL.path, "--plan", planURL.path], session: session)
        } catch { toast(.error, "Could not start", error.localizedDescription) }
    }

    func applyChanges() {
        guard !busy, var currentPlan = plan, let planURL else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
        var request = currentPlan["request"] as? [String: Any] ?? [:]
        request["organize"] = sort
        request["skip_uncertain"] = skipUncertain
        request["output_directory"] = outputDirectory.map { $0 as Any } ?? NSNull()
        request["backup_directory"] = backupDirectory
        currentPlan["request"] = request
        currentPlan["records"] = records
        do {
            try JSONSerialization.data(withJSONObject: currentPlan, options: [.prettyPrinted]).write(to: planURL, options: .atomic)
            run("apply", arguments: ["--plan", planURL.path], session: planURL.deletingLastPathComponent())
        } catch { toast(.error, "Could not apply", error.localizedDescription) }
    }

    func cancel() {
        guard let engine, operation != "undo" else { return }
        engine.cancel()
        status = "Stopping safely… Any changes in progress will be rolled back."
    }

    private func run(_ name: String, arguments: [String], session: URL) {
        operation = name
        progress = 0
        status = name == "scan" ? "Starting analysis…" : name == "undo" ? "Checking files before undo…" : "Verifying source files and preparing backups…"
        do {
            engine = try Engine(name, arguments: arguments, session: session, onEvent: { [weak self] event in
                self?.handle(event)
            }, onExit: { [weak self] status, log in
                guard let self else { return }
                let receivedError = self.engine?.receivedError ?? false
                self.engine = nil
                if status != 0 && status != 2 && !receivedError {
                    toast(.error, "Audio engine stopped", log.isEmpty ? "The audio engine stopped unexpectedly. Your backups are preserved." : log)
                    self.status = "Stopped. See the error details; your backup is preserved."
                }
            })
        } catch {
            toast(.error, "Could not launch the audio engine", error.localizedDescription)
        }
    }

    private func handle(_ event: [String: Any]) {
        switch event["event"] as? String {
        case "progress":
            status = event["message"] as? String ?? "Working…"
            let total = max(1, event["total"] as? Double ?? 1)
            progress = (event["completed"] as? Double ?? 0) / total
        case "scanned":
            do {
                guard let planURL else { return }
                plan = try JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any]
                records = plan?["records"] as? [[String: Any]] ?? []
                progress = 1
                status = "Preview ready. Review names, then Back Up & Organize."
                let errors = plan?["errors"] as? [[String: Any]] ?? []
                if !errors.isEmpty {
                    toast(.warning, "\(errors.count) \(errors.count == 1 ? "file" : "files") could not be analyzed", errors.prefix(5).map { "\(($0["source"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "File"): \($0["error"] as? String ?? "Unknown error")" }.joined(separator: "\n\n"))
                }
            } catch { toast(.error, "Could not read the preview", error.localizedDescription) }
        case "applied":
            reportFolder = URL(fileURLWithPath: event["backup"] as? String ?? "")
            lastManifest = event["manifest"] as? String
            let count = event["count"] as? Int ?? 0
            let skipped = Set(event["skipped"] as? [String] ?? [])
            records = records.filter { skipped.contains($0["id"] as? String ?? "") }
            if records.isEmpty { plan = nil } else { plan?["records"] = records }
            status = "Done: \(count) organized, \(skipped.count) left untouched. Backup verified; audio unchanged."
            progress = 1
            toast(.success, "Organized \(count) \(count == 1 ? "file" : "files")", skipped.isEmpty ? "Backup verified; audio unchanged." : "\(skipped.count) left untouched for review. Backup verified; audio unchanged.")
        case "undone":
            lastManifest = nil
            plan = nil
            records = []
            status = "Undo complete. Original names and contents restored. The backup is kept."
            progress = 1
            toast(.success, "Undo complete", "Original names and contents restored. The backup is kept.")
        case "cancelled":
            status = "Cancelled safely. No uncommitted changes were kept."
        case "error":
            status = "Stopped. Review the error before trying again."
            toast(.error, "Could not finish", event["message"] as? String ?? "Unknown error")
        default: break
        }
    }

    private func loadLastRun() {
        let path = support.appendingPathComponent("last-run.json")
        if let data = try? Data(contentsOf: path), let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let manifest = saved["manifest"] as? String, FileManager.default.fileExists(atPath: manifest) {
            lastManifest = manifest
            reportFolder = URL(fileURLWithPath: manifest).deletingLastPathComponent()
        }
    }

    func undoLastRun() {
        guard let manifest = lastManifest, !busy else { return }
        let confirmation = NSAlert()
        confirmation.messageText = "Undo the last run?"
        confirmation.informativeText = "This restores the original filenames, original metadata, and Ableton sidecars. If any output has changed since the run, undo stops to protect your work. The backup is kept."
        confirmation.addButton(withTitle: "Undo Last Run")
        confirmation.addButton(withTitle: "Keep Changes")
        guard confirmation.runModal() == .alertFirstButtonReturn, let session = try? Engine.newSession() else { return }
        run("undo", arguments: ["--manifest", manifest], session: session)
    }

    func openReport() {
        if let reportFolder { NSWorkspace.shared.open(reportFolder) }
    }

    func openBackups() {
        let backups = URL(fileURLWithPath: backupDirectory)
        try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        NSWorkspace.shared.open(backups)
    }

    func newName(_ record: [String: Any]) -> String {
        let original = URL(fileURLWithPath: record["source"] as? String ?? "")
        if record["grouped"] as? Bool == true {
            let name = "\(record["artist"] as? String ?? "Unknown Artist") - \(record["title"] as? String ?? "Song")"
            let prefix = [formatBPM(record["bpm"] as? Double), record["key"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            let folder = prefix.isEmpty ? name : "\(prefix) - \(name)"
            let variant = record["track_variant"] as? Bool == true ? " (Instrumental)" : ""
            let vocal = record["vocal"] as? Bool == true ? " (Vocals)" : ""
            let version = record["version"] as? Int ?? 1
            let versionText = version > 1 ? " (Version \(version))" : ""
            return "\(folder)/\(name)\(variant)\(vocal)\(versionText).\(original.pathExtension)"
        }
        if record["effect"] as? Bool == true { return original.lastPathComponent }
        let prefix = [formatBPM(record["bpm"] as? Double), record["key"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        if prefix.isEmpty { return original.lastPathComponent }
        return "\(prefix) - \(record["base_name"] as? String ?? original.deletingPathExtension().lastPathComponent).\(original.pathExtension)"
    }

    func destination(_ record: [String: Any]) -> String {
        if record["grouped"] as? Bool == true { return "\(record["group_root"] as? String ?? "")/\(newName(record))" }
        guard let outputDirectory else { return record["destination"] as? String ?? "" }
        let sourceParent = URL(fileURLWithPath: record["source"] as? String ?? "").deletingLastPathComponent().path
        let root = record["root"] as? String ?? ""
        let relative = sourceParent == root ? "" : String(sourceParent.dropFirst(root.count + 1))
        let rootName = URL(fileURLWithPath: root).lastPathComponent
        let preserved = ["Samples", "Stems"].contains(rootName) ? rootName + "/" + relative : relative
        let parent = sort ? record["category"] as? String ?? "" : preserved
        return URL(fileURLWithPath: outputDirectory).appendingPathComponent(parent).appendingPathComponent(newName(record)).path
    }

    func tooltip(_ record: [String: Any]) -> String {
        ([record["source"] as? String ?? "", "→ \(destination(record))"] + [catalogSummary(record["catalog"] as? [String: Any])].compactMap { $0 } + (record["warnings"] as? [String] ?? [])).joined(separator: "\n")
    }

    func editable(_ record: [String: Any], _ field: String) -> Bool {
        !busy && plan != nil && (["key", "bpm"].contains(field) || record["grouped"] as? Bool == true && ["artist", "title"].contains(field))
    }

    /// Applies a cell edit to its whole song group; returns false (and changes nothing) for an invalid value.
    func commit(_ index: Int, _ field: String, _ raw: String) -> Bool {
        guard records.indices.contains(index) else { return false }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var stored: Any
        switch field {
        case "bpm":
            guard value.isEmpty || Double(value).map({ $0.isFinite && $0 >= 10 && $0 <= 400 }) == true else { return false }
            stored = Double(value).map { $0 as Any } ?? NSNull()
        case "key":
            guard value.isEmpty || value.range(of: #"^(?:[A-Ga-g][#b]?(?:m|\s*minor|\s*major)?|(?:1[0-2]|[1-9])[ABab])$"#, options: .regularExpression) != nil else { return false }
            stored = value.isEmpty ? NSNull() : value
        default:
            guard !value.isEmpty else { return false }
            stored = value.replacingOccurrences(of: #"[/\x00-\x1f:]"#, with: " - ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        }
        let group = records[index]["group_id"] as? String
        for target in records.indices where target == index || group != nil && records[target]["group_id"] as? String == group {
            records[target][field] = stored
            records[target][field + "_source"] = "manual correction"
            records[target]["warnings"] = (records[target]["warnings"] as? [String] ?? []).filter { warning in
                let lower = warning.lowercased()
                if field == "artist" { return !lower.contains("artist is missing") }
                if field == "title" { return true }
                return field == "key" ? !lower.contains("key") : !["tempo", "beat", "time"].contains(where: lower.contains)
            }
        }
        return true
    }
}

// MARK: - Match

let pitchNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

/// Normalizes a typed key such as “Bb minor”, “a#m”, or Camelot “4A” to Crate’s spelling (“Bbm”), like backend.key_name.
func normalizeKey(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        .replacingOccurrences(of: #"(?i)^([a-g])[ _-]?sharp"#, with: "$1#", options: .regularExpression)
        .replacingOccurrences(of: #"(?i)^([a-g])[ _-]?flat"#, with: "$1b", options: .regularExpression)
    if let match = try? Regex(#"(1[0-2]|[1-9])([AB])"#).ignoresCase().wholeMatch(in: value), let number = Int(match[1].substring ?? "") {
        return match[2].substring?.uppercased() == "A" ? minorKeys[number - 1] : majorKeys[number - 1]
    }
    guard let match = try? Regex(#"([a-g])([#b]?)\s*(minor|min|major|maj|m)?"#).ignoresCase().wholeMatch(in: value) else { return nil }
    var note = (match[1].substring ?? "").uppercased() + (match[2].substring ?? "").lowercased()
    note = ["Db": "C#", "D#": "Eb", "Gb": "F#", "G#": "Ab", "A#": "Bb", "Cb": "B", "E#": "F"][note] ?? note
    return note + (["minor", "min", "m"].contains((match[3].substring ?? "").lowercased()) ? "m" : "")
}

func pitch(_ key: String?) -> (pitch: Int, minor: Bool)? {
    guard let key, let index = pitchNames.firstIndex(of: key.hasSuffix("m") ? String(key.dropLast()) : key) else { return nil }
    return (index, key.hasSuffix("m"))
}

/// What counts as a match: the beat's key (or its relative major/minor) and tempo, optionally loosened.
struct MatchRules: Equatable {
    /// How far, in percent, the acapella may be sped up or slowed down.
    var tempoPercent = 6
    /// Whether a vocal at half or double the beat's tempo counts.
    var halfDouble = true
    /// Whether keys a fifth away (Camelot neighbors), which share all but one note, count.
    var neighbors = false
    /// How many semitones the acapella may be transposed into the beat's key.
    var maxShift = 0

    /// Every compatible reading, used to show how far off a song that doesn't match is.
    static let loosest = MatchRules(tempoPercent: 100, halfDouble: true, neighbors: true, maxShift: 6)
}

/// How a song's acapella sits on the beat: the tempo change and transposition it needs, and a 0–100 score.
struct Fit {
    /// Tempo change for the acapella, e.g. 0.03 to speed it up 3%.
    var stretch = 0.0
    /// 2 when the vocal runs at half the beat's tempo, 0.5 at double.
    var multiple = 1.0
    /// Semitones to transpose the acapella.
    var shift = 0
    var relation: String?
    var score = 100

    var tempoText: String {
        let change = abs(stretch) < 0.005 ? "On tempo" : String(format: "%+.1f%%", stretch * 100)
        return change + (multiple == 2 ? " · half-time" : multiple == 0.5 ? " · double-time" : "")
    }

    var keyText: String? {
        guard let relation else { return nil }
        return shift == 0 ? relation : "\(shift > 0 ? "+" : "−")\(abs(shift)) st → \(relation.lowercased())"
    }

    /// The best way the song fits within the rules, or nil when it doesn't, or lacks the catalog key or tempo to tell.
    init?(key: String?, bpm: Double?, beatKey: String?, beatBPM: Double?, rules: MatchRules) {
        if let beatBPM {
            guard let bpm, bpm > 0 else { return nil }
            (stretch, multiple) = (rules.halfDouble ? [0.5, 1, 2] : [1]).map { (beatBPM / (bpm * $0) - 1, $0) }.min { abs($0.0) < abs($1.0) }!
            guard abs(stretch) <= Double(rules.tempoPercent) / 100 + 0.0001 else { return nil }
        }
        var keyPenalty = 0.0
        if let beat = pitch(beatKey) {
            guard let song = pitch(key) else { return nil }
            // Same key or its relative major/minor share every note; a Camelot neighbor (a fifth away) shares all but one.
            let target = song.minor == beat.minor ? beat.pitch : (beat.pitch + (beat.minor ? 3 : 9)) % 12
            var nearest = ((target - song.pitch) % 12 + 12) % 12
            if nearest > 6 { nearest -= 12 }
            let neighbor = rules.neighbors && song.minor == beat.minor && [5, 7].contains(((beat.pitch - song.pitch) % 12 + 12) % 12)
            let shiftPenalty = abs(nearest) <= rules.maxShift ? 12 * Double(abs(nearest)) : nil
            if neighbor && (shiftPenalty ?? .infinity) > 15 {
                relation = "Camelot neighbor"
                keyPenalty = 15
            } else if let shiftPenalty {
                shift = nearest
                relation = song.minor == beat.minor ? "Same key" : "Relative key"
                keyPenalty = shiftPenalty
            } else {
                return nil
            }
        }
        score = max(0, Int((100 - abs(stretch) * 400 - keyPenalty).rounded()))
    }
}

struct SpotifySong: Identifiable {
    let id: String
    let name: String
    let artists: [String]
    let image: URL?
    let sources: [String]
    let key: String?
    let bpm: Double?
    let instrumentalness: Double?
    let energy: Double?
    /// How happy or bright the song sounds, 0–1.
    let valence: Double?
    /// How much of the vocal is spoken or rapped rather than sung, 0–1.
    let speechiness: Double?
    /// Whether Find Matches has asked the catalog for this song's key and tempo, found or not.
    let lookedUp: Bool

    init?(_ entry: [String: Any]) {
        guard let id = entry["id"] as? String else { return nil }
        self.id = id
        name = entry["name"] as? String ?? "Unknown song"
        artists = entry["artists"] as? [String] ?? []
        image = (entry["image"] as? String).flatMap(URL.init(string:))
        sources = entry["sources"] as? [String] ?? []
        key = entry["key"] as? String
        bpm = entry["bpm"] as? Double
        instrumentalness = entry["instrumentalness"] as? Double
        energy = entry["energy"] as? Double
        valence = entry["valence"] as? Double
        speechiness = entry["speechiness"] as? Double
        lookedUp = entry["looked_up"] as? Bool ?? false
    }

    var artist: String { artists.joined(separator: ", ") }
    var url: URL { URL(string: "https://open.spotify.com/track/\(id)")! }
    var likelyInstrumental: Bool { (instrumentalness ?? 0) > 0.5 }

    /// A YouTube search for the acapella, without version noise such as “- 2011 Remaster” or “(feat. …)”.
    var acapellaQuery: String {
        let title = name.replacingOccurrences(of: #"\s*[(\[][^)\]]*[)\]]|\s+-\s+.*$"#, with: "", options: .regularExpression)
        return "\(artists.first ?? "") \(title) acapella"
    }
}

/// Ways to narrow the key and tempo matches, from the catalog's audio features. Unknown values never hide a song.
struct MatchFilters: Equatable {
    enum Vocals: String, CaseIterable { case vocals = "Has vocals", rap = "Mostly rap", sung = "Mostly sung", any = "Any, incl. instrumentals" }
    enum Level: String, CaseIterable { case any = "Any", low = "Low", medium = "Medium", high = "High" }
    enum Mood: String, CaseIterable { case any = "Any", dark = "Dark", bright = "Bright" }

    var vocals = Vocals.vocals
    var energy = Level.any
    var mood = Mood.any
    var source: String?

    var active: Bool { self != MatchFilters() }

    func allows(_ song: SpotifySong) -> Bool {
        let instrumental = (song.instrumentalness ?? 0) > 0.5
        switch vocals {
        case .vocals: if instrumental { return false }
        // Spotify-style speechiness runs about 0.05 for sung pop and 0.15–0.4 for rap.
        case .rap: if instrumental || (song.speechiness.map { $0 < 0.12 } ?? false) { return false }
        case .sung: if instrumental || (song.speechiness.map { $0 >= 0.12 } ?? false) { return false }
        case .any: break
        }
        if let energy = song.energy {
            switch self.energy {
            case .low: if energy >= 0.4 { return false }
            case .medium: if energy < 0.4 || energy > 0.7 { return false }
            case .high: if energy <= 0.7 { return false }
            case .any: break
            }
        }
        if let valence = song.valence {
            switch mood {
            case .dark: if valence >= 0.4 { return false }
            case .bright: if valence <= 0.6 { return false }
            case .any: break
            }
        }
        if let source, !song.sources.contains(source) { return false }
        return true
    }
}

final class MatchStore: ObservableObject {
    @Published var beatTitle = UserDefaults.standard.string(forKey: "matchBeatTitle") {
        didSet { UserDefaults.standard.set(beatTitle, forKey: "matchBeatTitle") }
    }
    @Published var beatKey = UserDefaults.standard.string(forKey: "matchBeatKey") {
        didSet { UserDefaults.standard.set(beatKey, forKey: "matchBeatKey") }
    }
    @Published var beatBPM = UserDefaults.standard.object(forKey: "matchBeatBPM") as? Double {
        didSet { UserDefaults.standard.set(beatBPM, forKey: "matchBeatBPM") }
    }
    @Published var beatWarnings: [String] = []
    /// The file name of the beat being analyzed, shown in the beat card until it finishes.
    @Published var analyzingBeat: String?
    /// What counts as a key and tempo match.
    @Published var rules = MatchRules(
        tempoPercent: UserDefaults.standard.object(forKey: "matchTempoPercent") as? Int ?? 6,
        halfDouble: UserDefaults.standard.object(forKey: "matchHalfDouble") as? Bool ?? true,
        neighbors: UserDefaults.standard.bool(forKey: "matchNeighbors"),
        maxShift: UserDefaults.standard.object(forKey: "matchShift") as? Int ?? 0
    ) {
        didSet {
            UserDefaults.standard.set(rules.tempoPercent, forKey: "matchTempoPercent")
            UserDefaults.standard.set(rules.halfDouble, forKey: "matchHalfDouble")
            UserDefaults.standard.set(rules.neighbors, forKey: "matchNeighbors")
            UserDefaults.standard.set(rules.maxShift, forKey: "matchShift")
        }
    }
    /// Narrow the matches by vocal style, energy, mood, and source; these never widen what counts as a match.
    @Published var filters = MatchFilters()
    /// Added songs, albums, and playlists, newest first, as the backend returned them. Switched-on sources stack into the library.
    @Published var sources: [[String: Any]] = [] {
        didSet { rebuildLibrary() }
    }
    /// Every song in the switched-on sources, each listed once with all the sources it appears in.
    @Published private(set) var library: [SpotifySong] = []
    /// Spotify IDs in the switched-on sources that Find Matches hasn't looked up yet.
    @Published private(set) var pending: [String] = []
    @Published var link = ""
    @Published var search = ""
    @Published var showMisfits = false
    @Published var operation: String?
    @Published var status = ""
    @Published var progress: Double?
    /// Links to read and Discover searches waiting their turn, so another can be added while one is still running.
    @Published private(set) var queue: [(operation: String, request: [String: Any], refreshing: Bool)] = []
    /// Genres whose popular playlists Discover starts from.
    @Published var genres = Set(UserDefaults.standard.stringArray(forKey: "matchGenres") ?? ["Hip-Hop", "R&B", "Pop"]) {
        didSet { UserDefaults.standard.set(Array(genres), forKey: "matchGenres") }
    }
    static let allGenres = ["Hip-Hop", "R&B", "Pop", "Latin", "Dance", "Rock", "Country"]
    private var engine: Engine?

    var busy: Bool { operation != nil }
    var adding: Bool { operation == "spotify-lookup" || queue.contains { $0.operation == "spotify-lookup" } }
    var discovering: Bool { operation == "spotify-discover" || queue.contains { $0.operation == "spotify-discover" } }
    var hasBeat: Bool { beatKey != nil || beatBPM != nil }
    var lookedUp: [SpotifySong] { library.filter(\.lookedUp) }
    var missingCount: Int { library.filter { $0.lookedUp && $0.key == nil }.count }
    var enabledCount: Int { sources.filter(Self.enabled).count }

    private static let sourcesURL = support.appendingPathComponent("match-sources.json")

    init() {
        let read = { (url: URL) in (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        if let saved = read(Self.sourcesURL) {
            sources = saved["sources"] as? [[String: Any]] ?? []
        } else if let legacy = read(support.appendingPathComponent("match-playlists.json")) {
            // Playlists remembered before songs and albums joined them; their songs already carry key and tempo.
            sources = (legacy["playlists"] as? [[String: Any]] ?? []).map { playlist in
                var playlist = playlist
                playlist["kind"] = "playlist"
                playlist["tracks"] = (playlist["tracks"] as? [[String: Any]] ?? []).map { var track = $0; track["looked_up"] = true; return track }
                return playlist
            }
            saveSources()
        }
    }

    func fit(_ song: SpotifySong, rules: MatchRules? = nil) -> Fit? { Fit(key: song.key, bpm: song.bpm, beatKey: beatKey, beatBPM: beatBPM, rules: rules ?? self.rules) }

    private func visible(_ song: SpotifySong) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return song.lookedUp && (query.isEmpty || "\(song.artist) \(song.name) \(song.sources.joined(separator: " "))".localizedCaseInsensitiveContains(query))
    }

    /// Looked-up songs in the beat's key and tempo that pass the filters, best first.
    var matches: [(song: SpotifySong, fit: Fit)] {
        guard hasBeat else { return [] }
        return library.compactMap { song in
            guard visible(song), filters.allows(song), let fit = fit(song) else { return nil }
            return (song, fit)
        }
        .sorted { $0.fit.score > $1.fit.score }
    }

    /// Songs that pass the filters but aren't in the beat's key or tempo, closest first, then those the catalog lacks.
    var misfits: [(song: SpotifySong, fit: Fit?)] {
        guard hasBeat else { return [] }
        return library.compactMap { song -> (song: SpotifySong, fit: Fit?)? in
            guard visible(song), filters.allows(song), fit(song) == nil else { return nil }
            return (song, fit(song, rules: .loosest))
        }
        .sorted { ($0.fit?.score ?? -1) > ($1.fit?.score ?? -1) }
    }

    /// Key and tempo matches the filters leave out.
    var filteredOutCount: Int {
        guard hasBeat, filters.active else { return 0 }
        return library.filter { visible($0) && !filters.allows($0) && fit($0) != nil }.count
    }

    /// Source names for the playlist filter, from the switched-on sources.
    var sourceNames: [String] { sources.filter(Self.enabled).compactMap { $0["name"] as? String } }

    static func enabled(_ source: [String: Any]) -> Bool { source["enabled"] as? Bool ?? true }

    private func rebuildLibrary() {
        var merged: [String: [String: Any]] = [:]
        var order: [String] = []
        for source in sources where Self.enabled(source) {
            for entry in source["tracks"] as? [[String: Any]] ?? [] {
                guard let id = entry["id"] as? String else { continue }
                if var existing = merged[id] {
                    existing["sources"] = (existing["sources"] as? [String] ?? []) + (entry["sources"] as? [String] ?? [])
                    merged[id] = existing
                } else {
                    merged[id] = entry
                    order.append(id)
                }
            }
        }
        library = order.compactMap { merged[$0].flatMap(SpotifySong.init) }
        // Songs looked up before mood and vocal style were kept are looked up again.
        pending = library.filter { !$0.lookedUp || ($0.key != nil && $0.valence == nil) }.map(\.id)
    }

    private func saveSources() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: ["sources": sources]).write(to: Self.sourcesURL, options: .atomic)
    }

    /// Switches a source in or out of the stack without removing it.
    func toggle(_ id: String) {
        guard let index = sources.firstIndex(where: { $0["id"] as? String == id }) else { return }
        sources[index]["enabled"] = !Self.enabled(sources[index])
        saveSources()
    }

    /// Switches on every source, or only the given one.
    func solo(_ id: String?) {
        sources = sources.map { source in
            var source = source
            source["enabled"] = id == nil || source["id"] as? String == id
            return source
        }
        saveSources()
    }

    func remove(_ id: String) {
        sources.removeAll { $0["id"] as? String == id }
        saveSources()
    }

    func removeAll() {
        sources = []
        saveSources()
    }

    /// Queues the pasted link (or several) to be read; the field clears so the next one can be pasted straight away.
    func add() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { NSSound.beep(); return }
        queue.append(("spotify-lookup", ["text": text], false))
        link = ""
        next()
    }

    /// Finds songs in the beat's key and tempo from popular playlists in the chosen genres and songs similar to them.
    func discover() {
        guard hasBeat, !genres.isEmpty else { NSSound.beep(); return }
        queue.append(("spotify-discover", discoverRequest(Self.allGenres.filter(genres.contains)), false))
        next()
    }

    private func discoverRequest(_ genres: [String]) -> [String: Any] {
        var request: [String: Any] = ["genres": genres]
        if let beatKey { request["key"] = beatKey }
        if let beatBPM { request["bpm"] = beatBPM }
        return request
    }

    /// Reads every source again, picking up songs added to playlists since; Discover searches run again for the current beat.
    func refresh() {
        let links = sources.filter { $0["kind"] as? String != "discover" }.compactMap { source in (source["id"] as? String).map { "https://open.spotify.com/\(source["kind"] as? String ?? "playlist")/\($0)" } }
        if !links.isEmpty { queue.append(("spotify-lookup", ["text": links.joined(separator: " ")], true)) }
        for source in sources where source["kind"] as? String == "discover" {
            queue.append(("spotify-discover", discoverRequest(source["genres"] as? [String] ?? Self.allGenres), true))
        }
        next()
    }

    private func next() {
        guard engine == nil, !queue.isEmpty else { return }
        let (operation, request, refreshing) = queue.removeFirst()
        let status = operation == "spotify-discover" ? "Finding songs for your beat…" : refreshing ? "Refreshing your music…" : "Reading link…"
        run(operation, request: request, status: status) { [weak self] event in
            guard let self, event["event"] as? String == "lookup" else { return }
            let found = event["sources"] as? [[String: Any]] ?? []
            // Songs already looked up keep their key and tempo, so re-adding or refreshing only leaves new songs pending.
            var known: [String: [String: Any]] = [:]
            for source in self.sources { for track in source["tracks"] as? [[String: Any]] ?? [] where track["looked_up"] as? Bool == true { known[track["id"] as? String ?? ""] = track } }
            var updated = self.sources
            for source in found.reversed() {
                var source = source
                source["tracks"] = (source["tracks"] as? [[String: Any]] ?? []).map { track in
                    guard let id = track["id"] as? String, let previous = known[id] else { return track }
                    var track = track
                    for key in ["key", "bpm", "instrumentalness", "energy", "valence", "speechiness", "danceability", "looked_up"] { track[key] = previous[key] }
                    return track
                }
                if let index = updated.firstIndex(where: { $0["id"] as? String == source["id"] as? String }) {
                    // Refreshing keeps a source's place and whether it's switched on; adding it again moves it to the front, switched on.
                    if refreshing { source["enabled"] = Self.enabled(updated[index]); updated[index] = source; continue }
                    updated.remove(at: index)
                }
                updated.insert(source, at: 0)
            }
            self.sources = updated
            self.saveSources()
            self.status = ""
            var problems = event["failed"] as? [String] ?? []
            let limited = found.filter { $0["limited"] as? Bool == true }.compactMap { $0["name"] as? String }
            if !refreshing && !limited.isEmpty {
                problems.insert("\(limited.map { "“\($0)”" }.joined(separator: ", ")) \(limited.count == 1 ? "has" : "have") 100 or more songs, but Spotify only lets Crate read the first 100. To match the rest, split it into playlists of up to 100 songs and add each one.", at: 0)
            }
            if !problems.isEmpty { toast(.warning, limited.isEmpty || refreshing ? "Some links couldn’t be read" : "Only the first 100 songs were added", problems.joined(separator: "\n\n")) }
            for source in found where source["kind"] as? String == "discover" && !refreshing {
                let name = source["name"] as? String ?? "Discover"
                let count = self.matches.filter { $0.song.sources.contains(name) }.count
                let checked = source["checked"] as? Int ?? 0
                if count > 0 {
                    toast(.success, "Found \(count) \(count == 1 ? "match" : "matches") for your beat", "Out of \(checked) popular and similar songs. Each says where it came from: a genre playlist, or “Similar song”, which can stray from the genre.")
                } else {
                    toast(.info, "No matches for your beat yet", "Checked \(checked) popular and similar songs. Try more genres, or loosen the key and tempo rules.")
                }
            }
        }
    }

    /// Looks up catalog key and tempo for every song not looked up yet; ranking against the beat is instant after that.
    func findMatches() {
        guard !pending.isEmpty else { return }
        let ids = pending
        run("spotify-features", request: ["ids": ids], status: "Looking up key and tempo…") { [weak self] event in
            guard let self, event["event"] as? String == "features" else { return }
            let features = event["features"] as? [String: [String: Any]] ?? [:]
            let looked = Set(ids)
            self.sources = self.sources.map { source in
                var source = source
                source["tracks"] = (source["tracks"] as? [[String: Any]] ?? []).map { track in
                    guard let id = track["id"] as? String, looked.contains(id) else { return track }
                    var track = track.merging(features[id] ?? [:]) { $1 }
                    if features[id] == nil { track["key"] = nil; track["bpm"] = nil }
                    track["looked_up"] = true
                    return track
                }
                return source
            }
            self.saveSources()
            let missing = (event["missing"] as? [String] ?? []).count
            self.status = ""
            if missing > 0 { toast(.info, "\(missing) of \(ids.count) songs can’t be ranked", "They aren’t in the key/tempo catalog yet, which is common for new releases. They’re listed under the songs that don’t fit.") }
        }
    }

    func chooseBeat() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a beat. Crate detects its key and BPM, or reads them from its name or tags."
        if panel.runModal() == .OK, let url = panel.url { analyzeBeat(url) }
    }

    func analyzeBeat(_ url: URL) {
        guard engine == nil else { NSSound.beep(); return }
        analyzingBeat = url.lastPathComponent
        run("beat", request: ["path": url.path, "tempo_minimum": tempoMinimum], status: "Detecting key and BPM of \(url.lastPathComponent)…") { [weak self] event in
            guard let self, event["event"] as? String == "beat" else { return }
            self.beatTitle = event["title"] as? String
            self.beatKey = event["key"] as? String
            self.beatBPM = event["bpm"] as? Double
            self.beatWarnings = event["warnings"] as? [String] ?? []
            self.status = ""
        }
    }

    func setBeatKey(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard value.isEmpty || normalizeKey(value) != nil else { return false }
        beatKey = value.isEmpty ? nil : normalizeKey(value)
        beatWarnings = beatWarnings.filter { !$0.lowercased().contains("key") }
        return true
    }

    func setBeatBPM(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard value.isEmpty || Double(value).map({ $0 >= 40 && $0 <= 300 }) == true else { return false }
        beatBPM = Double(value)
        beatWarnings = beatWarnings.filter { warning in !["tempo", "beat", "time"].contains(where: warning.lowercased().contains) }
        return true
    }

    func cancel() { engine?.cancel() }

    func terminate() { engine?.terminate() }

    private func run(_ name: String, request: [String: Any], status: String, onEvent: @escaping ([String: Any]) -> Void) {
        guard engine == nil else { NSSound.beep(); return }
        let failure = ["beat": "Could not analyze the beat", "spotify-lookup": "Could not add that link", "spotify-features": "Could not look up key and tempo", "spotify-discover": "Could not discover songs"][name] ?? "Match failed"
        do {
            let session = try Engine.newSession()
            let requestURL = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request).write(to: requestURL, options: .atomic)
            operation = name
            self.status = status
            progress = nil
            engine = try Engine(name, arguments: ["--request", requestURL.path], session: session, onEvent: { [weak self] event in
                guard let self else { return }
                switch event["event"] as? String {
                case "progress":
                    self.status = event["message"] as? String ?? self.status
                    if let done = event["completed"] as? Double, let total = event["total"] as? Double, total > 0 { self.progress = done / total } else { self.progress = nil }
                case "error":
                    self.status = ""
                    toast(.error, failure, event["message"] as? String ?? "Unknown error")
                case "cancelled":
                    self.status = ""
                default:
                    onEvent(event)
                }
            }, onExit: { [weak self] code, log in
                guard let self else { return }
                let receivedError = self.engine?.receivedError ?? false
                self.engine = nil
                self.operation = nil
                self.progress = nil
                self.analyzingBeat = nil
                if code != 0 && code != 2 && !receivedError {
                    self.status = ""
                    toast(.error, failure, log.isEmpty ? "The engine stopped unexpectedly." : log)
                }
                self.next()
            })
        } catch {
            operation = nil
            analyzingBeat = nil
            toast(.error, failure, error.localizedDescription)
        }
    }
}

// MARK: - App model

final class AppModel: ObservableObject {
    enum Tab: String { case download, organize, match }
    @Published var tab: Tab = Tab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .download {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }
    @Published var updating = false
    let downloads = DownloadStore()
    let organize = OrganizeStore()
    let match = MatchStore()
    private var updater: Engine?

    var busy: Bool { organize.busy || downloads.running || updating }

    func updateDownloader() {
        guard !updating, let session = try? Engine.newSession() else { return }
        updating = true
        var version: String?
        do {
            updater = try Engine("update-downloader", arguments: [], session: session, onEvent: { event in
                switch event["event"] as? String {
                case "downloader": version = event["version"] as? String
                case "error": toast(.error, "Could not update the downloader", event["message"] as? String ?? "Unknown error")
                default: break
                }
            }, onExit: { [weak self] _, _ in
                self?.updating = false
                self?.updater = nil
                if let version { toast(.success, "Downloader is up to date", "Crate now uses yt-dlp \(version) for new downloads.") }
            })
        } catch {
            updating = false
            toast(.error, "Could not update the downloader", error.localizedDescription)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Always dark, like Bounce, so alerts and panels match the window.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        loadSettings()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Engine.pruneSessions()
        NSApp.activate(ignoringOtherApps: true)
        Updater.start()
    }

    private func loadSettings() {
        let defaults = UserDefaults.standard
        if let backup = defaults.string(forKey: "backupDirectory") { model.organize.backupDirectory = backup }
        model.organize.outputDirectory = defaults.string(forKey: "outputDirectory")
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.tab = .organize
        model.organize.accept(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.busy }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.organize.busy {
            alert("A job is still running", "Use Cancel and let Crate stop safely before quitting. Originals are backed up before changes.")
            return .terminateCancel
        }
        if model.downloads.running {
            let confirmation = NSAlert()
            confirmation.messageText = "Stop downloads and quit?"
            confirmation.informativeText = "Unfinished downloads are discarded. Files already saved are kept."
            confirmation.addButton(withTitle: "Stop and Quit")
            confirmation.addButton(withTitle: "Keep Downloading")
            guard confirmation.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
            model.downloads.stopAll()
            for job in model.downloads.jobs { job.engine?.process.waitUntilExit() }
        }
        model.match.terminate()
        return .terminateNow
    }
}

// MARK: - Shared views

struct KeyBadge: View {
    let key: String?

    var body: some View {
        if let key, !key.isEmpty {
            let wheel = camelot(key)
            HStack(spacing: 4) {
                Text(key).fontWeight(.semibold)
                if let wheel { Text("\(wheel.number)\(wheel.letter)").opacity(0.7) }
            }
            .font(.system(size: 12, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.16), in: Capsule())
            .help("Key \(key)" + (wheel.map { " · Camelot \($0.number)\($0.letter)" } ?? ""))
        }
    }

    /// Hue follows the Camelot wheel, so harmonically compatible keys read as neighbors.
    private var tint: Color {
        guard let wheel = camelot(key) else { return .secondary }
        return Color(hue: Double(wheel.number - 1) / 12, saturation: wheel.letter == "A" ? 0.55 : 0.4, brightness: 0.95)
    }
}

struct BPMBadge: View {
    let bpm: Double?

    var body: some View {
        if let bpm {
            HStack(spacing: 3) {
                Text(formatBPM(bpm)).fontWeight(.semibold).monospacedDigit()
                Text("BPM").opacity(0.7)
            }
            .font(.system(size: 12, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct FolderChip: View {
    let label: String
    let path: String?
    let placeholder: String
    let choose: () -> Void

    var body: some View {
        Menu {
            Button("Choose Folder…", action: choose)
            if let path {
                Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
        } label: {
            Label {
                Text(path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? placeholder).lineLimit(1)
            } icon: {
                Image(systemName: "folder")
            }
        }
        .menuStyle(.button)
        // Keeps the menu arrow that SecondaryButtonStyle would drop; white label like the buttons.
        .buttonStyle(.bordered).tint(.primary)
        .fixedSize()
        .help("\(label): \(path.map(abbreviate) ?? placeholder)")
    }
}

func loadFileURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) -> Bool {
    let group = DispatchGroup()
    var urls: [URL] = []
    let lock = NSLock()
    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url { lock.lock(); urls.append(url); lock.unlock() }
            group.leave()
        }
    }
    group.notify(queue: .main) { if !urls.isEmpty { done(urls) } }
    return true
}

// MARK: - Download view

struct DownloadView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store: DownloadStore
    @State private var clipboardLink: String?
    @State private var dropTargeted = false
    @FocusState private var linkFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card { composer }
            HStack {
                Text("Downloads").sectionTitle()
                if !store.jobs.isEmpty { Text("\(store.jobs.count)").foregroundStyle(.secondary).monospacedDigit() }
                Spacer()
                if store.jobs.contains(where: \.finished) {
                    Button("Clear Finished") { store.clearFinished() }.buttonStyle(.borderless)
                }
            }
            if store.jobs.isEmpty {
                emptyQueue
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.jobs) { job in DownloadRow(job: job, store: store) }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(accent, lineWidth: 2).padding(8).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $dropTargeted) { providers in drop(providers) }
        .onAppear { refreshClipboard(); linkFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshClipboard() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Grab a track").font(.system(size: 22, weight: .bold))
                Text("Paste a YouTube link. Crate downloads it, detects the key and BPM, and names the file for you.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    TextField("Paste a YouTube link", text: $store.link)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($linkFocused)
                        .onSubmit { store.submit() }
                    if !store.link.isEmpty {
                        Button { store.link = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(linkFocused ? accent.opacity(0.8) : Color.primary.opacity(0.12), lineWidth: linkFocused ? 2 : 1))
                if let clipboardLink, store.link.isEmpty {
                    Button {
                        store.link = clipboardLink
                        store.submit()
                        self.clipboardLink = nil
                    } label: {
                        Label("Paste & Download", systemImage: "doc.on.clipboard")
                    }
                    .controlSize(.large)
                    .help(clipboardLink)
                }
            }
            HStack(spacing: 12) {
                Picker("Format", selection: $store.format) {
                    Label("MP3 audio", systemImage: "waveform").tag("mp3")
                    Label("MP4 video", systemImage: "film").tag("mp4")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                HStack(spacing: 4) {
                    Text("Save to").foregroundStyle(.secondary).fixedSize()
                    FolderChip(label: "Save to", path: store.destination, placeholder: "Downloads", choose: store.chooseDestination)
                }
                Spacer()
                Text(store.format == "mp3" ? "128 Am - Artist - Song.mp3" : "128 Am - Artist - Song.mp4")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help("Downloads are named BPM, key, then title. The key and BPM are also written into the file’s tags.")
                Button {
                    store.submit()
                } label: {
                    Label(store.pendingLinks.count > 1 ? "Download \(store.pendingLinks.count)" : "Download", systemImage: "arrow.down.circle.fill")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.pendingLinks.isEmpty)
            }
        }
    }

    private var emptyQueue: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line.compact").font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary)
            Text("Nothing downloading").font(.headline).foregroundStyle(.secondary)
            Text("Paste one or more links above, or drag a link here from your browser.").font(.callout).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func refreshClipboard() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let links = DownloadStore.links(in: text)
        clipboardLink = links.first.flatMap { link in
            store.jobs.contains { $0.link == link } ? nil : (links.count == 1 ? link : links.joined(separator: "\n"))
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            return loadFileURLs(providers) { urls in
                model.tab = .organize
                model.organize.accept(urls)
            }
        }
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { store.link = url.absoluteString; store.submit() } }
                }
            } else {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    if let text { DispatchQueue.main.async { store.link = text; store.submit() } }
                }
            }
        }
        return true
    }
}

struct DownloadRow: View {
    @ObservedObject var job: DownloadJob
    let store: DownloadStore

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            thumbnail
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(job.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    Text(job.format.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .foregroundStyle(.secondary)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.tertiary))
                }
                statusLine
            }
            Spacer(minLength: 8)
            if let file = job.files.last, job.count == 1 {
                if !file.warnings.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("Estimate may need review:\n" + file.warnings.joined(separator: "\n"))
                }
                CatalogBadge(catalog: file.catalog)
                KeyBadge(key: file.key)
                BPMBadge(bpm: file.bpm)
            }
            actions
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
        .onDrag {
            guard let file = job.files.last else { return NSItemProvider() }
            return NSItemProvider(contentsOf: file.url) ?? NSItemProvider()
        }
        .contextMenu {
            if let file = job.files.last {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(job.files.map(\.url)) }
                Button("Open") { NSWorkspace.shared.open(file.url) }
                Button("Copy File Name") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.url.lastPathComponent, forType: .string)
                }
            }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(job.link, forType: .string)
            }
            if job.finished { Button("Remove from List") { store.remove(job) } }
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
            AsyncImage(url: job.thumbnail) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Image(systemName: job.format == "mp3" ? "music.note" : "film").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if job.state == .done {
                Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .green)
                    .font(.system(size: 16)).padding(3)
            }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch job.state {
        case .queued:
            Text("Waiting…").font(.caption).foregroundStyle(.secondary)
        case .running:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(job.phase + (job.fraction.map { " \(Int($0 * 100))%" } ?? "…"))
                    if !job.detail.isEmpty { Text(job.detail).foregroundStyle(.tertiary) }
                }
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if let fraction = job.fraction {
                    ProgressView(value: fraction).progressViewStyle(.linear).controlSize(.small)
                } else {
                    ProgressView().progressViewStyle(.linear).controlSize(.small)
                }
            }
        case .done:
            if job.files.count == 1, let file = job.files.first {
                Text(file.url.lastPathComponent).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            } else {
                Text("Saved \(job.files.count) files to \(job.files.first?.url.deletingLastPathComponent().lastPathComponent ?? "folder")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let notice = job.notice {
                Text(notice).font(.caption).foregroundStyle(.orange).lineLimit(2).help(notice)
            }
        case .failed:
            Text(job.error ?? "Failed").font(.caption).foregroundStyle(.red).lineLimit(2).help(job.error ?? "")
        case .cancelled:
            Text("Cancelled").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 2) {
            switch job.state {
            case .queued, .running:
                iconButton("xmark", "Cancel") { store.cancel(job) }
            case .done:
                iconButton("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(job.files.map(\.url)) }
                iconButton("play.fill", "Open") { if let file = job.files.last { NSWorkspace.shared.open(file.url) } }
            case .failed, .cancelled:
                iconButton("arrow.clockwise", "Try Again") { store.retry(job) }
                iconButton("xmark", "Remove") { store.remove(job) }
            }
        }
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

// MARK: - Organize view

struct RecordRow: Identifiable {
    let id: String
    let index: Int
}

struct EditCell: View {
    let value: String
    let placeholder: String
    let editable: Bool
    var monospaced = false
    let commit: (String) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .system(size: 12).monospacedDigit() : .system(size: 12))
            .focused($focused)
            .disabled(!editable)
            .onAppear { text = value }
            .onChange(of: value) { text = value }
            .onSubmit { save() }
            .onChange(of: focused) { if !focused { save() } }
    }

    private func save() {
        guard text != value else { return }
        if !commit(text) {
            NSSound.beep()
            text = value
        }
    }
}

struct OrganizeView: View {
    @ObservedObject var store: OrganizeStore
    @State private var dropTargeted = false
    @State private var showOptions = false

    var body: some View {
        VStack(spacing: 0) {
            if store.records.isEmpty && !store.busy {
                dropZone.padding(24)
            } else if store.records.isEmpty {
                scanning.padding(24)
            } else {
                header.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
                table
            }
            Divider()
            footer.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(accent, lineWidth: 2).padding(8).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadFileURLs(providers) { store.accept($0) }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.stack.3d.down.right").font(.system(size: 44, weight: .light)).foregroundStyle(accent)
            VStack(spacing: 6) {
                Text("Organize your library").font(.system(size: 22, weight: .bold))
                Text("Drop audio files or folders. Crate detects key and BPM, groups each song with its vocals,\nand previews every new name before anything changes.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button { store.chooseFiles() } label: { Label("Add Files…", systemImage: "doc.badge.plus") }
                Button { store.chooseFolders() } label: { Label("Add Folders…", systemImage: "folder.badge.plus") }
            }
            .controlSize(.large)
            Text("80 Fm - Artist - Song/Artist - Song.mp3  ·  originals backed up first")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
            Text("MP3 · M4A · MP4 · WAV · FLAC · AIFF · OGG · OPUS").font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                .foregroundStyle(dropTargeted ? accent : Color.primary.opacity(0.18))
        )
        .background(accent.opacity(dropTargeted ? 0.08 : 0.025), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var scanning: some View {
        VStack(spacing: 14) {
            ProgressView(value: store.progress).frame(width: 280)
            Text(store.status).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Button("Cancel") { store.cancel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(store.records.count) \(store.records.count == 1 ? "file" : "files") · \(store.groupCount) song \(store.groupCount == 1 ? "folder" : "folders")").font(.headline)
                HStack(spacing: 10) {
                    Label("\(store.readyIndices.count) ready", systemImage: "checkmark.circle").foregroundStyle(.green)
                    if store.verifiedCount > 0 { Label("\(store.verifiedCount) verified", systemImage: "checkmark.seal").foregroundStyle(.green).help("Key and BPM match the released song’s catalog listing") }
                    if store.reviewCount > 0 { Label("\(store.reviewCount) to review", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if store.missingCount > 0 { Label("\(store.missingCount) need a name", systemImage: "questionmark.circle").foregroundStyle(.red) }
                }
                .font(.caption)
            }
            Spacer()
            Toggle(isOn: $store.needsNameOnly) { Text("Needs name only") }
                .toggleStyle(.button)
                .disabled(store.missingCount == 0 && !store.needsNameOnly)
            TextField("Filter", text: $store.search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
            Menu {
                Button("Add Files…") { store.chooseFiles() }
                Button("Add Folders…") { store.chooseFolders() }
                Divider()
                Button("Rescan") { store.startScan() }
                Button("Clear Batch") { store.clear() }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .fixedSize()
            .disabled(store.busy)
        }
    }

    private var table: some View {
        let rows = store.visibleIndices.map { RecordRow(id: store.records[$0]["id"] as? String ?? "\($0)", index: $0) }
        return Table(rows) {
            TableColumn("") { row in
                let record = store.record(row.index)
                let warnings = record["warnings"] as? [String] ?? []
                let missing = store.needsName(record)
                let verified = (record["catalog"] as? [String: Any])?["status"] as? String == "verified"
                Image(systemName: missing ? "questionmark.circle.fill" : !warnings.isEmpty ? "exclamationmark.triangle.fill" : verified ? "checkmark.seal.fill" : "checkmark.circle.fill")
                    .foregroundStyle(missing ? .red : warnings.isEmpty ? .green : .orange)
                    .help(store.tooltip(record))
            }
            .width(22)
            TableColumn("Original") { row in
                let record = store.record(row.index)
                Text(URL(fileURLWithPath: record["source"] as? String ?? "").lastPathComponent)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(store.tooltip(record))
            }
            .width(min: 120, ideal: 200)
            TableColumn("Artist") { row in
                let record = store.record(row.index)
                let artist = record["artist"] as? String
                EditCell(value: artist == "Unknown Artist" ? "" : artist ?? "", placeholder: record["grouped"] as? Bool == true ? "Enter artist" : "—", editable: store.editable(record, "artist")) { store.commit(row.index, "artist", $0) }
            }
            .width(min: 100, ideal: 160)
            TableColumn("Song") { row in
                let record = store.record(row.index)
                EditCell(value: record["title"] as? String ?? "", placeholder: record["grouped"] as? Bool == true ? "Enter song" : "—", editable: store.editable(record, "title")) { store.commit(row.index, "title", $0) }
            }
            .width(min: 120, ideal: 210)
            TableColumn("Key") { row in
                let record = store.record(row.index)
                EditCell(value: record["key"] as? String ?? "", placeholder: "—", editable: store.editable(record, "key")) { store.commit(row.index, "key", $0) }
            }
            .width(min: 44, ideal: 52)
            TableColumn("BPM") { row in
                let record = store.record(row.index)
                EditCell(value: formatBPM(record["bpm"] as? Double), placeholder: "—", editable: store.editable(record, "bpm"), monospaced: true) { store.commit(row.index, "bpm", $0) }
            }
            .width(min: 50, ideal: 60)
            TableColumn("New name") { row in
                let record = store.record(row.index)
                Text(store.newName(record))
                    .font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    .help(store.tooltip(record))
            }
            .width(min: 160, ideal: 320)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .disabled(store.busy)
    }

    /// What will happen, a single way to change it, and the one action that changes anything.
    private var footer: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                // The first scan shows its progress in the middle of the window instead.
                if store.busy && !store.records.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView(value: store.progress).frame(width: 160)
                        Button("Cancel") { store.cancel() }.controlSize(.small).disabled(store.operation == "undo")
                    }
                    Text(store.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                } else {
                    Text(destinationSummary).lineLimit(1).truncationMode(.middle)
                    Text(backupSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            // Stays put while busy, so a setting that rescans doesn't close the panel it was changed in.
            Button("Change…") { showOptions.toggle() }
                .popover(isPresented: $showOptions, arrowEdge: .top) { settings }
                .disabled(store.busy && !showOptions)
                .help("Where song folders go, where originals are backed up, and how files are analyzed")
            Spacer(minLength: 12)
            if store.lastManifest != nil && !store.busy {
                Button("Undo Last Run…") { store.undoLastRun() }
                    .buttonStyle(.borderless)
                    .help("Put the files from the last run back the way they were, from its backup")
            }
            VStack(alignment: .trailing, spacing: 5) {
                let button = Button {
                    store.applyChanges()
                } label: {
                    Label(applyTitle, systemImage: "tray.and.arrow.down.fill").padding(.horizontal, 4)
                }
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!store.canApply)
                // Only prominent when it can run, so a disabled button doesn't read as the next thing to click.
                if store.canApply { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
                Text(applyCaption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .fixedSize()
        }
    }

    private var destinationSummary: String {
        store.outputDirectory.map { "Song folders move into “\(URL(fileURLWithPath: $0).lastPathComponent)”" } ?? "Song folders are made next to the original files"
    }

    private var backupSummary: String {
        var parts = ["Originals are backed up to “\(URL(fileURLWithPath: store.backupDirectory).lastPathComponent)” first"]
        if store.force { parts.append("key and BPM detected again") }
        if store.sort { parts.append("samples and stems sorted too") }
        if store.skipUncertain { parts.append("flagged songs left alone") }
        return parts.joined(separator: " · ")
    }

    /// Every Organize setting in one place, grouped by what it decides, each with its current value and a line of help.
    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Organize Settings").font(.headline)
            settingsGroup("Where song folders go") {
                Picker("Where song folders go", selection: Binding(get: { store.outputDirectory == nil ? 0 : 1 }, set: { choice in
                    if choice == 0 { store.resetOutput() } else { store.chooseOutput() }
                })) {
                    Text("Next to the original files").tag(0)
                    Text(store.outputDirectory.map { "In “\(URL(fileURLWithPath: $0).lastPathComponent)”" } ?? "In a folder I choose…").tag(1)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if store.outputDirectory != nil {
                    HStack(spacing: 12) {
                        Button("Choose Another Folder…") { store.chooseOutput() }
                        Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: store.outputDirectory!)) }
                    }
                    .buttonStyle(.link)
                    .padding(.leading, 20)
                }
                help("Each song and its vocals go into one folder named like “80 Fm - Artist - Song”.")
            }
            settingsGroup("Backups") {
                HStack(spacing: 8) {
                    Label(abbreviate(store.backupDirectory), systemImage: "externaldrive").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Change…") { store.chooseBackup() }
                    Button("Show") { store.openBackups() }
                }
                help("Before anything changes, the originals are copied here and checked. Backups are never deleted, so you can always undo.")
            }
            settingsGroup("Advanced") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: Binding(get: { store.force }, set: { store.force = $0; store.scanSettingChanged() })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Detect key and BPM again")
                            help("Ignore the key and BPM already in file names and tags, and listen to the audio instead. Slower.")
                        }
                    }
                    Toggle(isOn: Binding(get: { store.sort }, set: { store.sort = $0; store.scanSettingChanged() })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sort samples and stems into folders")
                            help("Also move drums, loops, and other stems into category folders. Songs and their vocals are always grouped.")
                        }
                    }
                    Toggle(isOn: $store.skipUncertain) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Leave flagged songs alone")
                            help("Don’t change any song Crate is unsure about (⚠). Otherwise they’re organized, with the warning saved in the file.")
                        }
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(20)
        .frame(width: 420)
        .disabled(store.busy)
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func help(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var applyTitle: String {
        let count = store.readyIndices.count
        return count == 0 ? "Back Up & Organize" : "Back Up & Organize \(count) \(count == 1 ? "File" : "Files")"
    }

    private var applyCaption: String {
        if store.records.isEmpty { return store.busy ? "Analyzing…" : "Add files to start" }
        let left = store.records.count - store.readyIndices.count
        if store.readyIndices.isEmpty { return store.missingCount > 0 ? "Fill in the missing names first" : "Nothing is ready yet" }
        if left == 0 { return "All \(store.records.count) files are ready" }
        let reason = store.missingCount > 0 ? (store.skipUncertain ? "need a name or review" : "need a name") : "need review"
        return "\(left) \(left == 1 ? "file" : "files") \(reason), so \(left == 1 ? "it stays" : "they stay") as \(left == 1 ? "it is" : "they are")"
    }

}

// MARK: - Match view

struct MatchView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store: MatchStore
    @State private var dropTargeted = false
    @FocusState private var linkFocused: Bool
    @AppStorage("matchAddMode") private var addMode = "link"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                Card { beatCard }
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent, lineWidth: 1.5).opacity(store.analyzingBeat == nil ? 0 : 1))
                    .frame(width: 440)
                Card { addCard }
            }
            .fixedSize(horizontal: false, vertical: true)
            Card { musicTray }
            results
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(accent, lineWidth: 2).padding(8).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $dropTargeted) { providers in drop(providers) }
        .onAppear { linkFocused = true }
    }

    private func stepTitle(_ number: Int, _ title: String, done: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(done ? accent : Color.primary.opacity(0.12))
                if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white) } else { Text("\(number)").font(.system(size: 13, weight: .bold, design: .rounded)) }
            }
            .frame(width: 24, height: 24)
            Text(title).font(.system(size: 20, weight: .bold))
        }
    }

    private var beatCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                stepTitle(1, "Your beat", done: store.hasBeat && store.analyzingBeat == nil)
                if let name = store.analyzingBeat {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Detecting key and BPM of “\(name)”…").foregroundStyle(accent).lineLimit(1).truncationMode(.middle)
                    }
                    .help(name)
                } else {
                    Text(store.beatTitle ?? "Drop a beat here, or type its key and BPM.")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(store.beatTitle ?? "")
                }
            }
            HStack(spacing: 10) {
                Group {
                    LabeledField(label: "Key", value: store.beatKey ?? "", placeholder: "Am", width: 52, commit: store.setBeatKey)
                    LabeledField(label: "BPM", value: formatBPM(store.beatBPM), placeholder: "140", width: 52, commit: store.setBeatBPM)
                }
                .disabled(store.analyzingBeat != nil)
                KeyBadge(key: store.beatKey).fixedSize()
                Spacer()
                if store.analyzingBeat != nil {
                    Button("Cancel") { store.cancel() }.fixedSize()
                } else {
                    Button { store.chooseBeat() } label: { Label("Choose…", systemImage: "waveform") }.fixedSize()
                        .disabled(store.busy)
                }
            }
            .frame(height: 34)
            if !store.beatWarnings.isEmpty {
                Label(store.beatWarnings.joined(separator: " · "), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).lineLimit(2)
                    .help("Check these by ear, and type the right key or BPM if needed.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var addCard: some View {
        let discover = addMode == "discover"
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    stepTitle(2, "Add music", done: !store.sources.isEmpty)
                    Spacer()
                    Picker("How to add music", selection: $addMode) {
                        Label("Paste Links", systemImage: "link").tag("link")
                        Label("Discover", systemImage: "sparkles").tag("discover")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: addMode) { if addMode == "link" { linkFocused = true } }
                }
                if discover {
                    Text("Crate finds popular songs, and songs like them, in your beat’s key and tempo.")
                        .foregroundStyle(.secondary).lineLimit(1)
                        .help("Crate reads Spotify’s public playlists for the genres you pick, keeps the songs that fit your beat, then asks ReccoBeats for similar songs. Similar songs can stray from the genre.")
                } else {
                    Text("Paste a Spotify playlist, album, or song link and click Add. Add as many as you like.")
                        .foregroundStyle(.secondary).lineLimit(1)
                        .help("In Spotify, choose Share ▸ Copy Link. Playlists must be public, and Crate reads up to their first 100 songs.")
                }
            }
            if discover {
                HStack(spacing: 10) {
                    Text("Genres").foregroundStyle(.secondary)
                    Menu {
                        ForEach(MatchStore.allGenres, id: \.self) { genre in
                            Toggle(genre, isOn: Binding(get: { store.genres.contains(genre) }, set: { on in
                                if on { store.genres.insert(genre) } else { store.genres.remove(genre) }
                            }))
                        }
                    } label: {
                        Text(store.genres.isEmpty ? "Choose genres" : MatchStore.allGenres.filter(store.genres.contains).joined(separator: ", ")).lineLimit(1)
                    }
                    .menuStyle(.button)
                    // Keeps the menu arrow that SecondaryButtonStyle would drop; white label like the buttons.
                    .buttonStyle(.bordered).tint(.primary)
                    .frame(maxWidth: 300, alignment: .leading)
                    .help("Crate starts from Spotify’s popular playlists in these genres")
                    Spacer(minLength: 8)
                    if store.discovering { ProgressView().controlSize(.small) }
                    Button { store.discover() } label: { Label("Find Songs", systemImage: "sparkles").padding(.horizontal, 4) }.fixedSize()
                        .controlSize(.large)
                        .disabled(!store.hasBeat || store.genres.isEmpty || store.discovering)
                        .help(store.hasBeat ? "Find songs in your beat’s key and tempo from these genres. Takes about 15–30 seconds." : "Set your beat first")
                }
            } else {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "link").foregroundStyle(.secondary)
                        TextField("Paste a Spotify link", text: $store.link)
                            .textFieldStyle(.plain)
                            .focused($linkFocused)
                            .onSubmit { store.add() }
                        if store.adding { ProgressView().controlSize(.small) }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(linkFocused ? accent.opacity(0.8) : Color.primary.opacity(0.12), lineWidth: linkFocused ? 2 : 1))
                    Button { store.add(); linkFocused = true } label: { Label("Add", systemImage: "plus").padding(.horizontal, 4) }
                        .controlSize(.large)
                        .disabled(store.link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .frame(height: 34)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var musicTray: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Your music").sectionTitle()
                    Text(trayCaption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !store.sources.isEmpty {
                        Menu {
                            Button("Refresh All") { store.refresh() }
                            Button("Switch All On") { store.solo(nil) }
                            Divider()
                            Button("Remove All") { store.removeAll() }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(store.busy)
                        .help("Refresh, switch on, or remove your music")
                    }
                    Spacer()
                }
                if store.sources.isEmpty {
                    Text("Nothing added yet. Each link you add shows up here; click one to leave it out of the match.")
                        .font(.callout).foregroundStyle(.tertiary)
                } else {
                    FlowLayout(spacing: 8) {
                        // Keyed by source, so a chip never shows another source's loaded cover after the list changes.
                        ForEach(store.sources.indices, id: \.self) { index in SourceChip(source: store.sources[index], store: store).id(store.sources[index]["id"] as? String ?? "\(index)") }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                if store.operation == "spotify-features" {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Finding matches…").font(.callout.weight(.semibold))
                            if let progress = store.progress { ProgressView(value: progress) } else { ProgressView().progressViewStyle(.linear) }
                        }
                        .frame(width: 170)
                        Button("Cancel") { store.cancel() }
                    }
                    .frame(height: 40)
                } else {
                    let ready = !store.busy && store.hasBeat && !store.pending.isEmpty
                    let button = Button { store.findMatches() } label: {
                        Label(findTitle, systemImage: "sparkle.magnifyingglass").padding(.horizontal, 8)
                    }
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!ready)
                    // Only prominent when it can run, so a disabled button doesn't read as the next thing to click.
                    if ready { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
                }
                Text(findCaption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(minWidth: 230)
            .fixedSize()
        }
    }

    private var findTitle: String {
        store.lookedUp.isEmpty || store.pending.isEmpty ? "Find Matches" : "Update Matches"
    }

    private var findCaption: String {
        if store.operation == "spotify-features" { return store.status.replacingOccurrences(of: "Looking up key and tempo: ", with: "") }
        if store.discovering { return "Discovering songs…" }
        if store.adding { return "Reading links…" }
        if store.analyzingBeat != nil { return "Waiting for your beat…" }
        if store.sources.isEmpty { return "Add music first" }
        if !store.hasBeat { return "Add your beat first" }
        if store.enabledCount == 0 { return "Switch on some music" }
        if store.pending.isEmpty { return "Up to date" }
        return "\(store.pending.count) new \(store.pending.count == 1 ? "song" : "songs") to look up"
    }

    private var trayCaption: String {
        guard !store.sources.isEmpty else { return "" }
        let on = store.enabledCount == store.sources.count ? "" : " (\(store.enabledCount) of \(store.sources.count) on)"
        return "\(store.library.count) songs\(on)"
    }

    @ViewBuilder private var results: some View {
        if store.sources.isEmpty {
            placeholder("music.note.list", "Find acapellas that fit your beat", "Set your beat, add Spotify playlists, albums, or songs, then click Find Matches.\nFor Liked Songs, add up to 100 of them to a new public playlist in Spotify and add its link.")
        } else if store.lookedUp.isEmpty {
            placeholder("sparkle.magnifyingglass", store.hasBeat ? "Ready to match" : "Add your beat", store.hasBeat ? "Click Find Matches to look up each song’s key and tempo and rank them against your beat." : "Drop a beat file above, or type its key and BPM, then click Find Matches.")
        } else if !store.hasBeat {
            placeholder("waveform", "Add your beat to rank your music", "Drop a beat file above, or type its key and BPM.")
        } else {
            let matches = store.matches
            let misfits = store.misfits
            VStack(alignment: .leading, spacing: 10) {
                matchHeader(matches.count)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if matches.isEmpty {
                            Text(store.filteredOutCount > 0 ? "No matches pass these filters. Reset them, or loosen the key and tempo rules." : "Nothing is in your beat’s key and tempo yet. Widen the tempo range, include neighboring keys, or add more music.")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
                        }
                        ForEach(matches, id: \.song.id) { match in MatchRow(song: match.song, fit: match.fit, store: store, showVerdict: false) }
                        if !misfits.isEmpty {
                            Button {
                                withAnimation(.snappy) { store.showMisfits.toggle() }
                            } label: {
                                Label("\(store.showMisfits ? "Hide" : "Show") \(misfits.count) not in your beat’s key and tempo", systemImage: store.showMisfits ? "chevron.up" : "chevron.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderless)
                            .padding(.vertical, 6)
                            if store.showMisfits {
                                ForEach(misfits, id: \.song.id) { misfit in MatchRow(song: misfit.song, fit: misfit.fit, store: store, showVerdict: true).opacity(0.75) }
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// The match rules (key and tempo) first, then filters that only narrow the results.
    private func matchHeader(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) \(count == 1 ? "match" : "matches")").font(.headline)
                    Text(ruleSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Menu {
                    Picker("Tempo range", selection: $store.rules.tempoPercent) {
                        ForEach([3, 6, 10, 15], id: \.self) { Text("Within ±\($0)%").tag($0) }
                    }
                    .pickerStyle(.inline)
                    Toggle("Count Half- and Double-Time", isOn: $store.rules.halfDouble)
                } label: { Label("Tempo ±\(store.rules.tempoPercent)%", systemImage: "metronome") }
                .fixedSize()
                .help("How far the acapella may be sped up or slowed down to sit on the beat")
                Menu {
                    Text("Same key and relative major/minor always match")
                    Toggle("Also Neighboring Keys (Camelot ±1)", isOn: $store.rules.neighbors)
                    Picker("Transpose", selection: $store.rules.maxShift) {
                        Text("Don’t Transpose").tag(0)
                        ForEach(1...3, id: \.self) { Text("Transpose up to \($0) Semitone\($0 == 1 ? "" : "s")").tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: { Label(keyLabel, systemImage: "pianokeys") }
                .fixedSize()
                .help("Which keys count as a match for your beat")
                TextField("Search", text: $store.search).textFieldStyle(.roundedBorder).frame(width: 150)
            }
            HStack(spacing: 8) {
                Text("Filters").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                filterMenu("Vocals", store.filters.vocals == .vocals ? "Has vocals" : store.filters.vocals.rawValue, active: store.filters.vocals != .vocals, selection: $store.filters.vocals, help: "Rap and sung use the catalog’s speechiness, so treat them as a rough guide")
                filterMenu("Energy", store.filters.energy == .any ? "Energy" : "\(store.filters.energy.rawValue) energy", active: store.filters.energy != .any, selection: $store.filters.energy, help: "How intense the original song is")
                filterMenu("Mood", store.filters.mood == .any ? "Mood" : store.filters.mood.rawValue, active: store.filters.mood != .any, selection: $store.filters.mood, help: "Dark is sad or tense; bright is happy or upbeat")
                Menu {
                    Picker("Playlist", selection: $store.filters.source) {
                        Text("All Your Music").tag(String?.none)
                        ForEach(store.sourceNames, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .pickerStyle(.inline)
                } label: { Text(store.filters.source ?? "All your music").lineLimit(1) }
                .menuStyle(.button)
                // Keeps the menu arrow that SecondaryButtonStyle would drop; white label like the buttons.
                .buttonStyle(.bordered).tint(.primary)
                .tint(store.filters.source == nil ? nil : accent)
                .fixedSize()
                if store.filters.active {
                    Button("Reset Filters") { store.filters = MatchFilters() }.buttonStyle(.link)
                    if store.filteredOutCount > 0 {
                        Text("\(store.filteredOutCount) \(store.filteredOutCount == 1 ? "match" : "matches") hidden").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }

    private func filterMenu<Value: Hashable & RawRepresentable & CaseIterable>(_ title: String, _ label: String, active: Bool, selection: Binding<Value>, help: String) -> some View where Value.RawValue == String, Value.AllCases: RandomAccessCollection {
        Menu {
            Picker(title, selection: selection) {
                ForEach(Array(Value.allCases), id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
        } label: { Text(label).lineLimit(1) }
        .menuStyle(.button)
        // Keeps the menu arrow that SecondaryButtonStyle would drop; white label like the buttons.
        .buttonStyle(.bordered).tint(.primary)
        .tint(active ? accent : nil)
        .fixedSize()
        .help(help)
    }

    private var keyLabel: String {
        var parts = ["Key"]
        if store.rules.neighbors { parts.append("+ neighbors") }
        if store.rules.maxShift > 0 { parts.append("± \(store.rules.maxShift) st") }
        return parts.joined(separator: " ")
    }

    private var ruleSummary: String {
        var parts: [String] = []
        if let key = store.beatKey {
            let relative = pitch(key).map { beat in
                let target = beat.minor ? pitchNames[(beat.pitch + 3) % 12] : pitchNames[(beat.pitch + 9) % 12] + "m"
                return " or \(target)"
            } ?? ""
            parts.append("In \(key)\(relative)\(store.rules.neighbors ? ", neighbors" : "")\(store.rules.maxShift > 0 ? ", or ±\(store.rules.maxShift) st away" : "")")
        }
        if let bpm = store.beatBPM {
            parts.append("within ±\(store.rules.tempoPercent)% of \(formatBPM(bpm)) BPM\(store.rules.halfDouble ? " (or half/double)" : "")")
        }
        return parts.joined(separator: ", ")
    }

    private func placeholder(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary)
            Text(title).font(.headline).foregroundStyle(.secondary)
            Text(detail).font(.callout).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            return loadFileURLs(providers) { urls in if let url = urls.first { store.analyzeBeat(url) } }
        }
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { store.link = url.absoluteString; store.add() } }
                }
            } else {
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    if let text { DispatchQueue.main.async { store.link = text; store.add() } }
                }
            }
        }
        return true
    }
}

/// An added song, album, or playlist. Clicking it switches it in or out of the match; ✕ removes it.
struct SourceChip: View {
    let source: [String: Any]
    @ObservedObject var store: MatchStore

    var body: some View {
        let id = source["id"] as? String ?? ""
        let kind = source["kind"] as? String ?? "playlist"
        let enabled = MatchStore.enabled(source)
        let count = (source["tracks"] as? [Any])?.count ?? 0
        let beat = source["beat"] as? [String: Any]
        // A Discover search aimed at another key or tempo than the beat's now.
        let stale = kind == "discover" && (beat?["key"] as? String != store.beatKey || beat?["bpm"] as? Double != store.beatBPM)
        HStack(spacing: 7) {
            Image(systemName: enabled ? "checkmark.circle.fill" : "circle").foregroundStyle(enabled ? accent : Color.secondary)
            AsyncImage(url: (source["image"] as? String).flatMap(URL.init(string:))) { image in image.resizable().scaledToFill() } placeholder: {
                Image(systemName: kind == "track" ? "music.note" : kind == "album" ? "square.stack" : kind == "discover" ? "sparkles" : "music.note.list").font(.system(size: 10)).foregroundStyle(kind == "discover" ? accent : .secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.secondary.opacity(0.2))
            }
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(source["name"] as? String ?? "Untitled").lineLimit(1)
                Text(kind == "track" ? "Song · \(source["subtitle"] as? String ?? "")" : kind == "discover" ? "\(source["subtitle"] as? String ?? "Discover") · \(count) \(count == 1 ? "song" : "songs")" : "\(kind == "album" ? "Album" : "Playlist") · \(count) \(count == 1 ? "song" : "songs")")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: 220, alignment: .leading)
            if stale {
                Button { store.refresh() } label: { Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange) }
                    .buttonStyle(.plain)
                    .disabled(store.busy)
                    .help("This search was for \([beat?["key"] as? String, (beat?["bpm"] as? Double).map { formatBPM($0) + " BPM" }].compactMap { $0 }.joined(separator: " · ")). Click to search again for your current beat.")
            }
            if source["limited"] as? Bool == true {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("Only the first 100 songs were added. Spotify doesn’t show Crate more without signing in; split the playlist into playlists of up to 100 songs to match the rest.")
            }
            Button { store.remove(id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                .buttonStyle(.plain)
                .disabled(store.busy)
                .help("Remove")
        }
        .font(.system(size: 12))
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(enabled ? accent.opacity(0.14) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(enabled ? accent.opacity(0.45) : Color.primary.opacity(0.1)))
        .opacity(enabled ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture { if !store.busy { store.toggle(id) } }
        .help(enabled ? "Included in the match. Click to leave it out." : "Left out. Click to include it.")
        .contextMenu {
            Button("Only This") { store.solo(id) }
            Button("Switch All On") { store.solo(nil) }
            Divider()
            if kind != "discover" {
                Button("Open in Spotify") { NSWorkspace.shared.open(URL(string: "https://open.spotify.com/\(kind)/\(id)")!) }
            }
            Button("Remove") { store.remove(id) }
        }
    }
}

/// Lays children out left to right, wrapping onto new lines like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// A small labeled text field that commits on Return or when focus leaves, beeping on an invalid value.
struct LabeledField: View {
    let label: String
    let value: String
    let placeholder: String
    let width: CGFloat
    let commit: (String) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: width)
                .focused($focused)
                .onAppear { text = value }
                .onChange(of: value) { text = value }
                .onSubmit { save() }
                .onChange(of: focused) { if !focused { save() } }
        }
    }

    private func save() {
        guard text != value else { return }
        if !commit(text) {
            NSSound.beep()
            text = value
        }
    }
}

struct MatchRow: View {
    @EnvironmentObject var model: AppModel
    let song: SpotifySong
    let fit: Fit?
    @ObservedObject var store: MatchStore
    let showVerdict: Bool

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: song.image) { image in image.resizable().scaledToFill() } placeholder: {
                Image(systemName: "music.note").foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).fontWeight(.semibold).lineLimit(1)
                Text(([song.artist] + song.sources.prefix(2)).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .help(song.sources.joined(separator: "\n"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if song.likelyInstrumental {
                Image(systemName: "pianokeys").foregroundStyle(.secondary).help("The catalog rates this mostly instrumental; there may be little vocal to pull.")
            }
            KeyBadge(key: song.key)
            BPMBadge(bpm: song.bpm)
            if let fit {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(fit.tempoText).monospacedDigit()
                    if let keyText = fit.keyText { Text(keyText).foregroundStyle(.secondary) }
                }
                .font(.system(size: 11))
                .frame(width: 140, alignment: .trailing)
                .help(tempoHelp(fit))
                verdict(fit)
            } else {
                Text(song.key == nil ? "Not in catalog" : "Add a beat")
                    .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 140, alignment: .trailing)
                    .help("ReccoBeats has no key and tempo for this song yet.")
            }
            Menu {
                Button("Download Acapella") {
                    model.downloads.enqueue("ytsearch1:" + song.acapellaQuery, title: song.acapellaQuery)
                    toast(.success, "Acapella queued in Download", "Downloading the top YouTube result for “\(song.acapellaQuery)”. Check it’s the right one in Download (⌘1).")
                }
                Button("Search YouTube for Acapella") {
                    NSWorkspace.shared.open(URL(string: "https://www.youtube.com/results?search_query=" + (song.acapellaQuery.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))!)
                }
                Divider()
                Button("Open in Spotify") { NSWorkspace.shared.open(song.url) }
                Button("Copy Song Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(song.url.absoluteString, forType: .string)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(10)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    @ViewBuilder private func verdict(_ fit: Fit) -> some View {
        let fits = !showVerdict
        let color: Color = !fits ? .secondary : fit.score >= 80 ? .green : fit.score >= 60 ? accent : .orange
        Group {
            if !fits {
                Text("No fit")
            } else {
                Text("\(fit.score)").monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .frame(width: 44, height: 24)
        .foregroundStyle(color)
        .background(color.opacity(0.15), in: Capsule())
        .help(fits ? "Fit score out of 100: tempo change and key shift lower it." : "Not in your beat’s key and tempo. The numbers show how far off it is.")
    }

    private func tempoHelp(_ fit: Fit) -> String {
        guard let beat = store.beatBPM, let bpm = song.bpm else { return "Key only: the beat has no BPM." }
        let target = beat / fit.multiple
        return "Catalog: \(song.key ?? "?") · \(formatBPM(bpm)) BPM (an estimate; check by ear).\nWarp the acapella to \(formatBPM((target * 100).rounded() / 100)) BPM" + (fit.multiple == 2 ? ", half the beat’s tempo." : fit.multiple == 0.5 ? ", double the beat’s tempo." : ".") + (fit.shift == 0 ? "" : " Transpose it \(fit.shift > 0 ? "up" : "down") \(abs(fit.shift)) semitone\(abs(fit.shift) == 1 ? "" : "s").")
    }
}

// MARK: - Window

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("tempoMinimum") private var tempoRange = 85.0
    @AppStorage("verifyCatalog") private var verify = true

    var body: some View {
        Group {
            switch model.tab {
            case .download: DownloadView(store: model.downloads)
            case .organize: OrganizeView(store: model.organize)
            case .match: MatchView(store: model.match)
            }
        }
        .frame(minWidth: 900, minHeight: 620)
        .background(Theme.background)
        .overlay(alignment: .topTrailing) { ToastStack() }
        .tint(accent)
        .buttonStyle(SecondaryButtonStyle())
        .preferredColorScheme(.dark)
        .toolbarBackground(Theme.surface, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.tab) {
                    Label("Download", systemImage: "arrow.down.circle").tag(AppModel.Tab.download)
                    Label("Organize", systemImage: "square.stack.3d.down.right").tag(AppModel.Tab.organize)
                    Label("Match", systemImage: "music.mic").tag(AppModel.Tab.match)
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Use cookies from", selection: Binding(get: { model.downloads.cookiesBrowser }, set: { model.downloads.cookiesBrowser = $0 })) {
                        Text("No browser").tag("")
                        ForEach(["safari", "chrome", "brave", "firefox", "edge", "vivaldi", "opera"], id: \.self) { browser in
                            Text(browser.capitalized).tag(browser)
                        }
                    }
                    .help("For age-restricted videos or “confirm you’re not a bot” errors, borrow your signed-in YouTube session.")
                    Picker("Tempo range", selection: $tempoRange) {
                        ForEach([70.0, 75, 85, 90], id: \.self) { low in
                            Text("\(Int(low))–\(Int(low * 2)) BPM").tag(low)
                        }
                    }
                    .help("Detected tempos are halved or doubled to land in this range. Labels and tags you already have are kept as-is. Rescan to apply to a loaded batch.")
                    Toggle("Check Songs Against Catalog", isOn: $verify)
                        .help("After a scan, looks up released songs (not beats) on ReccoBeats, which serves Spotify’s key and tempo, and marks matches as Verified. Sends the artist and title, never audio. The scan’s values are kept either way.")
                    Divider()
                    Button(model.updating ? "Updating Downloader…" : "Update Downloader") { model.updateDownloader() }.disabled(model.updating)
                    Button("Open Backups Folder") { model.organize.openBackups() }
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
            }
        }
    }
}

@main
struct CrateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Crate", id: "main") {
            ContentView().environmentObject(delegate.model)
        }
        .defaultSize(width: 1080, height: 760)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Crate") {
                    alert("Crate", "Download from YouTube and organize your library, with key and BPM in every filename.\n\n128 Am - Artist - Song.mp3\n80 Fm - Artist - Song/Artist - Song.mp3\n\nPowered by yt-dlp, Essentia, Mutagen, Deno, and FFmpeg. Key and tempo are estimates, not musical ground truth.")
                }
                Button("Check for Updates…") { Updater.checkNow() }
                Button("Update Downloader") { delegate.model.updateDownloader() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Download") { delegate.model.tab = .download }.keyboardShortcut("1")
                Button("Organize") { delegate.model.tab = .organize }.keyboardShortcut("2")
                Button("Match") { delegate.model.tab = .match }.keyboardShortcut("3")
                Divider()
                Button("Add Files…") { delegate.model.tab = .organize; delegate.model.organize.chooseFiles() }.keyboardShortcut("o")
                Button("Add Folders…") { delegate.model.tab = .organize; delegate.model.organize.chooseFolders() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Open Downloads Folder") { NSWorkspace.shared.open(URL(fileURLWithPath: delegate.model.downloads.destination)) }
                Button("Open Backups Folder") { delegate.model.organize.openBackups() }
            }
        }
    }
}
