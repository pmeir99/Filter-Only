import Charts
import SwiftUI

struct FilterWorkflow: Identifiable {
    let id = UUID()
    var name: String
    var settings: Settings
    var result: ResultFile?
    var error: String?
}

@MainActor final class WorkflowComparison: ObservableObject {
    @Published private(set) var workflows = [FilterWorkflow]()
    @Published var inspected: UUID?
    @Published private(set) var running: UUID?
    private var nextNumber = 1

    func newDraft(settings: Settings) -> FilterWorkflow {
        FilterWorkflow(name: "Workflow \(nextNumber)", settings: settings)
    }

    func update(_ draft: FilterWorkflow) {
        guard let i = index(draft.id) else {
            workflows.append(draft)
            nextNumber += 1
            return
        }
        workflows[i].name = draft.name
        if workflows[i].settings != draft.settings {
            workflows[i].settings = draft.settings
            workflows[i].result = nil
            workflows[i].error = nil
        }
    }

    func remove(_ id: UUID) {
        workflows.removeAll { $0.id == id }
        if inspected == id { inspected = nil }
    }

    private func index(_ id: UUID) -> Int? { workflows.firstIndex { $0.id == id } }

    func run(source: ResultFile, model: Workbench) {
        guard !model.busy, !workflows.isEmpty else { return }
        let jobs = workflows
        let sample = model.referenceSample(for: source)
        inspected = nil
        for i in workflows.indices {
            workflows[i].result = nil
            workflows[i].error = nil
        }
        model.busy = true
        model.task = Task {
            defer {
                running = nil
                model.activeMovie = nil
                model.progress = ""
                model.busy = false
                model.task = nil
            }
            do {
                let policy = try Policy.current()
                for (offset, job) in jobs.enumerated() {
                    try Task.checkCancellation()
                    guard let i = index(job.id) else { continue }
                    running = job.id
                    model.progress = "\(job.name) · \(offset + 1) of \(jobs.count)"
                    let progress = isMovieInput(source.input) ? MovieProgress() : nil
                    model.activeMovie = progress
                    do {
                        let result = try await pipeline(source.input, settings: job.settings, policy: policy,
                                                        expected: sample?.expected(job.settings), movieProgress: progress)
                        try Task.checkCancellation()
                        workflows[i].result = result
                        if inspected == nil { inspected = job.id }
                    } catch is CancellationError { throw CancellationError() }
                    catch { workflows[i].error = error.localizedDescription }
                }
            } catch is CancellationError {
                for i in workflows.indices where workflows[i].result == nil && workflows[i].error == nil {
                    workflows[i].error = "Cancelled"
                }
            } catch { model.message = error.localizedDescription }
        }
    }
}

struct ResultWorkspace: View {
    let source: ResultFile
    @ObservedObject var model: Workbench
    @State private var expanded = false

    var body: some View {
        if expanded, let comparison = model.comparisons[source.id] {
            ComparisonWorkspace(source: source, model: model, comparison: comparison) { expanded = false }
        } else {
            VStack(spacing: 0) {
                ResultDetail(result: source, model: model)
                Divider()
                HStack {
                    Button {
                        if model.comparisons[source.id] == nil {
                            let comparison = WorkflowComparison()
                            comparison.update(comparison.newDraft(settings: source.summary.settings))
                            model.comparisons[source.id] = comparison
                        }
                        expanded = true
                    } label: { Label("Compare workflows", systemImage: "chart.bar.xaxis") }
                    Spacer()
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
    }
}

private struct ResultDetail: View {
    let result: ResultFile
    @ObservedObject var model: Workbench

    var body: some View {
        HSplitView {
            PhotoCanvas(result: result, model: model).id(result.id)
            Inspector(result: result, model: model).id(result.id).frame(minWidth: 250, idealWidth: 290, maxWidth: 380)
        }
    }
}

private struct ComparisonWorkspace: View {
    let source: ResultFile
    @ObservedObject var model: Workbench
    @ObservedObject var comparison: WorkflowComparison
    let close: () -> Void
    @State private var editing: FilterWorkflow?
    @State private var metric = ComparisonMetric.time

    var body: some View {
        VSplitView {
            ResultDetail(result: comparison.workflows.first { $0.id == comparison.inspected }?.result ?? source, model: model)
                .frame(minHeight: 170)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Workflow comparison").font(.headline)
                    Spacer()
                    Button("Add workflow") { editing = comparison.newDraft(settings: source.summary.settings) }
                        .disabled(model.busy)
                    Button("Run all") { comparison.run(source: source, model: model) }
                        .buttonStyle(.borderedProminent).disabled(model.busy || comparison.workflows.isEmpty)
                    Button { close() } label: { Image(systemName: "chevron.down") }
                        .help("Collapse comparison")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(comparison.workflows) { workflow in
                            row(workflow)
                            Divider()
                        }
                        if comparison.workflows.contains(where: { $0.result != nil }) {
                            WorkflowChart(workflows: comparison.workflows, metric: $metric)
                        }
                    }.padding(.trailing, 4)
                }
            }.padding(12).frame(minHeight: 155, idealHeight: 255)
        }
        .sheet(item: $editing) { draft in
            WorkflowEditor(draft: draft) { comparison.update($0) }
        }
    }

