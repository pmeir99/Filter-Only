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
            if inspected == draft.id { inspected = nil }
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
                                                        expected: job.settings.workflowModel == nil ? sample?.expected(job.settings) : nil, warmup: model.warmup, movieProgress: progress)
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

struct ComparisonWorkspace: View {
    let source: ResultFile
    @ObservedObject var model: Workbench
    @ObservedObject var comparison: WorkflowComparison
    let close: () -> Void
    @State private var editing: FilterWorkflow?
    @State private var metric = ComparisonMetric.time
    @State private var chartOpen = false
    @State private var scrollTo: UUID?

    var body: some View {
        VSplitView {
            ResultDetail(result: comparison.workflows.first { $0.id == comparison.inspected }?.result ?? source, model: model)
                .frame(minHeight: 170)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Workflows").font(.headline)
                    Spacer()
                    Button { chartOpen = true } label: { Label("Chart", systemImage: "chart.bar") }
                        .disabled(!comparison.workflows.contains { $0.result != nil })
                    Button { editing = comparison.newDraft(settings: source.summary.settings) } label: {
                        Label("Add workflow", systemImage: "plus")
                    }.disabled(model.busy)
                    Button("Run all") { comparison.run(source: source, model: model) }
                        .buttonStyle(.borderedProminent).disabled(model.busy || comparison.workflows.isEmpty)
                    Button { close() } label: { Image(systemName: "chevron.down") }.help("Collapse comparison")
                }
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(comparison.workflows) { workflow in
                                card(workflow).id(workflow.id)
                            }
                        }.padding(2)
                    }
                    .onChange(of: scrollTo) { _, id in
                        if let id { reader.scrollTo(id, anchor: .trailing) }
                    }
                }
            }.padding(12).frame(minHeight: 172, idealHeight: 178, maxHeight: 205, alignment: .top)
        }
        .sheet(item: $editing) { draft in
            WorkflowEditor(draft: draft, movie: isMovieInput(source.input)) { saved in
                comparison.update(saved)
                scrollTo = saved.id
            }
        }
        .sheet(isPresented: $chartOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("Workflow results").font(.title2.bold()); Spacer(); Button("Done") { chartOpen = false }.keyboardShortcut(.defaultAction) }
                ScrollView { WorkflowChart(workflows: comparison.workflows, metric: $metric).padding(.trailing, 6) }
            }.padding(20).frame(width: 590, height: 350)
        }
    }

    private func card(_ workflow: FilterWorkflow) -> some View {
        let selected = workflow.result != nil && comparison.inspected == workflow.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(workflow.name).font(.headline).lineLimit(1).help(workflow.name)
                Spacer()
                Menu {
                    Button("Configure…") { editing = workflow }
                    Button("Remove", role: .destructive) { comparison.remove(workflow.id) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(model.busy).accessibilityLabel("Options for " + workflow.name)
            }
            WorkflowPicker(selection: Binding(get: { workflow.settings.workflowModel }, set: { choice in
                var updated = workflow
                updated.settings.workflowModel = choice
                comparison.update(updated)
            })).disabled(model.busy)
            Divider()
            if let summary = workflow.result?.summary {
                Button { comparison.inspected = workflow.id } label: {
                    HStack {
                        Image(systemName: selected ? "checkmark.circle.fill" : "eye").foregroundStyle(Color.accentColor)
                        Text(summary.decision)
                        Spacer()
                        Text(summary.totalMS.formatted(.number.precision(.fractionLength(1))) + " ms").monospacedDigit().help("Elapsed time from receiving this workflow’s input to its finished output")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Inspect the result and timing breakdown for " + workflow.name)
            } else if let error = workflow.error {
                Text(error).foregroundStyle(.orange).lineLimit(1).help(error)
            } else if comparison.running == workflow.id {
                HStack { ProgressView().controlSize(.mini); Text("Running") }
            } else {
                Text(comparison.running == nil ? "Ready to run" : "Queued").foregroundStyle(.secondary)
            }
        }.font(.callout).padding(12).frame(width: 218, alignment: .leading)
        .background(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.25)) }
        .accessibilityElement(children: .contain)
    }
}

private struct WorkflowPicker: View {
    @Binding var selection: WorkflowModel?
    var body: some View {
        Picker("Model", selection: $selection) {
            Text("Configured filter").tag(nil as WorkflowModel?)
            ForEach(WorkflowModel.groups.indices, id: \.self) { i in
                Section(WorkflowModel.groups[i].0) {
                    ForEach(WorkflowModel.groups[i].1, id: \.self) { model in
                        Text(model.label).tag(Optional(model))
                    }
                }
            }
        }.pickerStyle(.menu)
    }
}

private struct WorkflowEditor: View {
    @State var draft: FilterWorkflow
    let movie: Bool
    let save: (FilterWorkflow) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text("Workflow settings").font(.title2.bold()).padding([.top, .horizontal])
            Form {
                TextField("Name", text: $draft.name)
                WorkflowPicker(selection: $draft.settings.workflowModel)
                if let choice = draft.settings.workflowModel {
                    LabeledContent("Output", value: choice.coverage)
                    if choice != .adult { MaskControls(settings: $draft.settings) }
                } else {
                    FilterControls(settings: $draft.settings)
                }
                if movie { VideoControls(settings: $draft.settings) }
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
    case time = "Input to output", masked = "Frames masked", blocked = "Fully blocked"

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
