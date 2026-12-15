import SwiftUI

/// Writes only the selected override, preserving metadata, other models and
/// fields added by newer versions. Supports the original bare model dictionary.
struct CustomPrices {
    let url: URL
    let original: Data?

    init(url: URL = Pricing.overridesURL) throws {
        self.url = url
        do { original = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { original = nil }
    }

    enum Problem: LocalizedError {
        case invalid, changed, corrupt
        var errorDescription: String? {
            switch self {
            case .invalid: AppLanguage.current.text("Check the model ID and prices. Use nonnegative numbers.")
            case .changed: AppLanguage.current.text("Prices changed outside this editor. Reopen it and try again.")
            case .corrupt: AppLanguage.current.text("Cannot read your price file. Check the JSON before saving.")
            }
        }
    }

    func save(_ price: Price?, for name: String) throws {
        guard ModelName.clean(name) != "unknown", name != Pricing.exampleName, name != "models",
              price?.isValid != false else { throw Problem.invalid }
        var root: [String: Any] = ["models": [String: Any]()]
        if let original {
            guard let parsed = try? JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw Problem.corrupt }
            root = parsed
        }
        let wrapped = root["models"] != nil
        guard var models = wrapped ? root["models"] as? [String: Any] : root else { throw Problem.corrupt }
        if let price {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard var fields = try JSONSerialization.jsonObject(with: encoder.encode(price)) as? [String: Any] else {
                throw Problem.invalid
            }
            if price.cacheRead == nil { fields["cacheRead"] = NSNull() }
            if let existing = models[name] as? [String: Any] {
                if let bands = fields["bands"] as? [[String: Any]], let prior = existing["bands"] as? [[String: Any]],
                   bands.count == prior.count {
                    fields["bands"] = zip(prior, bands).map { old, new in
                        var row = old.merging(new) { _, value in value }
                        if new["cacheRead"] == nil { row["cacheRead"] = NSNull() }
                        return row
                    }
                }
                fields = existing.merging(fields) { _, value in value }
                if price.cacheWrite5m == nil { fields.removeValue(forKey: "cacheWrite5m") }
                if price.cacheWrite1h == nil { fields.removeValue(forKey: "cacheWrite1h") }
            }
            models[name] = fields
        } else {
            models.removeValue(forKey: name)
        }
        if wrapped { root["models"] = models } else { root = models }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        let table = try PriceTable(data: data, name: "prices.json")
        guard table.models[name] == price else { throw Problem.invalid }
        guard try CustomPrices(url: url).original == original else { throw Problem.changed }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

private struct PriceTarget: Identifiable {
    let name: String
    let price: Price?
    let custom: Bool
    var id: String { name }
}

struct PriceSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var editing: PriceTarget?

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form { sections }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .sheet(item: $editing) { target in
                PriceEditor(target: target, suggested: query).environmentObject(model)
                    .environment(\.locale, AppLanguage.current.locale)
            }
    }

    @ViewBuilder private var sections: some View {
        let info = model.priceInfo
        let matches = info.table.keys.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let missing = model.unpricedModels.filter { query.isEmpty || $0.model.localizedCaseInsensitiveContains(query) }
        Section("Prices") {
            LabeledContent("Price table") {
                Text(info.updated.map { AppLanguage.current.format("Updated on %@", $0) + (info.downloaded ? " · " + AppLanguage.current.text("Downloaded") : "") }
                     ?? AppLanguage.current.text("Missing")).foregroundStyle(.secondary)
            }
            HStack {
                TextField("Find a model", text: $search).textFieldStyle(.roundedBorder)
                Button("Add price…") {
                    editing = PriceTarget(name: "", price: nil, custom: false)
                }
            }
            Text("USD per million tokens. Custom prices apply to saved usage and future replies.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(info.problems, id: \.self) { Text($0).font(.caption).foregroundStyle(.red) }
        }
        if !missing.isEmpty {
            Section("No price") {
                ForEach(missing, id: \.model) { item in
                    LabeledContent(item.model) {
                        Text(AppLanguage.current.format("%@ tokens", Fmt.tokens(item.tokens))).foregroundStyle(.secondary)
                        Button("Add price…") { editing = PriceTarget(name: item.model, price: nil, custom: false) }
                    }
                }
            }
        }
        if !matches.isEmpty {
            ForEach([true, false], id: \.self) { custom in
                let keys = matches.filter { info.custom.contains($0) == custom }.sorted()
                if !keys.isEmpty {
                    Section(AppLanguage.current.text(custom ? "Your prices" : "Standard prices")) {
                        ForEach(keys, id: \.self) { key in
                            if let p = info.table[key] {
                                LabeledContent {
                                    Button("Edit…") { editing = PriceTarget(name: key, price: p, custom: custom) }
                                        .accessibilityLabel(Text(verbatim: AppLanguage.current.text("Edit…") + " " + key))
                                } label: {
                                    Text(verbatim: key).textSelection(.enabled)
                                    Text(AppLanguage.current.format("Input %@ · Output %@", p.input.formatted(.number.precision(.fractionLength(0...8))), p.output.formatted(.number.precision(.fractionLength(0...8)))))
                                }
                            }
                        }
                    }
                }
            }
        } else if missing.isEmpty {
            Text("No matching models.").foregroundStyle(.secondary)
        }
        Section {
            Button("Show custom JSON file…") { model.editPrices() }
        }
    }
}

struct RateFields {
    var input: String
    var output: String
    var read: String

