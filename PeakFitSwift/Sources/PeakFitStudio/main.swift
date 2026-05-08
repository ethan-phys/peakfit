import AppKit
import SwiftUI
import UniformTypeIdentifiers

let maxPeakCount = 12
let appBackground = Color(red: 0.944, green: 0.958, blue: 0.984)
let appChrome = Color(red: 0.996, green: 0.997, blue: 1.000)
let panelBackground = Color(red: 0.977, green: 0.982, blue: 0.990)
let panelBackgroundRaised = Color(red: 0.918, green: 0.950, blue: 0.978)
let plotBackground = Color(red: 0.969, green: 0.975, blue: 0.984)
let borderColor = Color(red: 0.875, green: 0.895, blue: 0.925)
let primaryText = Color(red: 0.060, green: 0.065, blue: 0.080)
let secondaryText = Color(red: 0.505, green: 0.525, blue: 0.570)
let mutedText = Color(red: 0.670, green: 0.690, blue: 0.730)
let accentBlue = Color(red: 0.765, green: 0.915, blue: 0.975)
let accentBlueBright = Color(red: 0.135, green: 0.370, blue: 0.590)
let accentGreen = Color(red: 0.620, green: 0.875, blue: 0.700)
let accentRed = Color(red: 0.835, green: 0.245, blue: 0.340)
let accentAmber = Color(red: 0.945, green: 0.735, blue: 0.325)

struct DataPoint: Identifiable {
    let id = UUID()
    let x: Double
    let y: Double
}

struct Dataset: Identifiable {
    var id = UUID()
    var name: String
    var data: [DataPoint]
    var fit: FitResult?
}

struct Peak {
    var amplitude: Double
    var center: Double
    var width: Double
    var fixedCenter: Bool
    var fixedWidth: Bool
    var tiedToShift: Bool = false
    var referenceCenter: Double = 0
}

struct FitModel {
    var shape: PeakShape
    var baseline: BaselineType
    var peaks: [Peak]
    var c0: Double
    var c1: Double
    var x0: Double
    var yMin: Double
    var yMax: Double
    var xSpan: Double
    var groupFit: Bool = false
    var relativeShift: Bool = false
    var globalShift: Double = 0
}

struct FitRow: Identifiable {
    let id = UUID()
    let x: Double
    let observed: Double
    let baseline: Double
    let fitted: Double
    let residual: Double
    let components: [Double]
}

struct FitStats {
    let points: Int
    let parameters: Int
    let dof: Int
    let sse: Double
    let rmse: Double
    let reducedChi2: Double
    let r2: Double
    let maxAbsResidual: Double
}

struct FitResult {
    var model: FitModel
    var rows: [FitRow]
    var stats: FitStats
    var range: ClosedRange<Double>
    var sharedCenters: [Double] = []
}

enum PeakShape: String, CaseIterable, Identifiable {
    case gaussian = "Gaussian"
    case lorentzian = "Lorentzian"
    case pseudoVoigt = "Pseudo-Voigt"
    var id: String { rawValue }
}

enum BaselineType: String, CaseIterable, Identifiable {
    case constant = "Constant"
    case linear = "Linear"
    case none = "None"
    var id: String { rawValue }
}

struct PeakConstraint: Identifiable {
    let id = UUID()
    var center: Double
    var width: Double
    var fixedCenter: Bool
    var fixedWidth: Bool
    var tiedToShift: Bool
}

@MainActor
final class PeakFitStore: ObservableObject {
    @Published var datasets: [Dataset] = []
    @Published var activeDatasetID: Dataset.ID?
    @Published var rawText = ""
    @Published var rangeMin = ""
    @Published var rangeMax = ""
    @Published var displayRange: ClosedRange<Double>?
    @Published var shape: PeakShape = .gaussian
    @Published var baseline: BaselineType = .constant
    @Published var peakCount = 3
    @Published var groupFit = false
    @Published var relativeShiftModel = false
    @Published var constraints: [PeakConstraint] = []
    @Published var status = "Load data or use the example spectrum."

    init() {
        loadExample()
    }

    var activeDataset: Dataset? {
        guard let activeDatasetID,
            let dataset = datasets.first(where: { $0.id == activeDatasetID })
        else {
            return datasets.first
        }
        return dataset
    }

    var activeFit: FitResult? {
        activeDataset?.fit
    }

    func loadExample() {
        rawText = [
            exampleDataset(name: "Sample A", shift: 0, scale: 1, offset: 0),
            exampleDataset(name: "Sample B", shift: 1.4, scale: 0.82, offset: 7),
        ].joined(separator: "\n\n")
        syncDatasets(resetRange: true)
        peakCount = 3
        seedConstraints()
        status = "Two example datasets loaded."
    }