    private func row(_ workflow: FilterWorkflow) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(workflow.name).font(.callout.bold())
                Text(workflow.settings.skinOnly ? "MediaPipe skin" : workflow.settings.profile.rawValue)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let summary = workflow.result?.summary {
                Text(summary.decision + " · " + summary.totalMS.formatted(.number.precision(.fractionLength(1))) + " ms")
                    .font(.callout).monospacedDigit()
                Button(comparison.inspected == workflow.id ? "Viewing" : "Inspect") { comparison.inspected = workflow.id }
                    .disabled(comparison.inspected == workflow.id)
            } else if let error = workflow.error {
                Text(error).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            } else if comparison.running == workflow.id {
                ProgressView().controlSize(.small)
            } else if comparison.running != nil {
                Text("Queued").font(.caption).foregroundStyle(.secondary)
            }
            Button("Edit") { editing = workflow }.disabled(model.busy)
            Button { comparison.remove(workflow.id) } label: { Image(systemName: "minus.circle") }
                .help("Remove " + workflow.name).disabled(model.busy)
        }.padding(.vertical, 2)
    }
}

private struct WorkflowEditor: View {
    @State var draft: FilterWorkflow
    let save: (FilterWorkflow) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text("Workflow settings").font(.title2.bold()).padding([.top, .horizontal])
            Form {
                TextField("Name", text: $draft.name)
                FilterControls(settings: $draft.settings)
                VideoControls(settings: $draft.settings)
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") { save(draft); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding([.horizontal, .bottom])
        }.frame(width: 520, height: 550)
    }
}

private enum ComparisonMetric: String, CaseIterable {
    case time = "Processing time", masked = "Frames masked", blocked = "Fully blocked"

    func value(_ result: Summary) -> Double? {
        switch self {
        case .time: return result.totalMS
        case .masked, .blocked:
            guard result.decision != "Failed", result.frames > 0 else { return nil }
            let count = self == .masked ? result.maskedFrames : result.fullyBlockedFrames
            return count.map { 100 * Double($0) / Double(result.frames) }
        }
    }

    func label(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + (self == .time ? " ms" : "%")
    }
}

private struct WorkflowChart: View {
    let workflows: [FilterWorkflow]
    @Binding var metric: ComparisonMetric

    private struct Bar: Identifiable {
        let id: UUID
        let name: String
        let value: Double
    }

    var body: some View {
        let bars = workflows.compactMap { workflow -> Bar? in
            guard let summary = workflow.result?.summary, let value = metric.value(summary) else { return nil }
            return Bar(id: workflow.id, name: workflow.name, value: value)
        }
        VStack(alignment: .leading, spacing: 10) {
            Picker("Compare", selection: $metric) {
                ForEach(ComparisonMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if bars.isEmpty {
                Text("No measured values for this metric.").foregroundStyle(.secondary)
            } else {
                Chart(bars) { bar in
                    BarMark(x: .value(metric.rawValue, bar.value), y: .value("Workflow", bar.id.uuidString))
                        .foregroundStyle(.teal.gradient).cornerRadius(4)
                        .accessibilityLabel(bar.name).accessibilityValue(metric.label(bar.value))
                        .annotation(position: .trailing) { Text(metric.label(bar.value)).font(.caption.monospacedDigit()) }
                }
                .chartYAxis {
                    AxisMarks(values: bars.map { $0.id.uuidString }) { value in
                        AxisValueLabel {
                            if let id = value.as(String.self), let bar = bars.first(where: { $0.id.uuidString == id }) {
                                Text(bar.name).lineLimit(1)
                            }
                        }
                    }
                }
                .chartXScale(domain: 0...(metric == .time ? max(1, bars.map(\.value).max() ?? 1) : 100))
                .chartXScale(range: .plotDimension(endPadding: 80))
                .frame(height: CGFloat(36 + bars.count * 30))
            }
        }.padding(.vertical, 6)
    }
}
