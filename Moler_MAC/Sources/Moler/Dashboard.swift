import AppKit
import SwiftUI

func bytes(_ count: Int64) -> String {
    if count < 1_000 { return "\(count) B" }
    return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
}

struct DiskScan: Decodable, Sendable {
    struct Entry: Decodable, Identifiable, Sendable {
        let name: String
        let path: String
        let size: Int64
        let scan_status: String
        let is_dir: Bool
        var id: String { path }
    }

    let scan_status: String
    let total_size: Int64
    let entries: [Entry]?
}

struct DiskView: View {
    @State private var location: URL?
    @State private var parents: [URL] = []
    @State private var scan: DiskScan?
    @State private var error: String?
    @State private var running = false
    @State private var generation = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("磁盘分析", systemImage: "internaldrive").font(.largeTitle.weight(.semibold))
                Spacer()
                Button("上一级") {
                    guard let parent = parents.popLast() else { return }
                    inspect(parent)
                }.disabled(parents.isEmpty || running)
                Button("选择文件夹…") { choose() }.buttonStyle(.borderedProminent)
            }
            if let location {
                Text(location.path).font(.callout.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if running {
                ProgressView("正在扫描…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let scan {
                HStack {
                    Text(scan.scan_status == "unavailable" ? "用量未知" : bytes(scan.total_size))
                        .font(.title.bold())
                    if scan.scan_status != "complete" {
                        Text(scan.scan_status == "partial" ? "部分结果 · 已知下界" : "扫描不可用")
                            .foregroundStyle(.secondary)
                    }
                }
                List((scan.entries ?? []).sorted { $0.size > $1.size }) { item in
                    HStack {
                        Button {
                            if let location { parents.append(location) }
                            inspect(URL(fileURLWithPath: item.path))
                        } label: {
                            Label(item.name, systemImage: item.is_dir ? "folder" : "doc")
                        }.buttonStyle(.plain).disabled(!item.is_dir)
                        Spacer()
                        Text(item.scan_status == "unavailable" ? "未知" : bytes(item.size))
                            .monospacedDigit()
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }.buttonStyle(.borderless).help("在 Finder 显示")
                    }
                }.listStyle(.inset)
            } else {
                ContentUnavailableView("选择磁盘或文件夹", systemImage: "folder.badge.plus",
                                       description: Text("可以选择外置磁盘。分析仅统计用量。"))
                    .frame(maxHeight: .infinity)
            }
        }.padding(24)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "分析"
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            parents = []
            inspect(url)
        }
    }

    private func inspect(_ url: URL) {
        let token = UUID()
        generation = token
        location = url
        scan = nil
        error = nil
        running = true
        Task {
            do {
                let result = try await Engine.read(DiskScan.self, ["analyze", "--json", url.path])
                if generation == token { scan = result }
            } catch {
                if generation == token { self.error = error.localizedDescription }
            }
            if generation == token { running = false }
        }
    }
}

struct SystemSnapshot: Decodable, Sendable {
    struct CPU: Decodable, Sendable { let usage: Double }
    struct Memory: Decodable, Sendable { let used_percent: Double }
    struct Disk: Decodable, Sendable {
        let mount: String
        let used_percent: Double
    }
    let cpu: CPU?
    let memory: Memory?
    let disks: [Disk]?
}

@MainActor
final class StatusModel: ObservableObject {
    @Published private(set) var snapshot: SystemSnapshot?
    @Published private(set) var message: String?
    @Published private(set) var latest: Date?
    private var views: Set<UUID> = []
    private var watcher: Task<Void, Never>?

    func subscribe(_ id: UUID) {
        views.insert(id)
        guard watcher == nil else { return }
        watcher = Task {
            while !Task.isCancelled {
                do {
                    let result = try await Engine.read(SystemSnapshot.self, ["status", "--json"])
                    guard !Task.isCancelled else { return }
                    snapshot = result
                    latest = .now
                    message = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    message = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func unsubscribe(_ id: UUID) {
        views.remove(id)
        if views.isEmpty {
            watcher?.cancel()
            watcher = nil
        }
    }
}

struct StatusView: View {
    @ObservedObject var model: StatusModel
    var compact = false
    @State private var subscription = UUID()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if compact {
                HStack {
                    Text("系统状态").font(.headline)
                    Spacer()
                    Button("打开 Moler") {
                        openWindow(id: "main")
                        NSApp.activate()
                    }
                }
            } else {
                Label("系统状态", systemImage: "waveform.path.ecg")
                    .font(.largeTitle.weight(.semibold))
            }
            metric("CPU", model.snapshot?.cpu?.usage)
            metric("内存", model.snapshot?.memory?.used_percent)
            if let disk = model.snapshot?.disks?.first(where: { $0.mount == "/" }) {
                metric("启动磁盘", disk.used_percent)
            }
            if let latest = model.latest {
                Text("上次采样 \(latest, format: .dateTime.hour().minute().second())")
                    .foregroundStyle(.secondary)
            }
            if let message = model.message {
                Text(message).foregroundStyle(.secondary)
            }
            if !compact { Spacer() }
        }
        .padding(compact ? 16 : 24)
        .frame(minWidth: compact ? 260 : nil)
        .onAppear { model.subscribe(subscription) }
        .onDisappear { model.unsubscribe(subscription) }
    }

    private func metric(_ name: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(name, value: value.map { String(format: "%.0f%%", $0) } ?? "—")
            if let value { ProgressView(value: min(max(value, 0), 100), total: 100).accessibilityLabel(name) }
        }
    }
}

struct AppRecord: Decodable, Identifiable, Sendable {
    let name: String
    let path: String
    let source: String
    let size: String
    var id: String { path }
}

struct HistoryRecord: Decodable, Sendable {
    struct Deletion: Decodable, Sendable {
        let timestamp: String
        let mode: String
        let status: String
        let path: String
    }
    let deletions: [Deletion]?
}

struct InventoryView: View {
    var history: Bool
    @State private var apps: [AppRecord] = []
    @State private var deletions: [HistoryRecord.Deletion] = []
    @State private var message: String?
    @State private var running = false
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(history ? "操作历史" : "软件盘点", systemImage: history ? "clock.arrow.circlepath" : "square.stack.3d.up")
                    .font(.largeTitle.weight(.semibold))
                Spacer()
                Button("刷新") { refresh() }.disabled(running)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if running {
                ProgressView("正在读取…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if history {
                if deletions.isEmpty {
                    ContentUnavailableView("暂无记录", systemImage: "clock").frame(maxHeight: .infinity)
                } else {
                    List(Array(deletions.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.path).lineLimit(1).truncationMode(.middle)
                            Text("\(row.timestamp) · \(row.mode) · \(row.status)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.listStyle(.inset)
                }
            } else {
                TextField("搜索应用名称", text: $query).textFieldStyle(.roundedBorder)
                List(apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Text(app.source).foregroundStyle(.secondary)
                        Text(app.size).monospacedDigit()
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }.buttonStyle(.borderless).help("在 Finder 显示")
                    }
                }.listStyle(.inset)
            }
        }
        .padding(24)
        .onAppear { refresh() }
    }

    private func refresh() {
        guard !running else { return }
        running = true
        message = nil
        Task {
            do {
                if history {
                    let data = try await Engine.read(HistoryRecord.self, ["history", "--json", "--limit", "50"])
                    deletions = data.deletions ?? []
                } else {
                    apps = try await Engine.read([AppRecord].self, ["uninstall", "--list"])
                }
            } catch {
                message = error.localizedDescription
            }
            running = false
        }
    }
}
