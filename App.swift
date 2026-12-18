import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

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
        font(.system(size: 11, weight: .semibold)).spaced(0.55).textCase(.uppercase).foregroundStyle(Theme.secondaryText)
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
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch toast.style {
        case .info: return accent
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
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

// MARK: - Vocal remover

/// “about 40 seconds left” from how far a step has come since it started; nil until there's enough to go on.
func timeLeft(_ fraction: Double?, since start: Date) -> String? {
    guard let fraction, fraction > 0.04, fraction < 1 else { return nil }
    let seconds = Date().timeIntervalSince(start) * (1 - fraction) / fraction
    if seconds < 10 { return "a few seconds left" }
    if seconds < 90 { return "about \(Int((seconds / 5).rounded()) * 5) seconds left" }
    return "about \(Int((seconds / 60).rounded())) minutes left"
}

/// The UVR model Crate makes acapellas with: Crate's own copy, or the one an installed Ultimate Vocal Remover has.
final class VocalRemover: ObservableObject {
    enum State: Equatable { case missing, downloading(Double), ready }
    static let shared = VocalRemover()
    static let bytes: Int64 = 66_759_214
    static let modelName = "UVR-MDX-NET-Inst_HQ_3.onnx"
    @Published private(set) var state: State = .missing
    @Published var showPrompt = false
    private(set) var started = Date()
    private var engine: Engine?

    init() { refresh() }

    var ready: Bool { state == .ready }
    var downloading: Bool { if case .downloading = state { return true } else { return false } }

    static var candidates: [URL] {
        let uvr = "Ultimate Vocal Remover.app/Contents/Resources/models/MDX_Net_Models/" + modelName
        return [support.appendingPathComponent("models/" + modelName), URL(fileURLWithPath: "/Applications/" + uvr), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/" + uvr)]
    }

    func refresh() {
        guard !downloading else { return }
        let found = Self.candidates.contains { ((try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? NSNumber)?.int64Value == Self.bytes }
        state = found ? .ready : .missing
    }

    /// On first open only: offers the download if no model is on this Mac, and never again after either answer.
    func offerOnFirstOpen() {
        refresh()
        if state == .missing && !UserDefaults.standard.bool(forKey: "vocalRemoverOffered") { showPrompt = true }
    }

    func notNow() {
        UserDefaults.standard.set(true, forKey: "vocalRemoverOffered")
        showPrompt = false
    }

    func download() {
        UserDefaults.standard.set(true, forKey: "vocalRemoverOffered")
        guard state == .missing, let session = try? Engine.newSession() else { return }
        state = .downloading(0)
        started = Date()
        var failure: String?
        do {
            engine = try Engine("get-model", arguments: [], session: session, onEvent: { [weak self] event in
                switch event["event"] as? String {
                case "model_progress":
                    let total = max(1, event["total"] as? Double ?? 1)
                    self?.state = .downloading((event["completed"] as? Double ?? 0) / total)
                case "error": failure = event["message"] as? String
                default: break
                }
            }, onExit: { [weak self] status, _ in
                guard let self else { return }
                self.engine = nil
                self.state = .missing
                self.refresh()
                if self.ready {
                    self.showPrompt = false
                    toast(.success, "Acapellas are ready", "Tick “Also make an acapella” and download a song.")
                } else if status != 2 {
                    toast(.error, "Couldn’t get the vocal remover", failure ?? "Check your internet connection and try again.")
                }
            })
        } catch {
            state = .missing
            toast(.error, "Couldn’t get the vocal remover", error.localizedDescription)
        }
    }

    func cancel() { engine?.cancel() }

    /// “30 of 67 MB” for a download in progress.
    var progressText: String {
        guard case .downloading(let fraction) = state else { return "" }
        let total = Double(Self.bytes) / 1_000_000
        return "\(Int(fraction * total)) of \(Int(total)) MB" + (timeLeft(fraction, since: started).map { " · " + $0 } ?? "")
    }
}

/// Songs waiting for a name: a number on the Dock icon, and a notification when Crate isn't the app in front.
enum Attention {
    static func badge(_ count: Int) { NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil }

    static func notify(_ title: String, _ body: String) {
        guard !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}

// MARK: - Downloads

struct SavedFile: Identifiable {
    let id = UUID()
    var url: URL
    var vocals: URL?
    /// The MP4 kept alongside the MP3 when the format is Both.
    var video: URL?
    var key: String?
    var bpm: Double?
    var warnings: [String]
    let catalog: [String: Any]?
    var artist = ""
    var song = ""
    /// Moved into its song folder; false while it waits for a name or when song folders are off.
    var filed = false
    var needsName = false
    var keyUnsure = false
    var bpmUnsure = false
}

/// A seal showing whether a song's key/BPM matched its catalog listing; hidden for beats and unmatched songs.
struct CatalogBadge: View {
    let catalog: [String: Any]?

    var body: some View {
        if let catalog, let match = catalog["match"] as? String, let status = catalog["status"] as? String {
            let key = catalog["key"] as? String ?? "?"
            let bpm = formatBPM(catalog["bpm"] as? Double)
            let verified = status == "verified"
            let version = status == "other version"
            Label(version ? "Catalog: \(bpm) BPM" : verified ? "Verified" : status == "tempo verified" ? "BPM verified" : "Check", systemImage: version ? "info.circle" : verified ? "checkmark.seal.fill" : status == "tempo verified" ? "checkmark.seal" : "exclamationmark.bubble")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(verified ? Color.green : status == "tempo verified" || version ? Color.secondary : Color.orange)
                .help("Catalog listing for \(match): \(key) · \(bpm) BPM.\n" + (version ? "This file runs at a different speed. Crate uses the tempo measured from the file itself." : verified ? "Matches this scan." : status == "tempo verified" ? "Tempo matches. The catalog key is a separate automatic estimate and often mislabels minor songs as major, so the scan's key is kept." : "Tempo disagrees; check by ear. The scan's values are kept."))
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
    /// Which of the steps is running: 0 download, 1 key and tempo, 2 acapella, 3 song folder.
    @Published var step = 0
    @Published var saving: UUID?
    var stepStarted = Date()
    var engine: Engine?
    // The choices in force when the link was added, so changing them later doesn't relabel a running job.
    var acapella = false
    var folder = false
    var askWhenUnsure = false
    var root = ""

    init(link: String, format: String) {
        self.link = link
        self.format = format
        title = link
    }

    var finished: Bool { [.done, .failed, .cancelled].contains(state) }
}

final class DownloadStore: ObservableObject {
    @Published var jobs: [DownloadJob] = []
    @Published var link = "" {
        didSet { if link.isEmpty { prefilledTitle = nil } }
    }
    /// The song Recommend filled in, shown above the link until it's downloaded or cleared.
    @Published var prefilledTitle: String?
    @Published var format = UserDefaults.standard.string(forKey: "downloadFormat") ?? "mp3" {
        didSet { UserDefaults.standard.set(format, forKey: "downloadFormat") }
    }
    @Published var destination = UserDefaults.standard.string(forKey: "downloadDirectory") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path {
        didSet { UserDefaults.standard.set(destination, forKey: "downloadDirectory") }
    }
    @Published var cookiesBrowser = UserDefaults.standard.string(forKey: "cookiesBrowser") ?? "" {
        didSet { UserDefaults.standard.set(cookiesBrowser, forKey: "cookiesBrowser") }
    }
    @Published var makeAcapella = UserDefaults.standard.object(forKey: "makeAcapella") as? Bool ?? true {
        didSet { UserDefaults.standard.set(makeAcapella, forKey: "makeAcapella") }
    }
    @Published var songFolders = UserDefaults.standard.object(forKey: "songFolders") as? Bool ?? true {
        didSet { UserDefaults.standard.set(songFolders, forKey: "songFolders") }
    }
    /// Off: stop only when the artist is unknown. On: also stop when the key or tempo is a guess.
    @Published var askWhenUnsure = UserDefaults.standard.bool(forKey: "askWhenUnsure") {
        didSet { UserDefaults.standard.set(askWhenUnsure, forKey: "askWhenUnsure") }
    }
    let simultaneous = 2
    private var filers: [UUID: Engine] = [:]

    var waitingForName: Int { jobs.reduce(0) { $0 + $1.files.filter(\.needsName).count } }

    var running: Bool { jobs.contains { $0.state == .running } }

    /// Every http(s) link in free text, so several pasted links queue at once.
    static func links(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter {
            guard let url = URL(string: $0), let scheme = url.scheme?.lowercased(), url.host != nil else { return false }
            return scheme == "http" || scheme == "https"
        }
    }

    /// A YouTube search from Recommend (“ytsearch1:artist song”) is one link, spaces and all.
    var pendingLinks: [String] {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("ytsearch") ? [text] : Self.links(in: text)
    }

    func submit() {
        let found = pendingLinks
        guard !found.isEmpty else { NSSound.beep(); return }
        for item in found {
            let job = prepared(DownloadJob(link: item, format: format))
            if let prefilledTitle, found.count == 1 { job.title = prefilledTitle }
            jobs.insert(job, at: 0)
        }
        link = ""
        pump()
    }

    private func prepared(_ job: DownloadJob) -> DownloadJob {
        job.acapella = makeAcapella && VocalRemover.shared.ready
        job.folder = songFolders
        job.askWhenUnsure = askWhenUnsure
        job.root = destination
        return job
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
        job.step = 0
        job.stepStarted = Date()
        do {
            let session = try Engine.newSession()
            var request: [String: Any] = ["url": job.link, "format": job.format, "output_directory": job.root, "tempo_minimum": tempoMinimum, "verify": verifyCatalog, "acapella": job.acapella, "ask": job.askWhenUnsure ? "unsure" : "artist"]
            if job.folder { request["song_folder"] = job.root }
            if !cookiesBrowser.isEmpty { request["cookies_browser"] = cookiesBrowser }
            let requestURL = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request, options: [.prettyPrinted]).write(to: requestURL, options: .atomic)
            job.engine = try Engine("download", arguments: ["--request", requestURL.path], session: session, onEvent: { [weak self, weak job] event in
                guard let job else { return }
                Self.handle(event, for: job)
                if event["event"] as? String == "downloaded" { self?.needsAttention(job) }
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
            let step = event["step"] as? String
            let index = step == "acapella" ? 2 : step == "folder" ? 3 : job.phase.hasPrefix("Detecting key") || job.phase.hasPrefix("Checking the catalog") ? 1 : 0
            if index != job.step || job.phase.hasPrefix("Waiting") {
                job.step = index
                job.stepStarted = Date()
            }
            var parts: [String] = []
            if let speed = event["speed"] as? Double { parts.append(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s") }
            if let eta = event["eta"] as? Int, eta > 0 { parts.append(eta >= 60 ? "\(eta / 60)m \(eta % 60)s left" : "\(eta)s left") }
            job.detail = parts.joined(separator: " · ")
        case "downloaded":
            var file = SavedFile(url: URL(fileURLWithPath: event["path"] as? String ?? ""), key: event["key"] as? String, bpm: event["bpm"] as? Double, warnings: event["warnings"] as? [String] ?? [], catalog: event["catalog"] as? [String: Any])
            file.vocals = (event["vocals"] as? String).map { URL(fileURLWithPath: $0) }
            file.video = (event["video"] as? String).map { URL(fileURLWithPath: $0) }
            file.artist = event["artist"] as? String ?? ""
            file.song = event["song"] as? String ?? ""
            file.filed = event["filed"] as? Bool ?? false
            file.needsName = event["needs_name"] as? Bool ?? false
            file.keyUnsure = event["key_unsure"] as? Bool ?? false
            file.bpmUnsure = event["bpm_unsure"] as? Bool ?? false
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

    private func needsAttention(_ job: DownloadJob) {
        Attention.badge(waitingForName)
        if let file = job.files.last, file.needsName {
            let name = file.song.isEmpty ? job.title : file.song
            Attention.notify(file.artist.isEmpty ? "Who’s the artist?" : "Check the details", "Crate needs your answer for “\(name)” before it makes the song folder.")
        }
    }

    /// Moves a song and its acapella into their song folder with the name given, or renames them after a correction.
    func fileSong(_ job: DownloadJob, _ fileID: UUID, artist: String, song: String, key: String?, bpm: String?) {
        guard let index = job.files.firstIndex(where: { $0.id == fileID }), let session = try? Engine.newSession() else { return }
        let file = job.files[index]
        var files: [[String: Any]] = [["path": file.url.path]]
        if let video = file.video { files.append(["path": video.path]) }
        if let vocals = file.vocals { files.append(["path": vocals.path, "vocals": true]) }
        var request: [String: Any] = ["files": files, "artist": artist, "title": song, "root": job.root]
        if let key = key ?? file.key, !key.isEmpty { request["key"] = key }
        if let bpm = bpm ?? file.bpm.map(formatBPM), !bpm.isEmpty { request["bpm"] = bpm }
        do {
            let requestURL = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request).write(to: requestURL, options: .atomic)
            job.saving = fileID
            let id = UUID()
            filers[id] = try Engine("file-song", arguments: ["--request", requestURL.path], session: session, onEvent: { [weak self, weak job] event in
                guard let self, let job, let index = job.files.firstIndex(where: { $0.id == fileID }) else { return }
                switch event["event"] as? String {
                case "filed":
                    job.files[index].url = URL(fileURLWithPath: event["path"] as? String ?? "")
                    job.files[index].vocals = (event["vocals"] as? String).map { URL(fileURLWithPath: $0) }
                    job.files[index].video = (event["video"] as? String).map { URL(fileURLWithPath: $0) }
                    job.files[index].artist = event["artist"] as? String ?? artist
                    job.files[index].song = event["song"] as? String ?? song
                    job.files[index].key = event["key"] as? String
                    job.files[index].bpm = event["bpm"] as? Double
                    job.files[index].filed = true
                    job.files[index].needsName = false
                    job.files[index].keyUnsure = false
                    job.files[index].bpmUnsure = false
                    job.files[index].warnings = []
                    Attention.badge(self.waitingForName)
                case "error": toast(.error, "Couldn’t save that", event["message"] as? String ?? "Unknown error")
                default: break
                }
            }, onExit: { [weak self, weak job] _, _ in
                job?.saving = nil
                self?.filers[id] = nil
            })
        } catch {
            job.saving = nil
            toast(.error, "Couldn’t save that", error.localizedDescription)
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
        Attention.badge(waitingForName)
    }

    /// Fills in a song from Recommend, with the acapella and song folder ticked; the producer presses Download.
    func prefill(_ link: String, title: String) {
        self.link = link
        prefilledTitle = title
        if VocalRemover.shared.ready { makeAcapella = true }
        songFolders = true
    }

    func clearFinished() {
        jobs.removeAll { $0.finished && !$0.files.contains(where: \.needsName) }
        Attention.badge(waitingForName)
    }

    func stopAll() {
        for job in jobs where !job.finished { cancel(job) }
    }

    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Songs are saved here, named with their key and BPM."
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
    /// Songs ticked “Make one” in the Acapella column.
    @Published var acapellaIDs: Set<String> = []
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
    var acapellaCandidates: [String] { records.filter { $0["acapella"] as? String == "can" }.compactMap { $0["id"] as? String } }
    var acapellaHaveCount: Int { records.filter { $0["acapella"] as? String == "has" && $0["track_variant"] as? Bool != true }.count }

    func tickAllMissing() { acapellaIDs.formUnion(acapellaCandidates) }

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
        acapellaIDs = []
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
        request["acapella_ids"] = Array(acapellaIDs.intersection(acapellaCandidates))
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
            let made = event["acapellas"] as? Int ?? 0
            let acapellaErrors = event["acapella_errors"] as? [String] ?? []
            let madeText = made > 0 ? " Made \(made) \(made == 1 ? "acapella" : "acapellas")." : ""
            acapellaIDs = []
            status = "Done: \(count) organized, \(skipped.count) left untouched.\(madeText) Backup verified; audio unchanged."
            progress = 1
            toast(.success, "Organized \(count) \(count == 1 ? "file" : "files")", (skipped.isEmpty ? "Backup verified; audio unchanged." : "\(skipped.count) left untouched for review. Backup verified; audio unchanged.") + madeText)
            if !acapellaErrors.isEmpty { toast(.warning, "Some acapellas weren’t made", acapellaErrors.joined(separator: "\n")) }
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
        confirmation.informativeText = "This restores the original filenames, original metadata, and Ableton sidecars, and deletes any acapellas the run made. If any output has changed since the run, undo stops to protect your work. The backup is kept."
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

// MARK: - Keys

let pitchNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

/// Normalizes a typed key such as “Bb minor”, “a#m”, or Camelot “4A” to Crate’s spelling (“Bbm”), like backend.key_name.
func normalizeKey(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        .replacingOccurrences(of: #"(?i)^([a-g])[ _-]?sharp"#, with: "$1#", options: .regularExpression)
        .replacingOccurrences(of: #"(?i)^([a-g])[ _-]?flat"#, with: "$1b", options: .regularExpression)
    /// The pattern's groups if it matches the whole value, ignoring case.
    func groups(_ pattern: String) -> [String]? {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = try? NSRegularExpression(pattern: "^(?:\(pattern))$", options: .caseInsensitive).firstMatch(in: value, range: range) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: value).map { String(value[$0]) } ?? "" }
    }
    if let match = groups(#"(1[0-2]|[1-9])([AB])"#), let number = Int(match[1]) {
        return match[2].uppercased() == "A" ? minorKeys[number - 1] : majorKeys[number - 1]
    }
    guard let match = groups(#"([a-g])([#b]?)\s*(minor|min|major|maj|m)?"#) else { return nil }
    var note = match[1].uppercased() + match[2].lowercased()
    note = ["Db": "C#", "D#": "Eb", "Gb": "F#", "G#": "Ab", "A#": "Bb", "Cb": "B", "E#": "F"][note] ?? note
    return note + (["minor", "min", "m"].contains(match[3].lowercased()) ? "m" : "")
}

func pitch(_ key: String?) -> (pitch: Int, minor: Bool)? {
    guard let key, let index = pitchNames.firstIndex(of: key.hasSuffix("m") ? String(key.dropLast()) : key) else { return nil }
    return (index, key.hasSuffix("m"))
}

// MARK: - App model

final class AppModel: ObservableObject {
    /// In workflow order: find a song, grab it, file it. Crate always opens on the first.
    enum Tab: String { case recommend, download, organize }
    @Published var tab: Tab = .recommend {
        didSet { if tab == .recommend { recommend.unseen = false } }
    }
    @Published var updating = false
    let downloads = DownloadStore()
    let organize = OrganizeStore()
    let recommend = RecommendStore()
    private var updater: Engine?

    var busy: Bool { organize.busy || downloads.running || updating }

    init() { recommend.app = self }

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
        VocalRemover.shared.offerOnFirstOpen()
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
        model.recommend.terminate()
        return .terminateNow
    }
}

// MARK: - Shared views

struct KeyBadge: View {
    let key: String?
    var unsure = false

    var body: some View {
        if let key, !key.isEmpty {
            let wheel = camelot(key)
            HStack(spacing: 4) {
                Text(key + (unsure ? "?" : "")).fontWeight(.semibold)
                if let wheel { Text("\(wheel.number)\(wheel.letter)").opacity(0.7) }
            }
            .font(.system(size: 12, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(unsure ? 0.06 : 0.16), in: Capsule())
            .overlay { if unsure { Capsule().strokeBorder(tint.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) } }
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
    var unsure = false

    var body: some View {
        if let bpm {
            HStack(spacing: 3) {
                Text(formatBPM(bpm) + (unsure ? "?" : "")).fontWeight(.semibold).monospacedDigit()
                Text("BPM").opacity(0.7)
            }
            .font(.system(size: 12, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
            .overlay { if unsure { Capsule().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) } }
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
        .buttonMenu()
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
    @ObservedObject private var remover = VocalRemover.shared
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
                Text("Grab a song").font(.system(size: 22, weight: .bold))
                Text("Paste a YouTube link. Crate downloads it and finds its key and tempo.")
                    .foregroundStyle(.secondary)
            }
            if let title = store.prefilledTitle {
                Label {
                    Text("From Recommend: ").foregroundColor(.secondary) + Text(title).fontWeight(.semibold) + Text(". Check the options, then press Download.").foregroundColor(.secondary)
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(accent)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
                Button {
                    store.submit()
                } label: {
                    Text(store.pendingLinks.count > 1 ? "Download \(store.pendingLinks.count)" : "Download").padding(.horizontal, 6)
                }
                .prominentButton()
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.pendingLinks.isEmpty)
            }
            VStack(alignment: .leading, spacing: 9) {
                acapellaOption
                Toggle(isOn: $store.songFolders) {
                    Text(store.makeAcapella && remover.ready ? "Put both in their own song folder" : "Put it in its own song folder")
                }
                .toggleStyle(.checkbox)
                .help("A folder named with the key, tempo, artist and song, such as “140 Abm - Central Cee - Doja”.")
            }
            HStack(spacing: 8) {
                Text("Saves to").foregroundStyle(.secondary)
                Label(URL(fileURLWithPath: store.destination).lastPathComponent, systemImage: "folder.fill")
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .help(abbreviate(store.destination))
                Button("Change…") { store.chooseDestination() }.buttonStyle(.link)
                Spacer()
                Picker("Format", selection: $store.format) {
                    Text("Audio").tag("mp3")
                    Text("Video").tag("mp4")
                    Text("Both").tag("both")
                }
                .help("Audio saves an MP3. Video saves an MP4. Both saves the MP3 and the MP4; the acapella is made from the audio.")
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .font(.system(size: 13))
        }
    }

    @ViewBuilder private var acapellaOption: some View {
        switch remover.state {
        case .ready:
            Toggle("Also make an acapella (vocals only)", isOn: $store.makeAcapella).toggleStyle(.checkbox)
        case .missing:
            VStack(alignment: .leading, spacing: 3) {
                Toggle("Also make an acapella (vocals only)", isOn: .constant(false)).toggleStyle(.checkbox).disabled(true)
                HStack(spacing: 4) {
                    Text("Needs a 67 MB download first.").foregroundStyle(.secondary)
                    Button("Get it") { remover.download() }.buttonStyle(.link)
                }
                .font(.caption)
                .padding(.leading, 20)
            }
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Also make an acapella (vocals only)", isOn: .constant(false)).toggleStyle(.checkbox).disabled(true)
                HStack(spacing: 8) {
                    ProgressView(value: fraction).frame(width: 160)
                    Text("Getting the vocal remover… " + remover.progressText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.leading, 20)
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

/// One link's card: what it is, a plain checklist while it works, a question if Crate needs one, and the files it made.
struct DownloadRow: View {
    @ObservedObject var job: DownloadJob
    let store: DownloadStore
    @State private var fixing: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                thumbnail
                VStack(alignment: .leading, spacing: 6) {
                    Text(displayTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    if let file = job.files.last, job.count == 1 { badges(file) }
                    else if !job.channel.isEmpty { Text(job.channel).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                trailing
            }
            switch job.state {
            case .queued:
                Text("Waiting for another download to finish…").font(.callout).foregroundStyle(.secondary)
            case .running:
                checklist
            case .done:
                ForEach(job.files) { file in
                    if file.needsName {
                        NameForm(file: file, askAll: job.askWhenUnsure, saving: job.saving == file.id) { artist, song, key, bpm in
                            store.fileSong(job, file.id, artist: artist, song: song, key: key, bpm: bpm)
                        }
                    } else {
                        savedFiles(file)
                    }
                }
                if job.files.contains(where: { !$0.needsName }) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(job.files.flatMap { [$0.url] + [$0.video, $0.vocals].compactMap { $0 } }) }
                        .prominentButton()
                }
            case .failed:
                Text(job.error ?? "Failed").font(.callout).foregroundStyle(.red).lineLimit(3).textSelection(.enabled).help(job.error ?? "")
            case .cancelled:
                Text("Cancelled").font(.callout).foregroundStyle(.secondary)
            }
            if let notice = job.notice {
                Label(notice, systemImage: "info.circle").font(.caption).foregroundStyle(.orange).lineLimit(3).help(notice)
            }
        }
        .padding(14)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(job.files.contains(where: \.needsName) ? Color.orange.opacity(0.6) : Color.primary.opacity(0.06)))
        .contextMenu {
            if let file = job.files.last {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(job.files.map(\.url)) }
                Button("Open") { NSWorkspace.shared.open(file.url) }
            }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(job.link, forType: .string)
            }
            if job.finished { Button("Remove from List") { store.remove(job) } }
        }
    }

    private var displayTitle: String {
        if job.count == 1, let file = job.files.last, !file.artist.isEmpty, !file.song.isEmpty { return "\(file.artist) – \(file.song)" }
        return job.title
    }

    /// Key and BPM; a guess shows a “?”. Once the song is in its folder, clicking them corrects both and renames the files.
    @ViewBuilder private func badges(_ file: SavedFile) -> some View {
        let tags = HStack(spacing: 6) {
            BPMBadge(bpm: file.bpm, unsure: file.bpmUnsure)
            KeyBadge(key: file.key, unsure: file.keyUnsure)
        }
        HStack(spacing: 8) {
            if file.filed {
                Button { fixing = file.id } label: { tags }
                    .buttonStyle(.plain)
                    .help("Change the key or BPM. The folder and files are renamed to match.")
                    .popover(isPresented: Binding(get: { fixing == file.id }, set: { if !$0 { fixing = nil } })) {
                        KeyFixForm(file: file) { key, bpm in
                            fixing = nil
                            store.fileSong(job, file.id, artist: file.artist, song: file.song, key: key, bpm: bpm)
                        }
                    }
            } else {
                tags
            }
            CatalogBadge(catalog: file.catalog)
            if file.filed && (file.keyUnsure || file.bpmUnsure) {
                Text("\(file.keyUnsure && file.bpmUnsure ? "Key and BPM are" : file.keyUnsure ? "Key is" : "BPM is") a best guess. Click to change.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
            AsyncImage(url: job.thumbnail) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Image(systemName: job.format == "mp4" ? "film" : job.format == "both" ? "play.rectangle.on.rectangle" : "music.note").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 80, height: 45)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private var trailing: some View {
        switch job.state {
        case .queued, .running:
            Button("Cancel") { store.cancel(job) }
        case .done:
            if job.files.contains(where: \.needsName) {
                Label("Needs your answer", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.system(size: 13, weight: .semibold))
            } else {
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 13, weight: .semibold))
            }
        case .failed, .cancelled:
            HStack(spacing: 8) {
                Button("Try Again") { store.retry(job) }
                Button("Remove") { store.remove(job) }
            }
        }
    }

    private struct Step {
        let done: String
        let doing: String
        let todo: String
    }

    /// The steps this job will take, in the words of each state: finished, running, still to come.
    private var steps: [Step] {
        let what = job.acapella ? "both" : "it"
        var list = [Step(done: "Downloaded", doing: "Downloading", todo: "Download"), Step(done: "Found key and tempo", doing: "Finding key and tempo", todo: "Find key and tempo")]
        if job.acapella { list.append(Step(done: "Made the acapella", doing: "Making the acapella", todo: "Make the acapella")) }
        if job.folder { list.append(Step(done: "Moved \(what) into a song folder", doing: "Moving \(what) into a song folder", todo: "Move \(what) into a song folder")) }
        return list
    }

    /// The job's step as a position in `steps`, which leaves out the steps that are off.
    private var current: Int {
        switch job.step {
        case 2: return 2
        case 3: return job.acapella ? 3 : 2
        default: return job.step
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 9) {
                    ZStack {
                        Circle().fill(index < current ? Color.green : index == current ? accent : Theme.control)
                        if index < current {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.black)
                        } else {
                            Text("\(index + 1)").font(.system(size: 10, weight: .semibold)).foregroundStyle(index == current ? .white : .secondary)
                        }
                    }
                    .frame(width: 18, height: 18)
                    Text(index < current ? step.done : index == current ? doing(step) : step.todo)
                        .foregroundStyle(index < current ? .secondary : index == current ? .primary : .tertiary)
                        .monospacedDigit()
                }
                .font(.system(size: 13))
            }
            if let fraction = job.fraction {
                ProgressView(value: fraction).progressViewStyle(.linear).padding(.top, 2)
            } else {
                ProgressView().progressViewStyle(.linear).padding(.top, 2)
            }
        }
    }

    private func doing(_ step: Step) -> String {
        if job.phase.hasPrefix("Waiting for the other acapella") { return "Waiting for the other acapella to finish…" }
        var text = step.doing + "…"
        if current == 0, let fraction = job.fraction { text += " \(Int(fraction * 100))%" + (job.detail.isEmpty ? "" : " · " + job.detail) }
        if job.step == 2, let left = timeLeft(job.fraction, since: job.stepStarted) { text += " " + left }
        return text
    }

    private func fileLine(_ name: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16)
            Text(name)
        }
    }

    /// The song's folder and files, each draggable straight into a DAW.
    private func savedFiles(_ file: SavedFile) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if file.filed {
                fileLine(file.url.deletingLastPathComponent().lastPathComponent, "folder.fill").foregroundStyle(.primary)
            }
            ForEach([(file.url, "music.note"), file.video.map { ($0, "film") }, file.vocals.map { ($0, "music.mic") }].compactMap { $0 }, id: \.0) { url, symbol in
                fileLine(url.lastPathComponent, symbol)
                    .foregroundStyle(.secondary)
                    .padding(.leading, file.filed ? 22 : 0)
                    .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                    .help("Drag into your DAW, or double-click to play")
                    .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
            }
        }
        .font(.system(size: 13))
        .lineLimit(1).truncationMode(.middle)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// Asks for what Crate couldn't tell, inline on the song's card, before it makes the song folder.
struct NameForm: View {
    let file: SavedFile
    let askAll: Bool
    let saving: Bool
    let save: (String, String, String?, String?) -> Void
    @State private var artist = ""
    @State private var song = ""
    @State private var key = ""
    @State private var bpm = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(file.artist.isEmpty ? "Who’s the artist?" : "Check the details").font(.system(size: 14, weight: .semibold))
            if !file.artist.isEmpty {
                Text("Crate isn’t sure about the \(file.keyUnsure && file.bpmUnsure ? "key and tempo" : file.keyUnsure ? "key" : "tempo"). Fix anything that’s wrong, then save.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                field("Artist", "e.g. Central Cee", $artist)
                field("Song", "Song name", $song)
                if askAll {
                    field("Key", "e.g. Am", $key).frame(width: 70)
                    field("BPM", "e.g. 140", $bpm).frame(width: 70)
                }
                Button(saving ? "Saving…" : "Save") { save(artist, song, askAll ? key : nil, askAll ? bpm : nil) }
                    .prominentButton()
                    .disabled(saving || artist.trimmingCharacters(in: .whitespaces).isEmpty || song.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onAppear {
            artist = file.artist
            song = file.song
            key = file.key ?? ""
            bpm = formatBPM(file.bpm)
        }
    }

    private func field(_ label: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text).textFieldStyle(.roundedBorder)
        }
    }
}

/// The popover behind a song's key and BPM: correct them and the folder and files are renamed.
struct KeyFixForm: View {
    let file: SavedFile
    let save: (String, String) -> Void
    @State private var key = ""
    @State private var bpm = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Key and tempo").font(.headline)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Key").font(.caption).foregroundStyle(.secondary)
                    TextField("e.g. Am", text: $key).textFieldStyle(.roundedBorder).frame(width: 90)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("BPM").font(.caption).foregroundStyle(.secondary)
                    TextField("e.g. 140", text: $bpm).textFieldStyle(.roundedBorder).frame(width: 90)
                }
            }
            Text("The folder and files are renamed to match.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Save") { save(key, bpm) }.prominentButton().keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 260)
        .onAppear {
            key = file.key ?? ""
            bpm = formatBPM(file.bpm)
        }
    }
}

/// Shown once, on first open, when no vocal model is on this Mac.
struct VocalRemoverSheet: View {
    @ObservedObject var remover = VocalRemover.shared

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "music.mic")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(LinearGradient(colors: [Color(red: 0.11, green: 0.44, blue: 0.84), accent], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if case .downloading(let fraction) = remover.state {
                Text("Getting it ready…").font(.system(size: 17, weight: .bold))
                ProgressView(value: fraction)
                Text(remover.progressText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Button("Hide") { remover.showPrompt = false }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Keeps downloading. The acapella option turns on when it’s done.")
            } else {
                Text("Make acapellas in Crate").font(.system(size: 17, weight: .bold))
                Text("Crate can pull the vocals out of any song you download, so you don’t need another app. It needs one extra file to do this.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { remover.download() } label: { Text("Download (67 MB)").frame(maxWidth: .infinity) }
                    .prominentButton().controlSize(.large).keyboardShortcut(.defaultAction)
                Button("Not Now") { remover.notNow() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(width: 380)
        .interactiveDismissDisabled()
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
            .onChanged(value) { text = value }
            .onSubmit { save() }
            .onChanged(focused) { if !focused { save() } }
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
    @ObservedObject private var remover = VocalRemover.shared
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
                Text("Drop audio files or folders. Crate detects key and BPM, groups each song with its vocals, and previews every new name before anything changes.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 560)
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

    /// The counts and controls on one line, or the controls underneath when they don't fit.
    private var header: some View {
        FirstThatFits {
            HStack(spacing: 10) {
                counts
                Spacer()
                controls
            }
        } narrow: {
            VStack(alignment: .leading, spacing: 10) {
                counts
                HStack(spacing: 10) { controls }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var counts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(store.records.count) \(store.records.count == 1 ? "file" : "files") · \(store.groupCount) song \(store.groupCount == 1 ? "folder" : "folders")").font(.headline)
            Flow(spacing: 10, lineSpacing: 3) {
                Label("\(store.readyIndices.count) ready", systemImage: "checkmark.circle").foregroundStyle(.green)
                if store.verifiedCount > 0 { Label("\(store.verifiedCount) verified", systemImage: "checkmark.seal").foregroundStyle(.green).help("Key and BPM match the released song’s catalog listing") }
                if store.reviewCount > 0 { Label("\(store.reviewCount) to review", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if store.missingCount > 0 { Label("\(store.missingCount) need a name", systemImage: "questionmark.circle").foregroundStyle(.red) }
                if store.acapellaHaveCount > 0 { Label("\(store.acapellaHaveCount) already \(store.acapellaHaveCount == 1 ? "has an acapella" : "have an acapella")", systemImage: "music.mic").foregroundStyle(.secondary) }
                if !store.acapellaIDs.isEmpty { Label("\(store.acapellaIDs.count) \(store.acapellaIDs.count == 1 ? "acapella" : "acapellas") will be made", systemImage: "music.mic").foregroundStyle(accent) }
            }
            .font(.caption)
        }
    }

    @ViewBuilder private var controls: some View {
        if !store.acapellaCandidates.isEmpty {
            switch remover.state {
            case .ready:
                Button("Tick All Missing") { store.tickAllMissing() }
                    .disabled(store.busy || store.acapellaIDs.isSuperset(of: store.acapellaCandidates))
                    .help("Tick “Make one” for every song that doesn’t have an acapella yet")
            case .missing:
                Button("Get Vocal Remover (67 MB)") { remover.download() }
                    .help("Acapellas need a one-time 67 MB download")
            case .downloading:
                Text("Getting the vocal remover… " + remover.progressText).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        Toggle(isOn: $store.needsNameOnly) { Text("Needs name only").whiteOnAccent() }
            .toggleStyle(.button)
            .disabled(store.missingCount == 0 && !store.needsNameOnly)
        TextField("Filter", text: $store.search)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 110, idealWidth: 170, maxWidth: 170)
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
            TableColumn("Acapella") { row in
                let record = store.record(row.index)
                let id = record["id"] as? String ?? ""
                switch record["acapella"] as? String {
                case "has":
                    Label("Has one", systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(.green)
                        .help("This song already has a (Vocals) file in this batch")
                case "can":
                    Toggle(isOn: Binding(get: { store.acapellaIDs.contains(id) }, set: { on in
                        if on { store.acapellaIDs.insert(id) } else { store.acapellaIDs.remove(id) }
                    })) { Text("Make one").font(.system(size: 12)) }
                        .toggleStyle(.checkbox)
                        .disabled(!remover.ready)
                        .help(remover.ready ? "Make an acapella of this song while organizing. It goes in the song’s folder." : "Acapellas need the vocal remover: choose Get Vocal Remover above.")
                default:
                    Text(record["vocal"] as? Bool == true ? "Vocals" : "—").font(.system(size: 12)).foregroundStyle(.tertiary)
                        .help(record["vocal"] as? Bool == true ? "This file is the acapella" : "Acapellas are made for songs, not samples or stems")
                }
            }
            .width(min: 84, ideal: 96)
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
                if store.canApply { button.prominentButton() } else { button.buttonStyle(.bordered) }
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

/// Lays children out left to right, wrapping onto new lines like text.
@available(macOS 13, *)
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Between lines; the same as `spacing` unless set.
    var lineSpacing: CGFloat?

    private struct Line {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var lines = [Line()]
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            // Something wider than a whole line is squeezed to fit instead of running off the edge.
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            var line = lines[lines.count - 1]
            if !line.items.isEmpty && line.width + spacing + size.width > width { lines.append(Line()); line = Line() }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
            lines[lines.count - 1] = line
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, width: proposal.width ?? .infinity)
        let height = lines.reduce(0) { $0 + $1.height } + CGFloat(lines.count - 1) * (lineSpacing ?? spacing)
        return CGSize(width: lines.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // Half a point of slack: the width handed back can be rounded just under what the line needs.
        for line in lines(subviews, width: bounds.width + 0.5) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }
}

/// Deals children into equal columns, left to right. Each column keeps its own heights, so opening one card doesn't leave a gap beside it.
@available(macOS 13, *)
struct ColumnsLayout: Layout {
    var columns: Int
    var spacing: CGFloat

    private func columnWidth(_ width: CGFloat) -> CGFloat { max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 0)).width
        var heights = Array(repeating: CGFloat(0), count: columns)
        for index in subviews.indices {
            heights[index % columns] += (index < columns ? 0 : spacing) + subviews[index].sizeThatFits(ProposedViewSize(width: columnWidth(width), height: nil)).height
        }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = columnWidth(bounds.width)
        var bottoms = Array(repeating: bounds.minY, count: columns)
        for index in subviews.indices {
            let column = index % columns
            let height = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (width + spacing), y: bottoms[column]), proposal: ProposedViewSize(width: width, height: height))
            bottoms[column] += height + spacing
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
                .onChanged(value) { text = value }
                .onSubmit { save() }
                .onChanged(focused) { if !focused { save() } }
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

// MARK: - Window

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var remover = VocalRemover.shared
    @ObservedObject private var ai = AIConnection.shared
    @ObservedObject var recommend: RecommendStore
    @AppStorage("tempoMinimum") private var tempoRange = 85.0
    @AppStorage("verifyCatalog") private var verify = true

    var body: some View {
        Group {
            switch model.tab {
            case .recommend: RecommendView(store: model.recommend)
            case .download: DownloadView(store: model.downloads)
            case .organize: OrganizeView(store: model.organize)
            }
        }
        .frame(minWidth: 700, minHeight: 610)
        .background(Theme.background)
        .overlay(alignment: .topTrailing) { ToastStack() }
        .sheet(isPresented: $remover.showPrompt) { VocalRemoverSheet() }
        .sheet(isPresented: $ai.showSheet) { ConnectSheet() }
        .sheet(isPresented: $recommend.showMemory) { MemorySheet(store: recommend) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            remover.refresh()
            ai.refresh()
        }
        .tint(accent)
        .buttonStyle(SecondaryButtonStyle())
        .preferredColorScheme(.dark)
        .windowToolbarBackground(Theme.surface)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $model.tab) {
                    // A dot on Recommend when its ideas arrived while another tab was showing.
                    Label(recommend.unseen ? "Recommend •" : "Recommend", systemImage: "sparkles").tag(AppModel.Tab.recommend)
                    Label("Download", systemImage: "arrow.down.circle").tag(AppModel.Tab.download)
                    Label("Organize", systemImage: "square.stack.3d.down.right").tag(AppModel.Tab.organize)
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
                .fixedSize()
            }
            DevToolbarItem()
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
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
                        Picker("When Crate Isn’t Sure", selection: Binding(get: { model.downloads.askWhenUnsure }, set: { model.downloads.askWhenUnsure = $0 })) {
                            Text("Ask Only If the Artist Is Unknown").tag(false)
                            Text("Ask Whenever It’s Unsure").tag(true)
                        }
                        .help("Before making a song folder, Crate can stop and ask you for the artist, or also for a key or tempo it isn’t sure about.")
                        Divider()
                        Button("Ideas By: \(ai.label)…") { ai.showSheet = true }
                        Button("What Crate Remembers…") { recommend.showMemory = true }
                        Divider()
                        switch remover.state {
                        case .ready: Button("Vocal Remover Installed") {}.disabled(true)
                        case .missing: Button("Get Vocal Remover (67 MB)") { remover.download() }
                        case .downloading(let fraction): Button("Getting Vocal Remover… \(Int(fraction * 100))%") {}.disabled(true)
                        }
                        // Grouped because a menu takes at most ten items before Xcode 15.
                        Group {
                            Divider()
                            Button(model.updating ? "Updating Downloader…" : "Update Downloader") { model.updateDownloader() }.disabled(model.updating)
                            Button("Open Backups Folder") { model.organize.openBackups() }
                            Divider()
                            Button(DevBuild.versionLine) {}.disabled(true)
                        }
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .help("Settings")
                }
            }
        }
    }
}

/// Which local build is running, from the stamp build.py writes into Info.plist. Releases carry none, so this is nil.
struct DevBuild: Equatable {
    var commit: String?
    var branch: String?
    var dirty = false
    var built: Date?

    static let current = from(Bundle.main.infoDictionary)

    /// "abc1234-dirty", or nil when the commit is unknown.
    var commitLabel: String? { commit.map { dirty ? "\($0)-dirty" : $0 } }

    /// "main · abc1234-dirty · built 3:42 PM", with the date when it wasn't built today.
    func summary(now: Date = Date(), calendar: Calendar = .current) -> String {
        var parts = [branch, commitLabel].compactMap { $0?.isEmpty == false ? $0 : nil }
        if let built {
            let time = DateFormatter()
            time.calendar = calendar
            time.timeZone = calendar.timeZone
            time.setLocalizedDateFormatFromTemplate(calendar.isDate(built, inSameDayAs: now) ? "jmm" : "MMMdjmm")
            parts.append("built " + time.string(from: built))
        }
        return parts.isEmpty ? "local build" : parts.joined(separator: " · ")
    }

    static func from(_ info: [String: Any]?) -> DevBuild? {
        guard let info, info["CrateDevBuild"] as? Bool == true else { return nil }
        return DevBuild(commit: info["CrateBuildCommit"] as? String, branch: info["CrateBuildBranch"] as? String,
                        dirty: info["CrateBuildDirty"] as? Bool ?? false,
                        built: (info["CrateBuildDate"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    /// "Version 2.2.0", plus the build for a local one.
    static var versionLine: String {
        "Version \(Updater.version)" + (current.map { " (dev build: \($0.summary()))" } ?? "")
    }
}

/// The DEV tag as its own toolbar item before the gear, without the glass capsule macOS 26 gives toolbar items.
struct DevToolbarItem: ToolbarContent {
    var body: some ToolbarContent {
        // Apple silicon only: the Intel build runs on macOS 12, where a conditional toolbar item isn't allowed.
        #if compiler(>=6.2) && arch(arm64)
        if #available(macOS 26, *) {
            ToolbarItem(placement: .primaryAction) { DevTag() }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) { DevTag() }
        }
        #else
        ToolbarItem(placement: .primaryAction) { DevTag() }
        #endif
    }
}

/// An orange DEV tag in the toolbar on a local build; hover for which one.
struct DevTag: View {
    var body: some View {
        if let dev = DevBuild.current {
            Text("DEV")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                .fixedSize()
                .help("Development build: \(dev.summary())")
                .accessibilityLabel("Development build, \(dev.summary())")
        }
    }
}

@main
enum CrateMain {
    /// macOS 13 and later get a single window; macOS 12 (Intel Macs) a window group.
    static func main() {
        if #available(macOS 13, *) { CrateApp.main() } else { CrateAppMonterey.main() }
    }
}

@available(macOS 13, *)
struct CrateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        Window("Crate", id: "main") {
            ContentView(recommend: delegate.model.recommend).environmentObject(delegate.model)
        }
        .defaultSize(width: 1080, height: 760)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { CrateCommands(model: delegate.model) }
    }
}

struct CrateAppMonterey: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup("Crate") {
            ContentView(recommend: delegate.model.recommend).environmentObject(delegate.model)
                .frame(idealWidth: 1080, idealHeight: 760)
        }
        // Files opened from Finder go to AppDelegate; otherwise this opens a second window and keeps one of them.
        .handlesExternalEvents(matching: [])
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { CrateCommands(model: delegate.model) }
    }
}

struct CrateCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Crate") {
                alert("Crate", "Find vocals for your beat, download them with their acapella, and organize your library, with key and BPM in every filename.\n\n128 Am - Artist - Song.mp3\n80 Fm - Artist - Song/Artist - Song.mp3\n\nPowered by yt-dlp, Essentia, Mutagen, Deno, and FFmpeg. Key and tempo are estimates, not musical ground truth.\n\n\(DevBuild.versionLine)")
            }
            Button("Check for Updates…") { Updater.checkNow() }
            Button("Update Downloader") { model.updateDownloader() }
        }
        CommandGroup(replacing: .newItem) {
            Button("Recommend") { model.tab = .recommend }.keyboardShortcut("1")
            Button("Download") { model.tab = .download }.keyboardShortcut("2")
            Button("Organize") { model.tab = .organize }.keyboardShortcut("3")
            Divider()
            Button("Add Files…") { model.tab = .organize; model.organize.chooseFiles() }.keyboardShortcut("o")
            Button("Add Folders…") { model.tab = .organize; model.organize.chooseFolders() }.keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Open Downloads Folder") { NSWorkspace.shared.open(URL(fileURLWithPath: model.downloads.destination)) }
            Button("Open Backups Folder") { model.organize.openBackups() }
        }
    }
}