    init(_ input: Double?, _ output: Double?, _ read: Double?) {
        self.input = Self.string(input)
        self.output = Self.string(output)
        self.read = Self.string(read)
    }

    static func string(_ value: Double?) -> String { value.map { String($0) } ?? "" }

    static func number(_ text: String) throws -> Double? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return nil }
        guard let value = Double(raw), value.isFinite, value >= 0 else { throw CustomPrices.Problem.invalid }
        return value
    }

    func amounts() throws -> (Double, Double, Double?) {
        guard let i = try Self.number(input), let o = try Self.number(output) else { throw CustomPrices.Problem.invalid }
        return (i, o, try Self.number(read))
    }
}

private struct PriceEditor: View {
    let target: PriceTarget
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var base: RateFields
    @State private var tiers: [RateFields]
    @State private var shortWrite: String
    @State private var longWrite: String
    @State private var file: CustomPrices?
    @State private var error: String?
    @State private var removing = false

    init(target: PriceTarget, suggested: String) {
        self.target = target
        let p = target.price
        _name = State(initialValue: target.name.isEmpty ? suggested : target.name)
        _base = State(initialValue: RateFields(p?.input, p?.output, p?.cacheRead))
        _tiers = State(initialValue: (p?.bands ?? []).map { RateFields($0.input, $0.output, $0.cacheRead) })
        _shortWrite = State(initialValue: RateFields.string(p?.cacheWrite5m))
        _longWrite = State(initialValue: RateFields.string(p?.cacheWrite1h))
    }

    private var key: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func rates(_ values: Binding<RateFields>) -> some View {
        Group {
            TextField("Input", text: values.input)
            TextField("Output", text: values.output)
            TextField("Cache read", text: values.read)
        }.monospacedDigit()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom price").font(.title2.bold())
            if target.name.isEmpty { TextField("Model ID", text: $name).textFieldStyle(.roundedBorder) }
            else { Text(verbatim: target.name).font(.headline).textSelection(.enabled) }
            Text("USD per million tokens. Input and output are required. Leave cache read blank if unknown, or enter 0 if free.")
                .font(.callout).foregroundStyle(.secondary)
            Form {
                Section("Base rates") { rates($base) }
                if let bands = target.price?.bands {
                    ForEach(bands.indices, id: \.self) { i in
                        Section {
                            rates($tiers[i])
                        } header: {
                            if let n = bands[i].minimumPrompt { Text(AppLanguage.current.format("From %ld prompt tokens", n)) }
                            if let date = bands[i].effectiveFrom { Text(AppLanguage.current.format("From %@", date.formatted(date: .abbreviated, time: .shortened))) }
                        }
                    }
                }
                Section("Cache writes") {
                    TextField("5 minutes", text: $shortWrite)
                    TextField("1 hour", text: $longWrite)
                    Text("Blank uses the input rate. Existing thresholds and multipliers are preserved.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if target.custom {
                    Button("Remove override…", role: .destructive) { removing = true }
                        .confirmationDialog("Remove this custom price?", isPresented: $removing) {
                            Button("Remove override", role: .destructive) { save(remove: true) }
                        } message: { Text("The standard price will apply if available.") }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(remove: false) }.keyboardShortcut(.defaultAction).disabled(file == nil || key.isEmpty)
            }
        }
        .padding(20).frame(width: 490, height: tiers.isEmpty ? 520 : 610)
        .onAppear {
            do { file = try CustomPrices() } catch { self.error = error.localizedDescription }
        }
    }

    private func save(remove: Bool) {
        guard let file else { return }
        do {
            if remove { try file.save(nil, for: key) }
            else {
                guard !target.name.isEmpty || model.prices[key] == nil else {
                    error = AppLanguage.current.text("This model already has a price. Select Edit in the list.")
                    return
                }
                var price = target.price ?? Price(input: 0, output: 0)
                (price.input, price.output, price.cacheRead) = try base.amounts()
                price.cacheWrite5m = try RateFields.number(shortWrite)
                price.cacheWrite1h = try RateFields.number(longWrite)
                for i in tiers.indices {
                    let (input, output, read) = try tiers[i].amounts()
                    price.bands?[i].input = input
                    price.bands?[i].output = output
                    price.bands?[i].cacheRead = read
                }
                try file.save(price, for: key)
            }
            model.reloadPrices()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