    func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = importableTextTypes
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK {
            let blocks = panel.urls.compactMap { url -> String? in
                guard let text = readTextFile(url) else { return nil }
                return "# \(url.lastPathComponent)\n\(text)"
            }
            loadImportedText(blocks.joined(separator: "\n\n"), fileCount: blocks.count)
        }
    }

    func loadImportedText(_ text: String, fileCount: Int) {
        rawText = normalizedLineEndings(text)
        syncDatasets(resetRange: true)
        seedConstraints()
        if datasets.isEmpty {
            status =
                "No two-column numeric data found in selected file\(fileCount == 1 ? "" : "s")."
        } else {
            let points = datasets.map(\.data.count).reduce(0, +)
            status =
                "\(datasets.count) dataset\(datasets.count == 1 ? "" : "s") imported from \(fileCount) file\(fileCount == 1 ? "" : "s") (\(points) points)."
        }
    }

    func loadDebugImportIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flagIndex = arguments.firstIndex(of: "--import"),
            arguments.indices.contains(flagIndex + 1)
        else { return }
        let path = arguments[flagIndex + 1]
        let url = URL(fileURLWithPath: path)
        if let text = readTextFile(url) {
            loadImportedText("# \(url.lastPathComponent)\n\(text)", fileCount: 1)
        } else {
            status = "Import failed: could not read \(url.lastPathComponent)."
        }
    }

    func syncDatasets(resetRange: Bool = false) {
        let previous = Dictionary(grouping: datasets, by: \.name)
        var usedNames: [String: Int] = [:]
        var next = parseDatasets(rawText)
        for index in next.indices {
            let name = next[index].name
            let occurrence = usedNames[name, default: 0]
            if let match = previous[name]?[safe: occurrence] {
                next[index].id = match.id
                next[index].fit = match.fit
            }
            usedNames[name] = occurrence + 1
        }
        datasets = next
        if activeDatasetID == nil || !datasets.contains(where: { $0.id == activeDatasetID }) {
            activeDatasetID = datasets.first?.id
        }
        if resetRange, let data = activeDataset?.data, let first = data.first, let last = data.last
        {
            rangeMin = format(first.x, digits: 6)
            rangeMax = format(last.x, digits: 6)
            displayRange = first.x...last.x
        }
    }

    func selectDataset(_ id: Dataset.ID?) {
        guard let id, datasets.contains(where: { $0.id == id }) else {
            activeDatasetID = datasets.first?.id
            return
        }
        activeDatasetID = id
    }

    func useFullRange() {
        syncDatasets()
        guard let data = activeDataset?.data, let first = data.first, let last = data.last else {
            return
        }
        rangeMin = format(first.x, digits: 6)
        rangeMax = format(last.x, digits: 6)
        displayRange = first.x...last.x
        clearFits()
        seedConstraints()
    }

    func applyRange() {
        guard let range = rangeFromFields() else {
            status = "Enter a valid fit range with Min x < Max x."
            return
        }
        displayRange = range
        status =
            "Display range applied: \(format(range.lowerBound, digits: 6)) to \(format(range.upperBound, digits: 6))."
    }

    func seedConstraints() {
        guard let data = fitRangeData(for: activeDataset) ?? activeDataset?.data else { return }
        let seeds = estimateInitialPeaks(data: data, count: peakCount)
        constraints = seeds.map {
            PeakConstraint(
                center: $0.center, width: $0.width, fixedCenter: false, fixedWidth: false,
                tiedToShift: false)
        }
    }

    func clearFits() {
        for index in datasets.indices {
            datasets[index].fit = nil
        }
    }

    func fitAll() {
        syncDatasets()
        let inputs = datasets.compactMap { dataset -> (Int, [DataPoint])? in
            guard let index = datasets.firstIndex(where: { $0.id == dataset.id }),
                let data = fitRangeData(for: dataset), data.count >= 8
            else { return nil }
            return (index, data)
        }
        guard !inputs.isEmpty else {
            status = "Load at least one dataset with 8 points in range."
            return
        }
        if groupFit && inputs.count > 1 {
            let fits = fitGroup(inputs: inputs.map { $0.1 })
            for (offset, input) in inputs.enumerated() {
                datasets[input.0].fit = fits[offset]
            }
            status = "Group fit complete: \(inputs.count) datasets."
        } else {
            for input in inputs {
                datasets[input.0].fit = fitModel(data: input.1)
            }
            status = "Fit complete: \(inputs.count) dataset\(inputs.count == 1 ? "" : "s")."
        }
    }

    func exportCSV() {
        let fitted = datasets.filter { $0.fit != nil }
        guard !fitted.isEmpty else {
            status = "Run a fit before exporting."
            return
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue =
            fitted.count == 1 ? "fit_\(safeName(fitted[0].name)).csv" : "fit_reports"
        if fitted.count == 1 {
            panel.allowedContentTypes = [.commaSeparatedText]
        }
        if panel.runModal() == .OK, let url = panel.url {
            do {
                if fitted.count == 1, let fit = fitted[0].fit {
                    try reportCSV(fit: fit, datasetName: fitted[0].name).write(
                        to: url, atomically: true, encoding: .utf8)
                } else {
                    try FileManager.default.createDirectory(
                        at: url, withIntermediateDirectories: true)
                    for dataset in fitted {
                        guard let fit = dataset.fit else { continue }
                        let fileURL = url.appendingPathComponent(
                            "fit_\(safeName(dataset.name)).csv")
                        try reportCSV(fit: fit, datasetName: dataset.name).write(
                            to: fileURL, atomically: true, encoding: .utf8)
                    }
                }
                status = "CSV export complete."
            } catch {
                status = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    private func fitRangeData(for dataset: Dataset?) -> [DataPoint]? {
        guard let dataset else { return nil }
        guard let range = rangeFromFields() else { return dataset.data }
        let selected = dataset.data.filter { $0.x >= range.lowerBound && $0.x <= range.upperBound }
        return selected.isEmpty ? dataset.data : selected
    }

    private func rangeFromFields() -> ClosedRange<Double>? {
        guard let min = Double(rangeMin), let max = Double(rangeMax), min < max else { return nil }
        return min...max
    }

    private func readTextFile(_ url: URL) -> String? {
        let encodings: [String.Encoding] = [
            .utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252, .isoLatin1,
        ]
        for encoding in encodings {
            if let text = try? String(contentsOf: url, encoding: encoding) {
                return normalizedLineEndings(text)
            }
        }
        return nil
    }

    private func fitModel(data: [DataPoint]) -> FitResult {
        let initial = initialModel(data: data)
        let flattened = flatten(model: initial)
        var current = flattened.vector
        var bestModel = apply(vector: current, meta: flattened.meta, to: initial)
        var best = sse(data: data, model: bestModel)
        var steps = flattened.meta.map { step(for: $0, model: initial) }

        for _ in 0..<180 {
            var improved = false
            for index in current.indices {
                let original = current[index]
                var localValue = current[index]
                var localScore = best
                current[index] = original + steps[index]
                var model = apply(vector: current, meta: flattened.meta, to: initial)
                var score = sse(data: data, model: model)
                if score < localScore {
                    localScore = score
                    localValue = current[index]
                }
                current[index] = original - steps[index]
                model = apply(vector: current, meta: flattened.meta, to: initial)
                score = sse(data: data, model: model)
                if score < localScore {
                    localScore = score
                    localValue = current[index]
                }
                current[index] = original
                if localScore < best {
                    current[index] = localValue
                    best = localScore
                    bestModel = apply(vector: current, meta: flattened.meta, to: initial)
                    improved = true
                }
            }
            if !improved {
                var maxStep = 0.0
                for index in steps.indices {
                    steps[index] *= 0.62
                    maxStep = max(maxStep, abs(steps[index]))
                }
                if maxStep < 1e-8 { break }
            }
        }
        return buildFit(data: data, model: bestModel)
    }

    private func fitGroup(inputs: [[DataPoint]]) -> [FitResult] {
        var models = inputs.map(initialModel)
        let centers = models[0].peaks.map(\.center)
        for modelIndex in models.indices {
            for peakIndex in models[modelIndex].peaks.indices {
                models[modelIndex].peaks[peakIndex].center = centers[peakIndex]
            }
            models[modelIndex].groupFit = true
        }
        let flattened = flattenGroup(models: models)
        var current = flattened.vector
        var bestModels = applyGroup(vector: current, meta: flattened.meta, to: models)
        var best = groupSSE(inputs: inputs, models: bestModels)
        var steps = flattened.meta.map { groupStep(for: $0, models: models) }

        for _ in 0..<180 {
            var improved = false
            for index in current.indices {
                let original = current[index]
                var localValue = current[index]
                var localScore = best
                current[index] = original + steps[index]
                var nextModels = applyGroup(vector: current, meta: flattened.meta, to: models)
                var score = groupSSE(inputs: inputs, models: nextModels)
                if score < localScore {
                    localScore = score
                    localValue = current[index]
                }
                current[index] = original - steps[index]
                nextModels = applyGroup(vector: current, meta: flattened.meta, to: models)
                score = groupSSE(inputs: inputs, models: nextModels)
                if score < localScore {
                    localScore = score
                    localValue = current[index]
                }
                current[index] = original
                if localScore < best {
                    current[index] = localValue
                    best = localScore
                    bestModels = applyGroup(vector: current, meta: flattened.meta, to: models)
                    improved = true
                }
            }
            if !improved {
                var maxStep = 0.0
                for index in steps.indices {
                    steps[index] *= 0.62
                    maxStep = max(maxStep, abs(steps[index]))
                }
                if maxStep < 1e-8 { break }
            }
        }
        return inputs.indices.map { buildFit(data: inputs[$0], model: bestModels[$0]) }
    }

    private func initialModel(data: [DataPoint]) -> FitModel {
        let seeds = estimateInitialPeaks(data: data, count: peakCount)
        let yValues = data.map(\.y)
        let yMin = yValues.min() ?? 0
        let yMax = yValues.max() ?? 1
        let span = (data.last?.x ?? 1) - (data.first?.x ?? 0)
        return FitModel(
            shape: shape,
            baseline: baseline,
            peaks: seeds.enumerated().map { index, seed in
                let constraint = constraints[safe: index]
                let referenceCenter = constraint?.center ?? seed.center
                let tiedToShift = relativeShiftModel && (constraint?.tiedToShift ?? false)
                return Peak(
                    amplitude: max(seed.amplitude, 1e-6),
                    center: referenceCenter,
                    width: max(constraint?.width ?? seed.width, span / 200, 1e-6),
                    fixedCenter: constraint?.fixedCenter ?? false,
                    fixedWidth: constraint?.fixedWidth ?? false,
                    tiedToShift: tiedToShift,
                    referenceCenter: referenceCenter)
            },
            c0: baseline == .none ? 0 : yMin,
            c1: baseline == .linear
                ? ((yValues.last ?? 0) - (yValues.first ?? 0)) / max(span, 1e-9) : 0,
            x0: data.first?.x ?? 0,
            yMin: yMin,
            yMax: yMax,
            xSpan: max(span, 1e-9),
            relativeShift: relativeShiftModel,
            globalShift: 0
        )
    }

    private func buildFit(data: [DataPoint], model: FitModel) -> FitResult {
        var rows: [FitRow] = []
        rows.reserveCapacity(data.count)
        var ySum = 0.0
        var sse = 0.0
        var maxAbsResidual = 0.0
        for point in data {
            var components: [Double] = []
            components.reserveCapacity(model.peaks.count)
            let baseline = baselineAt(x: point.x, model: model)
            var fitted = baseline
            for peak in model.peaks {
                let value = peakValue(x: point.x, peak: peak, shape: model.shape)
                components.append(value)
                fitted += value
            }
            let residual = point.y - fitted
            ySum += point.y
            sse += residual * residual
            maxAbsResidual = max(maxAbsResidual, abs(residual))
            rows.append(
                FitRow(
                    x: point.x, observed: point.y, baseline: baseline, fitted: fitted,
                    residual: residual, components: components))
        }
        let yMean = ySum / Double(max(data.count, 1))
        var total = 0.0
        for point in data {
            let centered = point.y - yMean
            total += centered * centered
        }
        let parameters = flatten(model: model).vector.count
        let dof = max(data.count - parameters, 1)
        let stats = FitStats(
            points: data.count,
            parameters: parameters,
            dof: dof,
            sse: sse,
            rmse: sqrt(sse / Double(max(data.count, 1))),
            reducedChi2: sse / Double(dof),
            r2: total > 0 ? 1 - sse / total : 1,
            maxAbsResidual: maxAbsResidual)
        return FitResult(
            model: model, rows: rows, stats: stats, range: (data.first!.x)...(data.last!.x),
            sharedCenters: model.groupFit ? model.peaks.map(\.center) : [])
    }
}

@main
struct PeakFitStudioApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1170, minHeight: 760)
        }
        .windowStyle(.titleBar)
    }
}

