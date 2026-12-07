import SwiftUI

@MainActor
final class CleanModel: ObservableObject {
    enum Phase { case idle, scanning, review, applying, done }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var items: [Candidate] = []
    @Published var selected: Set<Int> = []
    @Published private(set) var results: [Int: ItemStatus] = [:]
    @Published private(set) var confirmed: Set<Int> = []
    @Published private(set) var partial = false
    @Published private(set) var message: String?
    private var session: CleanSession?
    private var generation = UUID()

    var checked: [Candidate] { items.filter { selected.contains($0.id) } }
    var total: Int64 { checked.reduce(0) { $0 + $1.size } }

    func scan() {
        guard phase != .applying else { return }
        session?.cancel()
        let token = UUID()
        generation = token
        items = []
        selected = []
        confirmed = []
        results = [:]
        partial = false
        message = nil
        phase = .scanning
        do {
            let connection = try CleanSession()
            session = connection
            Task {
                do {
                    for try await event in connection.events {
                        guard generation == token else { return }
                        try ingest(event)
                    }
                    guard generation == token else { return }
                    if phase == .review {
                        message = "扫描结果已过期，请重新扫描。"
                        selected = []
                        phase = .idle
                    } else if phase == .scanning || phase == .applying {
                        throw EngineError.invalidReply
                    }
                    session = nil
                } catch {
                    guard generation == token else { return }
                    setFailure(error)
                }
            }
        } catch {
            setFailure(error)
        }
    }

    func apply(_ ids: Set<Int>) {
        guard phase == .review, let session, !ids.isEmpty,
              ids == selected, ids.isSubset(of: Set(items.map(\.id)))
        else { return }
        confirmed = ids
        phase = .applying
        do {
            try session.submit(ids)
        } catch {
            setFailure(error)
        }
    }

    func cancel() {
        if phase == .scanning {
            generation = UUID()
            session?.cancel()
            session = nil
            phase = .idle
            message = "已取消扫描。"
        } else if phase == .applying {
            session?.cancel()
            message = "正在停止后续项目。"
        }
    }

    private func ingest(_ event: CleanEvent) throws {
        switch event.kind {
        case .preview:
            guard phase == .scanning, let items = event.items, let partial = event.partial,
                  items.count <= 250, Set(items.map(\.id)).count == items.count,
                  items.allSatisfy({ $0.size >= 0 && $0.id >= 0 && $0.id < 250 })
            else { throw EngineError.invalidReply }
            self.items = items
            self.partial = partial
            phase = .review
        case .result:
            guard phase == .applying, let id = event.id, let status = event.status,
                  confirmed.contains(id), results[id] == nil else { throw EngineError.invalidReply }
            results[id] = status
        case .finished:
            guard phase == .applying, Set(results.keys) == confirmed else { throw EngineError.invalidReply }
            message = nil
            phase = .done
        }
    }

    private func setFailure(_ error: Error) {
        if phase == .applying {
            for id in confirmed where results[id] == nil { results[id] = .unknown }
            phase = .done
        } else {
            phase = .idle
        }
        session?.cancel()
        session = nil
        message = error.localizedDescription
    }
}

struct CleanView: View {
    @ObservedObject var model: CleanModel
    @State private var review: Review?

    struct Review: Identifiable {
        let id = UUID()
        let items: [Candidate]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("逐项清理", systemImage: "checklist")
                    .font(.system(size: 30, weight: .semibold))
                Text("扫描超过 7 天的诊断报告、轮转日志和 App 旧日志。勾选并确认后，Mole 只会将所选文件移入废纸篓。")
                    .foregroundStyle(.secondary)
            }

            if let message = model.message {
                Text(message).foregroundStyle(.secondary).accessibilityIdentifier("clean-message")
            }
            if model.partial && model.phase == .review {
                Label("部分位置未能扫描，或已达到 250 项上限。可审查已列出的单个文件。", systemImage: "info.circle")
                    .font(.callout)
            }

