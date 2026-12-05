import SwiftUI
import MigratorCore

struct InspectorView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if let r = model.selectedItem {
                ScrollView { content(r).padding(20).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                Text(model.selection.count > 1 ? "\(model.selection.count) items selected" : "Select an item to see details")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.background)
    }

    @ViewBuilder
    private func content(_ r: ResolvedItem) -> some View {
        let item = r.item
        let cask = model.caskInfo(for: r)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(.title2.weight(.semibold)).textSelection(.enabled)
                if let summary = r.summary {
                    Text(summary).foregroundStyle(.secondary).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                field("Kind", item.kind.rawValue)
                field("Identifier", item.identifier)
                if let h = item.host { field("Host", h) }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Found on").font(.headline)
                ForEach(Array(item.sightings.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.machine).fontWeight(.medium)
                        Text([s.version.map { "Version \($0)" }, s.detail].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if let cask = cask {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Homebrew cask").font(.headline)
                    Text("\(cask.name) (\(cask.token)) · \(cask.version)").textSelection(.enabled)
                    if let d = cask.desc, !d.isEmpty { Text(d).foregroundStyle(.secondary) }
                    if let hp = cask.homepage { Link(hp.absoluteString, destination: hp) }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Install").font(.headline)
                if r.methods.indices.contains(r.selectedMethod) {
                    let m = r.methods[r.selectedMethod]
                    Text(m.label).foregroundStyle(.secondary)
                    Text(m.commandPreview(brewPath: model.snapshot?.brewPath))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }
            }

            HStack {
                Button("Open Web Page") { model.openWebPage(r) }
                Button("Copy Install Command") { model.copyInstallCommand(r) }
            }
            .controlSize(.regular)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            Text(value).textSelection(.enabled)
        }
        .font(.callout)
    }
}