struct ContentView: View {
    @StateObject private var store = PeakFitStore()

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 280, idealWidth: 350, maxWidth: 560)
            VStack(spacing: 16) {
                header
                plotPanel(
                    title: "Spectrum", subtitle: "Measured signal, total fit, and peak components"
                ) {
                    SpectrumPlot(
                        dataset: store.activeDataset, fit: store.activeFit,
                        visibleRange: store.displayRange
                    )
                }
                .frame(minHeight: 500)
                plotPanel(title: "Residuals", subtitle: "Observed minus fitted intensity") {
                    ResidualPlot(fit: store.activeFit, visibleRange: store.displayRange)
                }
                .frame(height: 190)
            }
            .padding(22)
            .padding(.top, 10)
            .background(appBackground)
            .frame(minWidth: 520, idealWidth: 680, maxWidth: .infinity)
            results
                .frame(minWidth: 280, idealWidth: 360, maxWidth: 560)
        }
        .background(appBackgroundColor())
        .tint(accentBlueBright)
        .foregroundStyle(primaryText)
        .preferredColorScheme(.light)
        .onAppear {
            store.loadDebugImportIfRequested()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                brandMark
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spectrum Fit")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(primaryText)
                    Text(store.status)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(statusColor)
                        .lineLimit(2)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Import") { store.importFiles() }
                    .buttonStyle(DashboardButtonStyle())
                Button("Example Data") { store.loadExample() }
                    .buttonStyle(DashboardButtonStyle())
                Button("Fit All") { store.fitAll() }
                    .buttonStyle(DashboardButtonStyle(isPrimary: true))
                Button("Export CSV") { store.exportCSV() }
                    .buttonStyle(DashboardButtonStyle())
            }
        }
        .padding(.bottom, 2)
    }

    private var brandMark: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [accentBlue.opacity(0.85), Color.white],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 7, y: 19))
                    path.addCurve(
                        to: CGPoint(x: 25, y: 11),
                        control1: CGPoint(x: 12, y: 22), control2: CGPoint(x: 20, y: 8))
                }
                .stroke(accentBlueBright, lineWidth: 2.2)
                .frame(width: 32, height: 32)
            }
            .frame(width: 32, height: 32)
    }

    private var statusColor: Color {
        let status = store.status.lowercased()
        if status.contains("failed") || status.contains("invalid") || status.contains("load at least")
            || status.contains("run a fit") || status.contains("no two-column")
        {
            return accentRed
        }
        if status.contains("complete") || status.contains("loaded") || status.contains("imported")
            || status.contains("applied")
        {
            return accentGreen
        }
        return secondaryText
    }

    private func plotPanel<Content: View>(
        title: String, subtitle: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(primaryText)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(secondaryText)
                Spacer()
            }
            content()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .panelSurface(padding: 18)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox("Data") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(
                            "Active dataset",
                            selection: Binding(
                                get: {
                                    if let id = store.activeDatasetID,
                                        store.datasets.contains(where: { $0.id == id })
                                    {
                                        return id
                                    }
                                    return store.datasets.first?.id
                                }, set: { store.selectDataset($0) })
                        ) {
                            ForEach(store.datasets) { dataset in
                                Text("\(dataset.name) (\(dataset.data.count) pts)").tag(
                                    Optional(dataset.id))
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        datasetSummary
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GroupBox("Fit Range") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            LabeledControl("Min x") {
                                TextField("Min x", text: $store.rangeMin)
                            }
                            LabeledControl("Max x") {
                                TextField("Max x", text: $store.rangeMax)
                            }
                        }
                        HStack {
                            Button("Apply") { store.applyRange() }
                                .buttonStyle(DashboardButtonStyle(isPrimary: true))
                            Button("Use Full Range") { store.useFullRange() }
                                .buttonStyle(DashboardButtonStyle())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GroupBox("Model") {
                    VStack(alignment: .leading, spacing: 12) {
                        modelMenuRow("Peak shape") {
                            Picker("", selection: $store.shape) {
                                ForEach(PeakShape.allCases) { Text($0.rawValue).tag($0) }
                            }
                        }
                        modelMenuRow("Baseline") {
                            Picker("", selection: $store.baseline) {
                                ForEach(BaselineType.allCases) { Text($0.rawValue).tag($0) }
                            }
                        }
                        HStack(alignment: .center, spacing: 14) {
                            Stepper("Peaks: \(store.peakCount)", value: $store.peakCount, in: 1...maxPeakCount)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(secondaryText)
                                .frame(width: 148, alignment: .leading)
                            Toggle("Group fit", isOn: $store.groupFit)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(secondaryText)
                                .fixedSize()
                        }
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        Toggle("Relative shift model", isOn: $store.relativeShiftModel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(secondaryText)
                            .onChange(of: store.relativeShiftModel) { _, _ in store.clearFits() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GroupBox("Peak Constraints") {
                    VStack(alignment: .leading, spacing: 12) {
                        Button("Seed from Data") { store.seedConstraints() }
                            .buttonStyle(DashboardButtonStyle())
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                            GridRow {
                                tableHeader("#")
                                tableHeader("Center")
                                tableHeader("Fix")
                                tableHeader("Tie Δ")
                                tableHeader("Width")
                                tableHeader("Fix")
                            }
                            ForEach(store.constraints.indices, id: \.self) { index in
                                GridRow {
                                    Text("P\(index + 1)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(accentBlueBright)
                                    TextField(
                                        "Center", value: $store.constraints[index].center,
                                        format: .number
                                    )
                                    .frame(width: 74)
                                    Toggle("", isOn: $store.constraints[index].fixedCenter)
                                        .labelsHidden()
                                    Toggle("", isOn: $store.constraints[index].tiedToShift)
                                        .labelsHidden()
                                        .disabled(!store.relativeShiftModel)
                                    TextField(
                                        "Width", value: $store.constraints[index].width,
                                        format: .number
                                    )
                                    .frame(width: 66)
                                    Toggle("", isOn: $store.constraints[index].fixedWidth)
                                        .labelsHidden()
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
        .background(sidebarBackgroundColor())
        .groupBoxStyle(PanelGroupBoxStyle())
        .textFieldStyle(DashboardTextFieldStyle())
    }

    private var datasetSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let dataset = store.activeDataset {
                summaryRow("Active", dataset.name)
                summaryRow("Points", "\(dataset.data.count)")
                if let first = dataset.data.first, let last = dataset.data.last {
                    summaryRow(
                        "Range", "\(format(first.x, digits: 4)) - \(format(last.x, digits: 4))")
                }
                summaryRow(
                    "Loaded", "\(store.datasets.count) dataset\(store.datasets.count == 1 ? "" : "s")")
            } else {
                EmptyStateText(
                    title: "No data loaded",
                    detail: "Import a CSV or load example data to start fitting.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(panelBackgroundRaised.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }

    private func summaryRow(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(secondaryText)
                .frame(width: 58, alignment: .leading)
            Text(value)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func modelMenuRow<Menu: View>(_ title: String, @ViewBuilder menu: () -> Menu)
        -> some View
    {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .frame(width: 86, alignment: .leading)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(secondaryText)
            menu()
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 150, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Fit Statistics")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(primaryText)
                    if let fit = store.activeFit {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                            stat("Points", "\(fit.stats.points)")
                            stat("R2", format(fit.stats.r2, digits: 6))
                            stat("RMSE", format(fit.stats.rmse, digits: 6))
                            stat("Reduced chi2", format(fit.stats.reducedChi2, digits: 6))
                            stat("Group fit", fit.model.groupFit ? "Enabled" : "Off")
                            stat("Baseline", baselineSummary(fit.model))
                            if modelUsesRelativeShift(fit.model) {
                                stat("Global shift", format(fit.model.globalShift, digits: 6))
                            }
                        }
                    } else {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                            stat("Status", "Ready")
                            stat("Dataset", store.activeDataset?.name ?? "-")
                            stat("Loaded datasets", "\(store.datasets.count)")
                            stat("Peaks selected", "\(store.peakCount)")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelSurface(padding: 18)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Best-Fit Peaks")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(primaryText)
                    if let fit = store.activeFit {
                        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                            GridRow {
                                tableHeader("#")
                                tableHeader("Center")
                                tableHeader("Width")
                                tableHeader("Amp.")
                                tableHeader("Frac. Area")
                            }
                            ForEach(Array(fit.model.peaks.enumerated()), id: \.offset) {
                                index, peak in
                                GridRow {
                                    Text("P\(index + 1)")
                                    Text(format(peak.center, digits: 4))
                                    Text(format(peak.width, digits: 4))
                                    Text(format(peak.amplitude, digits: 4))
                                    Text(format(fractionalArea(peak: peak, fit: fit), digits: 6))
                                }
                                .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    } else {
                        EmptyStateText(
                            title: "No fit yet",
                            detail: "Best-fit peak values will appear after a successful fit.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelSurface(padding: 18)

                AreaRatioComparison(datasets: store.datasets)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelSurface(padding: 18)
            }
            .padding(18)
        }
        .background(sidebarBackgroundColor())
    }

    private func stat(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(secondaryText)
            Text(value)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(primaryText)
        }
    }

    private func tableHeader(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(secondaryText)
    }
}

struct PanelGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            configuration.label
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(primaryText)
            configuration.content
        }
        .panelSurface(padding: 18)
    }
}

struct PanelSurface: ViewModifier {
    var padding: Double = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(panelColor())
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.025), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func panelSurface(padding: Double = 18) -> some View {
        modifier(PanelSurface(padding: padding))
    }
}

struct DashboardButtonStyle: ButtonStyle {
    var isPrimary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(primaryText)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isPrimary
                            ? (configuration.isPressed ? accentBlue.opacity(0.68) : accentBlue)
                            : (configuration.isPressed ? panelBackgroundRaised : appChrome)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isPrimary ? accentBlueBright.opacity(0.16) : borderColor, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct DashboardTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primaryText)
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
    }
}

struct LabeledControl<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(secondaryText)
            content
        }
    }
}

struct EmptyStateText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(primaryText)
            Text(detail)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }
}

func appBackgroundColor() -> Color {
    appBackground
}

func sidebarBackgroundColor() -> Color {
    appChrome
}

func panelColor() -> Color {
    panelBackground
}

struct SpectrumPlot: View {
    var dataset: Dataset?
    var fit: FitResult?
    var visibleRange: ClosedRange<Double>?

    var body: some View {
        Canvas { context, size in
            guard let data = dataset?.data, data.count > 1 else { return }
            let fitRows = fit?.rows ?? []
            let xMin = visibleRange?.lowerBound ?? fit?.range.lowerBound ?? data.first!.x
            let xMax = visibleRange?.upperBound ?? fit?.range.upperBound ?? data.last!.x
            let plottedData = data.filter { $0.x >= xMin && $0.x <= xMax }
            let plottedFitRows = fitRows.filter { $0.x >= xMin && $0.x <= xMax }
            var yValues = plottedData.map(\.y)
            yValues.append(contentsOf: plottedFitRows.map(\.fitted))
            yValues.append(contentsOf: plottedFitRows.map(\.baseline))
            for componentIndex in componentIndices(rows: plottedFitRows) {
                yValues.append(
                    contentsOf: plottedFitRows.compactMap { $0.components[safe: componentIndex] })
            }
            if yValues.isEmpty {
                yValues = data.map(\.y)
            }
            let yMin = yValues.min() ?? 0
            let yMax = yValues.max() ?? 1
            let bounds = PlotBounds(xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax, size: size)
            drawAxes(context: &context, bounds: bounds, xLabel: "x", yLabel: "Intensity")
            drawLine(
                context: &context, bounds: bounds, points: plottedData.map { ($0.x, $0.y) },
                color: dataCurveColor(), width: 1.15)
            if !plottedFitRows.isEmpty {
                drawLine(
                    context: &context, bounds: bounds,
                    points: plottedFitRows.map { ($0.x, $0.baseline) },
                    color: baselineCurveColor(), width: 1.8)
                for componentIndex in componentIndices(rows: plottedFitRows) {
                    let points = plottedFitRows.compactMap { row -> (Double, Double)? in
                        guard let value = row.components[safe: componentIndex] else { return nil }
                        return (row.x, value)
                    }
                    drawLine(
                        context: &context, bounds: bounds, points: points,
                        color: peakColor(componentIndex).opacity(0.76), width: 1.25)
                }
                drawLine(
                    context: &context, bounds: bounds,
                    points: plottedFitRows.map { ($0.x, $0.fitted) }, color: fitCurveColor(),
                    width: 2.5)
                drawLegend(
                    context: &context, bounds: bounds,
                    peakCount: componentIndices(rows: plottedFitRows).count)
            }
        }
        .background(plotBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }
}

struct ResidualPlot: View {
    var fit: FitResult?
    var visibleRange: ClosedRange<Double>?

    var body: some View {
        Canvas { context, size in
            guard let fit, fit.rows.count > 1 else { return }
            let xMin = visibleRange?.lowerBound ?? fit.range.lowerBound
            let xMax = visibleRange?.upperBound ?? fit.range.upperBound
            let rows = fit.rows.filter { $0.x >= xMin && $0.x <= xMax }
            let residuals = rows.isEmpty ? fit.rows.map(\.residual) : rows.map(\.residual)
            let maxAbs = max(residuals.map(abs).max() ?? 1, 1)
            let bounds = PlotBounds(
                xMin: xMin, xMax: xMax, yMin: -maxAbs * 1.2, yMax: maxAbs * 1.2, size: size)
            drawAxes(context: &context, bounds: bounds, xLabel: "x", yLabel: "Residual")
            drawLine(
                context: &context, bounds: bounds, points: rows.map { ($0.x, $0.residual) },
                color: accentRed, width: 1.3)
        }
        .background(plotBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }
}

struct ReportPreview: View {
    var fit: FitResult?

    var body: some View {
        ScrollView {
            if let fit {
                Text(
                    reportCSV(fit: fit, datasetName: "Active dataset").split(separator: "\n")
                        .prefix(26).joined(separator: "\n")
                )
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            } else {
                EmptyStateText(
                    title: "No fit results yet",
                    detail:
                        "Run Fit All to populate statistics, best-fit peak values, and fitted rows."
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }
}

struct AreaRatioComparison: View {
    var datasets: [Dataset]

    private var fittedDatasets: [Dataset] {
        datasets.filter { $0.fit != nil }
    }

    private var peakColumns: Int {
        fittedDatasets.compactMap { $0.fit?.model.peaks.count }.max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Area Ratio Comparison")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(primaryText)
            if fittedDatasets.isEmpty {
                EmptyStateText(
                    title: "No fitted datasets",
                    detail: "Area ratios appear after at least one dataset has been fitted.")
            } else {
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            tableHeader("Dataset")
                                .frame(width: 92, alignment: .leading)
                            ForEach(0..<peakColumns, id: \.self) { index in
                                tableHeader("P\(index + 1)")
                                    .frame(width: 56, alignment: .trailing)
                            }
                        }
                        ForEach(fittedDatasets) { dataset in
                            if let fit = dataset.fit {
                                GridRow {
                                    Text(dataset.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .foregroundStyle(primaryText)
                                        .frame(width: 92, alignment: .leading)
                                    ForEach(0..<peakColumns, id: \.self) { index in
                                        if let peak = fit.model.peaks[safe: index] {
                                            Text(
                                                format(
                                                    fractionalArea(peak: peak, fit: fit), digits: 6)
                                            )
                                            .frame(width: 56, alignment: .trailing)
                                            .foregroundStyle(primaryText)
                                        } else {
                                            Text("-")
                                                .foregroundStyle(secondaryText)
                                                .frame(width: 56, alignment: .trailing)
                                        }
                                    }
                                }
                                .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    }
                }
            }
        }
    }

    private func tableHeader(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(secondaryText)
    }
}

struct PlotBounds {
    let xMin: Double
    let xMax: Double
    let yMin: Double
    let yMax: Double
    let size: CGSize

    var left: Double { 68 }
    var right: Double { max(Double(size.width) - 18, left + 1) }
    var top: Double { 24 }
    var bottom: Double { max(Double(size.height) - 46, top + 1) }

    func x(_ value: Double) -> Double {
        left + ((value - xMin) / max(xMax - xMin, 1e-9)) * (right - left)
    }

    func y(_ value: Double) -> Double {
        bottom - ((value - yMin) / max(yMax - yMin, 1e-9)) * (bottom - top)
    }
}

func drawAxes(context: inout GraphicsContext, bounds: PlotBounds, xLabel: String, yLabel: String) {
    let xTicks = tickValues(min: bounds.xMin, max: bounds.xMax, count: 6)
    let yTicks = tickValues(min: bounds.yMin, max: bounds.yMax, count: 5)
    var gridPath = Path()
    var axisPath = Path()

    axisPath.move(to: CGPoint(x: bounds.left, y: bounds.top))
    axisPath.addLine(to: CGPoint(x: bounds.left, y: bounds.bottom))
    axisPath.addLine(to: CGPoint(x: bounds.right, y: bounds.bottom))

    for value in xTicks {
        let x = bounds.x(value)
        gridPath.move(to: CGPoint(x: x, y: bounds.top))
        gridPath.addLine(to: CGPoint(x: x, y: bounds.bottom))
        axisPath.move(to: CGPoint(x: x, y: bounds.bottom))
        axisPath.addLine(to: CGPoint(x: x, y: bounds.bottom + 4))
        context.draw(
            axisText(formatAxisTick(value)), at: CGPoint(x: x, y: bounds.bottom + 16), anchor: .top)
    }
    for value in yTicks {
        let y = bounds.y(value)
        gridPath.move(to: CGPoint(x: bounds.left, y: y))
        gridPath.addLine(to: CGPoint(x: bounds.right, y: y))
        axisPath.move(to: CGPoint(x: bounds.left - 4, y: y))
        axisPath.addLine(to: CGPoint(x: bounds.left, y: y))
        context.draw(
            axisText(formatAxisTick(value)), at: CGPoint(x: bounds.left - 8, y: y),
            anchor: .trailing)
    }
    context.stroke(gridPath, with: .color(borderColor.opacity(0.78)), lineWidth: 1)
    context.stroke(axisPath, with: .color(Color(red: 0.785, green: 0.805, blue: 0.835)), lineWidth: 1)
    context.draw(
        axisText(xLabel),
        at: CGPoint(x: (bounds.left + bounds.right) / 2, y: Double(bounds.size.height) - 8),
        anchor: .bottom)
    context.draw(axisText(yLabel), at: CGPoint(x: bounds.left, y: 6), anchor: .topLeading)
}

func drawLegend(context: inout GraphicsContext, bounds: PlotBounds, peakCount: Int) {
    let entries: [(String, Color)] =
        [("Data", dataCurveColor()), ("Fit", fitCurveColor()), ("Baseline", baselineCurveColor())]
        + (0..<peakCount).map { ("P\($0 + 1)", peakColor($0).opacity(0.76)) }
    let rowHeight = 16.0
    let width = 86.0
    let height = Double(entries.count) * rowHeight + 10
    let x = bounds.right - width - 8
    let y = bounds.top + 8
    let background = Path(
        roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 6)
    context.fill(background, with: .color(Color.white.opacity(0.94)))
    context.stroke(background, with: .color(borderColor), lineWidth: 1)

    for (index, entry) in entries.enumerated() {
        let rowY = y + 8 + Double(index) * rowHeight
        var swatch = Path()
        swatch.move(to: CGPoint(x: x + 9, y: rowY + 6))
        swatch.addLine(to: CGPoint(x: x + 28, y: rowY + 6))
        context.stroke(swatch, with: .color(entry.1), lineWidth: entry.0 == "Fit" ? 3.0 : 1.5)
        context.draw(axisText(entry.0), at: CGPoint(x: x + 34, y: rowY + 6), anchor: .leading)
    }
}

func componentIndices(rows: [FitRow]) -> [Int] {
    guard let count = rows.map(\.components.count).max(), count > 0 else { return [] }
    return Array(0..<count)
}

func peakColor(_ index: Int) -> Color {
    let colors: [Color] = [
        accentAmber, Color(red: 0.555, green: 0.605, blue: 0.925), accentBlueBright,
        accentRed, accentGreen, Color(red: 0.335, green: 0.685, blue: 0.790),
    ]
    return colors[index % colors.count]
}

func dataCurveColor() -> Color {
    Color(red: 0.065, green: 0.070, blue: 0.085)
}

func fitCurveColor() -> Color {
    accentBlueBright
}

func baselineCurveColor() -> Color {
    Color(red: 0.260, green: 0.610, blue: 0.435)
}

func tickValues(min: Double, max: Double, count: Int) -> [Double] {
    guard count > 1, min.isFinite, max.isFinite, min != max else { return [min] }
    return (0..<count).map { min + (max - min) * Double($0) / Double(count - 1) }
}

func axisText(_ value: String) -> Text {
    Text(value).font(.system(size: 10, weight: .medium)).foregroundStyle(secondaryText)
}

func formatAxisTick(_ value: Double) -> String {
    format(value, digits: abs(value) >= 1000 || (abs(value) > 0 && abs(value) < 0.01) ? 3 : 4)
}

func drawGrid(context: inout GraphicsContext, bounds: PlotBounds) {
    var path = Path()
    for i in 0...5 {
        let x = bounds.x(bounds.xMin + (bounds.xMax - bounds.xMin) * Double(i) / 5)
        path.move(to: CGPoint(x: x, y: bounds.top))
        path.addLine(to: CGPoint(x: x, y: bounds.bottom))
    }
    for i in 0...4 {
        let y = bounds.y(bounds.yMin + (bounds.yMax - bounds.yMin) * Double(i) / 4)
        path.move(to: CGPoint(x: bounds.left, y: y))
        path.addLine(to: CGPoint(x: bounds.right, y: y))
    }
    context.stroke(path, with: .color(.gray.opacity(0.25)), lineWidth: 1)
}

func drawLine(
    context: inout GraphicsContext, bounds: PlotBounds, points: [(Double, Double)], color: Color,
    width: Double
) {
    guard points.count > 1 else { return }
    var path = Path()
    path.move(to: CGPoint(x: bounds.x(points[0].0), y: bounds.y(points[0].1)))
    for point in points.dropFirst() {
        path.addLine(to: CGPoint(x: bounds.x(point.0), y: bounds.y(point.1)))
    }
    context.stroke(path, with: .color(color), lineWidth: width)
}

struct FlatMeta {
    let type: String
    let dataset: Int
    let peak: Int
    let key: String
    let xSpan: Double
}

func flatten(model: FitModel) -> (vector: [Double], meta: [FlatMeta]) {
    var vector: [Double] = []
    var meta: [FlatMeta] = []
    if model.baseline != .none {
        vector.append(model.c0)
        meta.append(FlatMeta(type: "baseline", dataset: 0, peak: -1, key: "c0", xSpan: model.xSpan))
    }
    if model.baseline == .linear {
        vector.append(model.c1)
        meta.append(FlatMeta(type: "baseline", dataset: 0, peak: -1, key: "c1", xSpan: model.xSpan))
    }
    if modelUsesRelativeShift(model) {
        vector.append(model.globalShift)
        meta.append(
            FlatMeta(type: "relativeShift", dataset: 0, peak: -1, key: "shift", xSpan: model.xSpan)
        )
    }
    for (index, peak) in model.peaks.enumerated() {
        vector.append(peak.amplitude)
        meta.append(
            FlatMeta(type: "peak", dataset: 0, peak: index, key: "amplitude", xSpan: model.xSpan))
        if !peak.fixedCenter && !peak.tiedToShift {
            vector.append(peak.center)
            meta.append(
                FlatMeta(type: "peak", dataset: 0, peak: index, key: "center", xSpan: model.xSpan))
        }
        if !peak.fixedWidth {
            vector.append(peak.width)
            meta.append(
                FlatMeta(type: "peak", dataset: 0, peak: index, key: "width", xSpan: model.xSpan))
        }
    }
    return (vector, meta)
}

func apply(vector: [Double], meta: [FlatMeta], to model: FitModel) -> FitModel {
    var next = model
    for (index, item) in meta.enumerated() {
        let value = vector[index]
        if item.type == "baseline", item.key == "c0" { next.c0 = value }
        if item.type == "baseline", item.key == "c1" { next.c1 = value }
        if item.type == "relativeShift", item.key == "shift" { next.globalShift = value }
        if item.type == "peak", item.key == "amplitude" {
            next.peaks[item.peak].amplitude = max(value, 0)
        }
        if item.type == "peak", item.key == "center" { next.peaks[item.peak].center = value }
        if item.type == "peak", item.key == "width" {
            next.peaks[item.peak].width = max(value, next.xSpan / 10000)
        }
    }
    applyRelativeShift(to: &next)
    next.peaks.sort { $0.center < $1.center }
    return next
}

func flattenGroup(models: [FitModel]) -> (vector: [Double], meta: [FlatMeta]) {
    var vector: [Double] = []
    var meta: [FlatMeta] = []
    if modelUsesRelativeShift(models[0]) {
        vector.append(models[0].globalShift)
        meta.append(
            FlatMeta(
                type: "relativeShift", dataset: -1, peak: -1, key: "shift",
                xSpan: models[0].xSpan))
    }
    for (index, peak) in models[0].peaks.enumerated() where !peak.fixedCenter && !peak.tiedToShift {
        vector.append(peak.center)
        meta.append(
            FlatMeta(
                type: "sharedCenter", dataset: -1, peak: index, key: "center",
                xSpan: models[0].xSpan))
    }
    for (datasetIndex, model) in models.enumerated() {
        let flattened = flatten(model: model)
        for itemIndex in flattened.vector.indices {
            let item = flattened.meta[itemIndex]
            if item.key == "center" || item.type == "relativeShift" { continue }
            vector.append(flattened.vector[itemIndex])
            meta.append(
                FlatMeta(
                    type: item.type, dataset: datasetIndex, peak: item.peak, key: item.key,
                    xSpan: item.xSpan))
        }
    }
    return (vector, meta)
}

func applyGroup(vector: [Double], meta: [FlatMeta], to models: [FitModel]) -> [FitModel] {
    var next = models
    var centers = next[0].peaks.map(\.center)
    for (index, item) in meta.enumerated() {
        let value = vector[index]
        if item.type == "sharedCenter" {
            centers[item.peak] = value
        } else if item.type == "relativeShift" {
            for index in next.indices {
                next[index].globalShift = value
            }
        } else if item.type == "baseline", item.key == "c0" {
            next[item.dataset].c0 = value
        } else if item.type == "baseline", item.key == "c1" {
            next[item.dataset].c1 = value
        } else if item.type == "peak", item.key == "amplitude" {
            next[item.dataset].peaks[item.peak].amplitude = max(value, 0)
        } else if item.type == "peak", item.key == "width" {
            next[item.dataset].peaks[item.peak].width = max(value, next[item.dataset].xSpan / 10000)
        }
    }
    for index in next.indices {
        for peakIndex in next[index].peaks.indices {
            if !next[index].peaks[peakIndex].tiedToShift {
                next[index].peaks[peakIndex].center = centers[peakIndex]
            }
        }
        applyRelativeShift(to: &next[index])
        next[index].groupFit = true
    }
    return next
}

func step(for item: FlatMeta, model: FitModel) -> Double {
    if item.key == "center" || item.key == "shift" { return model.xSpan / 18 }
    if item.key == "width" { return model.xSpan / 20 }
    if item.key == "c1" { return max((model.yMax - model.yMin) / model.xSpan / 3, 0.01) }
    return max((model.yMax - model.yMin) / 3, 1)
}

func groupStep(for item: FlatMeta, models: [FitModel]) -> Double {
    let model = item.dataset >= 0 ? models[item.dataset] : models[0]
    return step(for: item, model: model)
}

func sse(data: [DataPoint], model: FitModel) -> Double {
    var sum = 0.0
    for point in data {
        var fitted = baselineAt(x: point.x, model: model)
        for peak in model.peaks {
            fitted += peakValue(x: point.x, peak: peak, shape: model.shape)
        }
        let residual = point.y - fitted
        sum += residual * residual
    }
    return sum
}

func groupSSE(inputs: [[DataPoint]], models: [FitModel]) -> Double {
    var sum = 0.0
    for index in inputs.indices {
        sum += sse(data: inputs[index], model: models[index])
    }
    return sum
}

func modelUsesRelativeShift(_ model: FitModel) -> Bool {
    model.relativeShift && model.peaks.contains { $0.tiedToShift }
}

func applyRelativeShift(to model: inout FitModel) {
    guard modelUsesRelativeShift(model) else { return }
    for index in model.peaks.indices where model.peaks[index].tiedToShift {
        model.peaks[index].center = model.peaks[index].referenceCenter + model.globalShift
    }
}

func baselineSummary(_ model: FitModel) -> String {
    switch model.baseline {
    case .none:
        return "None"
    case .constant:
        return "c0 \(format(model.c0, digits: 5))"
    case .linear:
        return "c0 \(format(model.c0, digits: 5)), c1 \(format(model.c1, digits: 5))"
    }
}

func estimateInitialPeaks(data: [DataPoint], count: Int) -> [Peak] {
    guard let first = data.first, let last = data.last else { return [] }
    let yMin = data.map(\.y).min() ?? 0
    let yMax = data.map(\.y).max() ?? 1
    let span = max(last.x - first.x, 1e-9)
    var candidates: [DataPoint] = []
    if data.count > 2 {
        for index in 1..<(data.count - 1)
        where data[index].y >= data[index - 1].y && data[index].y >= data[index + 1].y {
            candidates.append(data[index])
        }
    }
    candidates.sort { $0.y > $1.y }
    var peaks: [Peak] = []
    let minGap = span / Double(count * 3 + 1)
    for candidate in candidates where peaks.allSatisfy({ abs($0.center - candidate.x) > minGap }) {
        peaks.append(
            Peak(
                amplitude: max(candidate.y - yMin, (yMax - yMin) / 4), center: candidate.x,
                width: span / Double(count * 8 + 4), fixedCenter: false, fixedWidth: false))
        if peaks.count == count { break }
    }
    while peaks.count < count {
        let fraction = Double(peaks.count + 1) / Double(count + 1)
        peaks.append(
            Peak(
                amplitude: max((yMax - yMin) / 2, 1), center: first.x + span * fraction,
                width: span / Double(count * 8 + 4), fixedCenter: false, fixedWidth: false))
    }
    return peaks.sorted { $0.center < $1.center }
}

func peakValue(x: Double, peak: Peak, shape: PeakShape) -> Double {
    let z = (x - peak.center) / max(peak.width, 1e-9)
    switch shape {
    case .lorentzian:
        return peak.amplitude / (1 + z * z)
    case .pseudoVoigt:
        return peak.amplitude * (0.5 * exp(-0.5 * z * z) + 0.5 / (1 + z * z))
    case .gaussian:
        return peak.amplitude * exp(-0.5 * z * z)
    }
}

func baselineAt(x: Double, model: FitModel) -> Double {
    switch model.baseline {
    case .constant: return model.c0
    case .linear: return model.c0 + model.c1 * (x - model.x0)
    case .none: return 0
    }
}

func peakArea(peak: Peak, shape: PeakShape) -> Double {
    switch shape {
    case .lorentzian:
        return .pi * peak.amplitude * peak.width
    case .pseudoVoigt:
        return 0.5 * peak.amplitude * peak.width * sqrt(2 * .pi) + 0.5 * .pi * peak.amplitude
            * peak.width
    case .gaussian:
        return peak.amplitude * peak.width * sqrt(2 * .pi)
    }
}

func fractionalArea(peak: Peak, fit: FitResult) -> Double {
    let total = fit.model.peaks.map { peakArea(peak: $0, shape: fit.model.shape) }.reduce(0, +)
    return abs(total) < 1e-12 ? 0 : peakArea(peak: peak, shape: fit.model.shape) / total
}

func parseDatasets(_ text: String) -> [Dataset] {
    var datasets: [Dataset] = []
    var name = ""
    var lines: [String] = []
    func flush() {
        let data = parseData(lines.joined(separator: "\n"))
        if !data.isEmpty {
            datasets.append(
                Dataset(
                    name: name.isEmpty ? "Dataset \(datasets.count + 1)" : name, data: data,
                    fit: nil))
        }
        name = ""
        lines = []
    }
    for line in text.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            flush()
        } else if trimmed.hasPrefix("#") {
            flush()
            name = String(trimmed.drop { $0 == "#" || $0 == " " })
        } else {
            lines.append(line)
        }
    }
    flush()
    return datasets
}

func parseData(_ text: String) -> [DataPoint] {
    text.components(separatedBy: .newlines).compactMap { line in
        let normalized =
            line
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ";", with: " ")
        let parts = normalized.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        return parts.count >= 2 ? DataPoint(x: parts[0], y: parts[1]) : nil
    }.sorted { $0.x < $1.x }
}

func normalizedLineEndings(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
}

let importableTextTypes: [UTType] = [
    .plainText,
    .text,
    .commaSeparatedText,
    UTType(filenameExtension: "txt"),
    UTType(filenameExtension: "dat"),
    UTType(filenameExtension: "csv"),
].compactMap { $0 }

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

func exampleDataset(name: String, shift: Double, scale: Double, offset: Double) -> String {
    var rows = ["# \(name)"]
    for i in 0...360 {
        let x = 20 + Double(i) / 360 * 80
        let baseline = 18 + offset + 0.08 * (x - 60)
        let y =
            baseline
            + 145 * scale * exp(-0.5 * pow((x - 48.2 - shift) / 2.6, 2))
            + 88 * scale * exp(-0.5 * pow((x - 62.7 - shift * 0.6) / 4.1, 2))
            + 44 * scale / (1 + pow((x - 78.5 + shift * 0.4) / 2.2, 2))
            + 3.5 * sin(x * 0.9) + 2.2 * sin(x * 2.7)
        rows.append("\(format(x, digits: 5)), \(format(y, digits: 5))")
    }
    return rows.joined(separator: "\n")
}

func reportCSV(fit: FitResult, datasetName: String) -> String {
    var rows: [String] = [
        "# dataset: \(datasetName)",
        "# fitting_model.peak_shape: \(fit.model.shape.rawValue)",
        "# fitting_model.baseline: \(fit.model.baseline.rawValue)",
        "# fitting_model.group_fit: \(fit.model.groupFit)",
        "# fitting_model.relative_shift: \(modelUsesRelativeShift(fit.model))",
        "# fitting_model.global_shift: \(format(fit.model.globalShift, digits: 10))",
        "# fitting_model.range_min: \(format(fit.range.lowerBound, digits: 10))",
        "# fitting_model.range_max: \(format(fit.range.upperBound, digits: 10))",
        "# statistics.r2: \(format(fit.stats.r2, digits: 10))",
        "# statistics.rmse: \(format(fit.stats.rmse, digits: 10))",
        "# best_fit_baseline",
        "# baseline,type,c0,c1,x0,y_at_range_min,y_at_range_max",
        "# baseline,\(fit.model.baseline.rawValue),\(format(fit.model.c0, digits: 10)),\(format(fit.model.c1, digits: 10)),\(format(fit.model.x0, digits: 10)),\(format(baselineAt(x: fit.range.lowerBound, model: fit.model), digits: 10)),\(format(baselineAt(x: fit.range.upperBound, model: fit.model), digits: 10))",
        "# best_fit_peaks",
        "# peak,center,reference_center,width,amplitude,area,fractional_area,fixed_center,fixed_width,tied_to_shift",
    ]
    for (index, peak) in fit.model.peaks.enumerated() {
        rows.append(
            "# P\(index + 1),\(format(peak.center, digits: 10)),\(format(peak.referenceCenter, digits: 10)),\(format(peak.width, digits: 10)),\(format(peak.amplitude, digits: 10)),\(format(peakArea(peak: peak, shape: fit.model.shape), digits: 10)),\(format(fractionalArea(peak: peak, fit: fit), digits: 10)),\(peak.fixedCenter),\(peak.fixedWidth),\(peak.tiedToShift)"
        )
    }
    var headers = ["x", "y_observed", "y_baseline", "y_fit", "residual"]
    headers.append(contentsOf: fit.model.peaks.indices.map { "component_P\($0 + 1)" })
    rows.append("")
    rows.append(headers.joined(separator: ","))
    for row in fit.rows {
        var values = [row.x, row.observed, row.baseline, row.fitted, row.residual].map {
            format($0, digits: 10)
        }
        values.append(contentsOf: row.components.map { format($0, digits: 10) })
        rows.append(values.joined(separator: ","))
    }
    return rows.joined(separator: "\n")
}

func safeName(_ value: String) -> String {
    let base = value.replacingOccurrences(of: "\\.[^.]+$", with: "", options: .regularExpression)
    let safe = base.lowercased().replacingOccurrences(
        of: "[^a-z0-9]+", with: "_", options: .regularExpression
    ).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    return safe.isEmpty ? "dataset" : safe
}

func format(_ value: Double, digits: Int) -> String {
    if !value.isFinite { return "" }
    if abs(value) >= 10000 || (abs(value) > 0 && abs(value) < 0.001) {
        return String(format: "%.\(min(digits, 6))e", value)
    }
    return String(format: "%.\(digits)f", value).replacingOccurrences(
        of: "0+$", with: "", options: .regularExpression
    ).replacingOccurrences(of: "\\.$", with: "", options: .regularExpression)
}
