import SwiftUI

@main
struct MolerApp: App {
    @StateObject private var clean = CleanModel()
    @StateObject private var status = StatusModel()
    @State private var page: Page? = .clean

    enum Page: String, CaseIterable, Identifiable {
        case clean, disk, status, software, history
        var id: Self { self }
        var title: String {
            switch self {
            case .clean: "逐项清理"
            case .disk: "磁盘分析"
            case .status: "系统状态"
            case .software: "软件盘点"
            case .history: "操作历史"
            }
        }
        var icon: String {
            switch self {
            case .clean: "checklist"
            case .disk: "internaldrive"
            case .status: "waveform.path.ecg"
            case .software: "square.stack.3d.up"
            case .history: "clock.arrow.circlepath"
            }
        }
    }

    var body: some Scene {
        Window("Moler", id: "main") {
            NavigationSplitView {
                VStack(spacing: 4) {
                    List(Page.allCases, selection: $page) { entry in
                        Label(entry.title, systemImage: entry.icon).tag(entry)
                    }
                    .listStyle(.sidebar)
                    Text("Mole \(Engine.version)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 14)
                }
                .navigationSplitViewColumnWidth(min: 155, ideal: 195, max: 240)
            } detail: {
                switch page ?? .clean {
                case .clean: CleanView(model: clean)
                case .disk: DiskView()
                case .status: StatusView(model: status)
                case .software: InventoryView(history: false)
                case .history: InventoryView(history: true)
                }
            }.frame(minWidth: 760, minHeight: 500)
        }.defaultSize(width: 1000, height: 640)

        MenuBarExtra("Moler", systemImage: "checkmark.shield") {
            StatusView(model: status, compact: true)
        }.menuBarExtraStyle(.window)
    }
}