            switch model.phase {
            case .idle:
                empty("等待扫描", "扫描结果默认全部未勾选。", symbol: "doc.text.magnifyingglass")
            case .scanning:
                VStack {
                    Spacer()
                    ProgressView("正在扫描文件…")
                    Spacer()
                }.frame(maxWidth: .infinity)
            case .review:
                if model.items.isEmpty {
                    empty("暂无符合条件的文件", "较新的文件和受保护的路径会保留。", symbol: "checkmark.circle")
                } else {
                    Text("找到 \(model.items.count) 项 · \(bytes(model.items.reduce(0) { $0 + $1.size }))")
                        .font(.headline.monospacedDigit())
                        .accessibilityIdentifier("clean-candidates")
                    List {
                        ForEach(Candidate.Category.allCases, id: \.self) { category in
                            let group = model.items.filter { $0.category == category }
                            if !group.isEmpty {
                                Section("\(category.label) · \(group.count) 项") {
                                    ForEach(group) { item in
                                        Toggle(isOn: selection(for: item.id)) { itemRow(item) }
                                            .accessibilityIdentifier("candidate-\(item.id)")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            case .applying, .done:
                List(model.items.filter { model.confirmed.contains($0.id) }) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        itemRow(item)
                        Text(model.results[item.id]?.label ?? "等待处理")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .accessibilityIdentifier("clean-results")
            }

            Divider()
            HStack {
                if model.phase == .scanning || model.phase == .applying {
                    Button("取消") { model.cancel() }
                    Spacer()
                    if model.phase == .applying {
                        ProgressView().controlSize(.small)
                        Text("已返回 \(model.results.count) / \(model.confirmed.count) 项")
                    }
                } else {
                    Button(model.phase == .idle ? "扫描" : "重新扫描") { model.scan() }
                        .accessibilityIdentifier("clean-scan")
                    if model.phase == .review && !model.items.isEmpty {
                        Button("全选") { model.selected = Set(model.items.map(\.id)) }
                        Button("取消全选") { model.selected = [] }.disabled(model.selected.isEmpty)
                        Spacer()
                        Text("已选 \(model.selected.count) 项 · \(bytes(model.total))")
                            .foregroundStyle(.secondary)
                        Button("审查所选项") { review = Review(items: model.checked) }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.selected.isEmpty)
                            .accessibilityIdentifier("clean-review")
                    } else {
                        Spacer()
                        if model.phase == .done {
                            Text("移入废纸篓 \(model.results.values.filter { $0 == .trashed }.count) / \(model.confirmed.count) 项")
                                .accessibilityIdentifier("clean-totals")
                        }
                    }
                }
            }
        }
        .padding(24)
        .sheet(item: $review) { review in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认移入废纸篓").font(.title2.bold())
                Text("将处理以下 \(review.items.count) 个文件。").foregroundStyle(.secondary)
                List(review.items) { itemRow($0) }
                    .listStyle(.inset)
                HStack {
                    Spacer()
                    Button("返回") { self.review = nil }.keyboardShortcut(.cancelAction)
                    Button("移入废纸篓") {
                        model.apply(Set(review.items.map(\.id)))
                        self.review = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("clean-apply")
                }
            }
            .padding(22)
            .frame(minWidth: 600, minHeight: 340)
        }
    }

    private func selection(for id: Int) -> Binding<Bool> {
        Binding {
            model.selected.contains(id)
        } set: { value in
            if value { model.selected.insert(id) } else { model.selected.remove(id) }
        }
    }

    private func itemRow(_ item: Candidate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1)
                Text(item.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(item.category.label).font(.caption).foregroundStyle(.secondary)
            Text(bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .help(item.path)
    }

    private func empty(_ title: String, _ description: String, symbol: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(description)
        }.frame(maxHeight: .infinity)
    }
}
