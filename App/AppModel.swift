import Foundation
import SwiftUI
import Mobile

struct Credentials: Codable {
    var apiID = ""
    var apiHash = ""
    var phone = ""
}

struct DownloadedFile: Identifiable {
    let url: URL
    let size: Int64
    let date: Date
    var id: URL { url }
}

private struct EngineEvent: Decodable {
    let kind: String
    let text: String?
    let path: String?
    let done: Int64?
    let total: Int64?
}

@MainActor
final class AppModel: ObservableObject {
    @Published var credentials = Credentials()
    @Published var link = ""
    @Published var connected = false
    @Published var connecting = false
    @Published var downloading = false
    @Published var status = "登录后，粘贴消息链接即可下载"
    @Published var authStep: String?
    @Published var authInput = ""
    @Published var error: String?
    @Published var completed: Int64 = 0
    @Published var total: Int64 = 0
    @Published var files: [DownloadedFile] = []
    @Published var currentName = ""
    @Published var hasSession = false
    @Published var active = false

    private var engine: MobileEngine?
    private var polling: Task<Void, Never>?
    private var removeWhenStopped = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private let manager = FileManager.default

    var root: URL { manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Telegram", isDirectory: true) }
    var output: URL { manager.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var progress: Double { total > 0 ? min(1, Double(completed) / Double(total)) : 0 }

    init() {
        do {
            if let data = try Keychain.read("credentials") { credentials = try JSONDecoder().decode(Credentials.self, from: data) }
            try prepareDirectories()
            // An interrupted app process can leave only its own incomplete downloads here.
            for url in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                where url.lastPathComponent.hasPrefix("download-") && url.pathExtension == "part" {
                try manager.removeItem(at: url)
            }
        } catch { self.error = error.localizedDescription }
        refreshFiles()
        refreshSession()
    }

    private func prepareDirectories() throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try manager.createDirectory(at: output, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var privateRoot = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try privateRoot.setResourceValues(values)
    }

    func connect() {
        guard !active else { return }
        do {
            guard let apiID = Int(credentials.apiID.trimmingCharacters(in: .whitespaces)), apiID > 0, apiID <= Int(Int32.max) else {
                throw validation("请先在设置中填写 Telegram API ID")
            }
            credentials.apiHash = credentials.apiHash.trimmingCharacters(in: .whitespacesAndNewlines)
            credentials.phone = credentials.phone.trimmingCharacters(in: .whitespacesAndNewlines)
            try prepareDirectories()
            try Keychain.write(JSONEncoder().encode(credentials), account: "credentials")
            let key = try Keychain.sessionKey()
            var bridgeError: NSError?
            guard let instance = MobileNewEngine(apiID, credentials.apiHash, root.path, output.path, key, &bridgeError) else {
                throw bridgeError ?? validation("无法创建 Telegram 连接")
            }
            try instance.start(credentials.phone)
            engine = instance
            active = true
            connecting = true
            status = "正在连接 Telegram…"
            polling = Task { [weak self] in
                while !Task.isCancelled {
                    self?.readEvents()
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func readEvents() {
        guard let engine, let data = engine.poll().data(using: .utf8) else { return }
        do {
            for event in try JSONDecoder().decode([EngineEvent].self, from: data) {
                switch event.kind {
                case "ready":
                    connected = true; connecting = false; authStep = nil; authInput = ""
                    status = event.text ?? "已连接"
                    refreshSession()
                case "code", "password":
                    authInput = ""; authStep = event.kind
                    status = event.text ?? "等待登录验证"
                case "status": status = event.text ?? status
                case "progress":
                    currentName = event.text ?? "下载中"
                    completed = event.done ?? 0; total = event.total ?? 0
                    status = "正在下载"
                case "complete":
                    completed = event.done ?? 0; total = event.total ?? 0
                    setDownloading(false)
                    status = "下载完成，可在「已下载」中导出"
                    refreshFiles()
                case "cancelled":
                    setDownloading(false); status = event.text ?? "已取消"
                case "downloadError":
                    setDownloading(false); status = "下载失败，可以重试"
                    error = friendlyError(event.text ?? "未知错误")
                case "connectionError":
                    error = friendlyError(event.text ?? "连接失败")
                    status = "连接已断开，请重试"
                case "stopped":
                    connected = false; connecting = false; active = false; authStep = nil; authInput = ""
                    setDownloading(false)
                    self.engine = nil
                    polling?.cancel(); polling = nil
                    if removeWhenStopped { removeLocalSession() }
                    refreshSession()
                default: break
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    func submitAuthentication() {
        do {
            let value = authStep == "code" ? authInput.trimmingCharacters(in: .whitespacesAndNewlines) : authInput
            try engine?.submit(value)
            authInput = ""; authStep = nil; status = "正在验证…"
        } catch { self.error = error.localizedDescription }
    }

    func download() {
        guard connected, !downloading, let engine else { return }
        do {
            try engine.download(link.trimmingCharacters(in: .whitespacesAndNewlines))
            completed = 0; total = 0; currentName = ""
            status = "正在读取消息…"
            setDownloading(true)
        } catch { self.error = error.localizedDescription }
    }

    func cancelDownload() { engine?.cancelDownload(); status = "正在取消…" }

    func disconnect(removeSession: Bool = false) {
        removeWhenStopped = removeSession
        if let engine {
            status = "正在断开连接…"
            engine.close()
        } else if removeSession { removeLocalSession() }
    }

    private func removeLocalSession() {
        removeWhenStopped = false
        do {
            for name in ["session.enc", "session.enc.tmp"] {
                let file = root.appendingPathComponent(name)
                if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            }
            status = "已移除本机登录，已下载文件保留"
        } catch { self.error = error.localizedDescription }
        refreshSession()
    }

    private func refreshSession() { hasSession = manager.fileExists(atPath: root.appendingPathComponent("session.enc").path) }

    func refreshFiles() {
        do {
            files = try manager.contentsOfDirectory(at: output, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey], options: [.skipsHiddenFiles])
                .compactMap { url in
                    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey])
                    guard values.isRegularFile == true else { return nil }
                    return DownloadedFile(url: url, size: Int64(values.fileSize ?? 0), date: values.creationDate ?? .distantPast)
                }.sorted { $0.date > $1.date }
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ file: DownloadedFile) {
        do { try manager.removeItem(at: file.url); refreshFiles() }
        catch { self.error = error.localizedDescription }
    }

    private func setDownloading(_ value: Bool) {
        downloading = value
        UIApplication.shared.isIdleTimerDisabled = value
        if value && backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish Telegram download") { [weak self] in
                Task { @MainActor in
                    self?.engine?.cancelDownload()
                    self?.endBackgroundTask()
                }
            }
        } else if !value { endBackgroundTask() }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func validation(_ message: String) -> NSError {
        NSError(domain: "TDLPocket", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func friendlyError(_ raw: String) -> String {
        if raw.contains("FLOOD_WAIT") { return "Telegram 要求稍后再试，请等待错误中标注的秒数，不要连续请求。\n\n\(raw)" }
        if raw.contains("PHONE_CODE_INVALID") { return "验证码不正确，请重新连接并获取验证码。" }
        if raw.contains("PASSWORD_HASH_INVALID") { return "两步验证密码不正确，请重新连接。" }
        if raw.contains("AUTH_KEY_UNREGISTERED") || raw.contains("SESSION_REVOKED") { return "登录会话已失效，请在设置中移除本机登录后重新登录。" }
        if raw.contains("CHANNEL_PRIVATE") { return "当前账号无法读取这个频道，请先在 Telegram 中确认可以打开该消息。" }
        if raw.contains("deadline exceeded") || raw.contains("timeout") { return "连接超时。请确认手机网络可以访问 Telegram，再重新连接。\n\n\(raw)" }
        return raw
    }
}
