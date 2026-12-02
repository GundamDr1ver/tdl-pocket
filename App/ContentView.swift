import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import Photos

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var preview: URL?
    @State private var removeLogin = false
    @State private var pendingDelete: [DownloadedFile] = []
    @State private var selecting = false
    @State private var selection = Set<URL>()
    @State private var mediaPreview: MediaPreview?
    @State private var shareItems: [URL] = []
    @State private var showShare = false
    @State private var showExportOptions = false
    @State private var notice: String?
    @FocusState private var linkFocused: Bool

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { downloadPage }
                .tabItem { Label("下载", systemImage: "arrow.down.circle") }.tag(0)
            NavigationStack { filesPage }
                .tabItem { Label("已下载", systemImage: "folder") }.tag(1)
            NavigationStack { settingsPage }
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(2)
        }
        .quickLookPreview($preview)
        .fullScreenCover(item: $mediaPreview) { MediaPreviewView(item: $0) }
        .onChange(of: tab) { _, _ in linkFocused = false; selecting = false; selection = [] }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareItems) }
        .alert("提示", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("好") { notice = nil }
        } message: { Text(notice ?? "") }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.refreshFiles() } }
        .confirmationDialog("移除本机登录？已下载文件会保留。", isPresented: $removeLogin, titleVisibility: .visible) {
            Button("移除本机登录", role: .destructive) { model.disconnect(removeSession: true) }
        } message: { Text("这会清除本机的登录会话。如需撤销服务器上的设备授权，请到官方 Telegram 的「设置 → 设备」中结束此会话。") }
        .confirmationDialog("删除 \(pendingDelete.count) 个文件？", isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                pendingDelete.forEach { model.delete($0) }
                selection.subtract(pendingDelete.map(\.url))
                pendingDelete = []
                if model.files.isEmpty { selecting = false }
            }
        }
        .confirmationDialog("导出到", isPresented: $showExportOptions, titleVisibility: .visible) {
            if allSelectedPhotoEligible {
                Button("相册") { saveToPhotos(selectedFiles) }
            }
            Button("本机") { share(selectedFiles) }
        }
    }

    private var downloadPage: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.document.fill")
                        .font(.system(size: 32)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("把文件，留在手机里").font(.headline)
                        Text("照片 · 视频 · 原始文件").font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 8)
                Label(model.connected ? "Telegram 已连接" : model.connecting ? "正在登录" : "尚未连接",
                      systemImage: model.connected ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(model.connected ? Color.green : Color.secondary)
                if !model.active {
                    Button(model.hasSession ? "连接 Telegram" : "登录 Telegram") {
                        if model.credentials.apiID.isEmpty || model.credentials.apiHash.isEmpty { tab = 2 }
                        else { model.connect() }
                    }.accessibilityIdentifier("connect")
                }
            }

            if let step = model.authStep {
                Section(step == "code" ? "验证码" : "两步验证") {
                    Text(model.status).font(.subheadline)
                    if step == "password" {
                        SecureField("两步验证密码", text: $model.authInput).textContentType(.password)
                    } else {
                        TextField("Telegram 验证码", text: $model.authInput)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    }
                    Button("继续") { model.submitAuthentication() }.disabled(model.authInput.isEmpty)
                }
            }

            Section {
                TextField("https://t.me/c/…/123", text: $model.link, axis: .vertical)
                    .lineLimit(2...4).keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().accessibilityLabel("Telegram 消息链接")
                    .focused($linkFocused)
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { model.link = first.trimmingCharacters(in: .whitespacesAndNewlines) }
                    linkFocused = false
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }.labelStyle(.titleAndIcon)
                Button { linkFocused = false; model.download() } label: {
                    Label("下载这条消息", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
                    .disabled(!model.connected || model.downloading || model.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .listRowSeparator(.hidden)
            } header: { Text("消息链接") }
            footer: { Text("在 Telegram 中长按消息，复制链接。支持你能访问的公开频道和已加入的私密群组，包括限制转发的消息。相册按链接对应的单条媒体下载。") }

            Section("状态") {
                Text(model.status).font(.subheadline).accessibilityIdentifier("status")
                if model.downloading {
                    if !model.currentName.isEmpty { Text(model.currentName).font(.caption).lineLimit(2) }
                    if model.total > 0 {
                        ProgressView(value: model.progress)
                        Text("\(AppModel.size(model.completed)) / \(AppModel.size(model.total))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else { ProgressView() }
                    Button("取消下载", role: .destructive) { model.cancelDownload() }
                    Text("下载时请保持 App 在前台。切换后台过久，iOS 会停止下载；返回后可重新下载。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("TDL Pocket")
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { linkFocused = false } } }
    }

    private func canSaveToPhotos(_ file: DownloadedFile) -> Bool {
        guard let kind = FileMediaKind(url: file.url) else { return false }
        return kind == .image || kind == .video
    }

    private func saveToPhotos(_ files: [DownloadedFile]) {
        let items = files.filter(canSaveToPhotos)
        guard !items.isEmpty else { notice = "所选文件不能导入相册"; return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { auth in
            guard auth == .authorized || auth == .limited else {
                DispatchQueue.main.async { notice = "没有相册权限，请在系统设置中允许 TDL Pocket 添加照片" }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                for f in items {
                    if FileMediaKind(url: f.url) == .video {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: f.url)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: f.url)
                    }
                }
            }) { ok, err in
                DispatchQueue.main.async {
                    notice = ok ? "已导入 \(items.count) 个文件到相册" : "导入失败：\(err?.localizedDescription ?? "未知错误")"
                    if ok { selecting = false; selection = [] }
                }
            }
        }
    }

    private func share(_ files: [DownloadedFile]) {
        shareItems = files.map(\.url); showShare = true
    }

    private var selectedFiles: [DownloadedFile] { model.files.filter { selection.contains($0.url) } }

    private var allSelectedPhotoEligible: Bool {
        !selection.isEmpty && selectedFiles.allSatisfy(canSaveToPhotos)
    }

    private func exportSelection() {
        guard !selection.isEmpty else { return }
        if allSelectedPhotoEligible {
            showExportOptions = true
        } else {
            share(selectedFiles)
        }
    }

    private func open(_ file: DownloadedFile) {
        if let kind = FileMediaKind(url: file.url) {
            mediaPreview = MediaPreview(url: file.url, kind: kind)
        } else {
            preview = file.url
        }
    }

    private var filesPage: some View {
        List {
            if model.files.isEmpty {
                ContentUnavailableView("还没有下载文件", systemImage: "tray", description: Text("下载完成后，可预览或导出到「文件」和其他 App。长按文件可导出、导入相册或删除。"))
                    .listRowBackground(Color.clear)
            }
            ForEach(model.files) { file in
                Button {
                    if selecting {
                        if selection.contains(file.url) { selection.remove(file.url) } else { selection.insert(file.url) }
                    } else { open(file) }
                } label: {
                    HStack(spacing: 12) {
                        if selecting {
                            Image(systemName: selection.contains(file.url) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selection.contains(file.url) ? Color.accentColor : Color.secondary)
                        }
                        FileThumbnail(url: file.url, kind: FileMediaKind(url: file.url))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.url.lastPathComponent).font(.subheadline).lineLimit(2).foregroundStyle(.primary)
                            Text(AppModel.size(file.size)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.vertical, 4)
                    .contextMenu {
                        if !selecting {
                            Button { share([file]) } label: { Label("导出 / 保存到文件", systemImage: "square.and.arrow.up") }
                            if canSaveToPhotos(file) {
                                Button { saveToPhotos([file]) } label: { Label("导入相册", systemImage: "photo.on.rectangle") }
                            }
                            Button(role: .destructive) { pendingDelete = [file] } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                    .swipeActions { if !selecting { Button("删除", role: .destructive) { pendingDelete = [file] } } }
            }
        }
        .refreshable { model.refreshFiles() }
            .toolbar {
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { selecting = false; selection = [] }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("导出") { exportSelection() }
                            .disabled(selection.isEmpty)
                        Button("删除", role: .destructive) { pendingDelete = selectedFiles }
                            .disabled(selection.isEmpty)
                        Button(selection.count == model.files.count ? "全不选" : "全选") {
                            selection = selection.count == model.files.count ? [] : Set(model.files.map(\.url))
                        }
                    }
                } else if !model.files.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("多选") { selecting = true }
                    }
                }
            }
    }

    private var settingsPage: some View {
        Form {
            Section {
                TextField("API ID", text: $model.credentials.apiID).keyboardType(.numberPad)
                SecureField("API Hash", text: $model.credentials.apiHash)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("手机号（含 + 国家区号）", text: $model.credentials.phone)
                    .keyboardType(.phonePad).textContentType(.telephoneNumber)
            } header: { Text("Telegram 账号") }
            footer: { Text("凭据保存在本机钥匙串，登录会话加密保存。验证码和两步验证密码不会保存。更换账号前，请先移除本机登录。需要手机网络能够访问 Telegram。") }
                .disabled(model.active || model.hasSession)

            Section {
                Link(destination: URL(string: "https://my.telegram.org/apps")!) {
                    Label("获取 API ID 和 API Hash", systemImage: "arrow.up.right.square")
                }
                Text("用自己的 Telegram 账号登录网站，打开 API development tools，创建应用后复制 API ID 和 API Hash。")
                    .font(.footnote).foregroundStyle(.secondary)
                if model.active {
                    Button("断开连接", role: .destructive) { model.disconnect() }
                }
                if model.hasSession || model.active {
                    Button("移除本机登录", role: .destructive) { removeLogin = true }
                }
            }

            Section("关于") {
                LabeledContent("版本", value: "0.1.1")
                Text("参考 tdl 的下载方式，使用 gotd 直接连接 Telegram。仅下载当前账号可读取的消息，不会转发或上传文件。")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("参考项目 · iyear/tdl", destination: URL(string: "https://github.com/iyear/tdl")!)
                Link("协议库 · gotd/td", destination: URL(string: "https://github.com/gotd/td")!)
                NavigationLink("开源许可") {
                    ScrollView {
                        Text(licenseText)
                            .font(.caption.monospaced()).textSelection(.enabled).padding()
                    }.navigationTitle("开源许可")
                }
            }
        }.navigationTitle("设置")
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "开源许可文件不可用" }
        return text
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
