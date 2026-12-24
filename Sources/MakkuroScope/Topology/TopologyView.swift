// SPDX-License-Identifier: AGPL-3.0-only
import AppKit
import SwiftUI
import Dango
import UniformTypeIdentifiers

struct TopologyView: View {
    let monitor: Monitor

    var body: some View {
        if let topology = monitor.topologyInventory {
            TopologyBrowser(monitor: monitor, topology: topology)
        } else {
            ContentUnavailableView(tr("USB topology unavailable"), systemImage: "point.3.connected.trianglepath.dotted")
        }
    }
}

private struct TopologyBrowser: View {
    let monitor: Monitor
    let topology: USBTopology
    @State private var search = ""
    @State private var portFilter = ""
    @State private var selectedID: String?
    @State private var collapsed: Set<String> = []
    @State private var zoom: Double = 1
    @State private var alias = ""
    @State private var notice: String?
    @AppStorage("topology.aliases.v1") private var aliasesJSON = "{}"

    private var aliases: [String: String] {
        guard let data = aliasesJSON.data(using: .utf8) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
    private var selected: USBTopologyNode? { topology.flattenedNodes.first { $0.id == selectedID } }
    private var ports: [USBTopologyNode] {
        topology.nodes.flatMap(\.children).filter { $0.kind == .port }
    }
    private var physicalPorts: [Int] { Array(Set(ports.compactMap(\.physicalPort))).sorted() }
    private func title(_ node: USBTopologyNode) -> String {
        aliases[node.aliasKey] ?? (node.kind == .port ? translated(node.name) : node.name)
    }
    private struct Row: Identifiable {
        let node: USBTopologyNode
        let depth: Int
        var id: String { node.id }
    }
    private var rows: [Row] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ node: USBTopologyNode) -> Bool {
            query.isEmpty || [title(node), node.name, node.registryClass, node.device?.vendorHex ?? "", node.device?.productHex ?? "", node.id]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        func includes(_ node: USBTopologyNode) -> Bool {
            matches(node) || node.children.contains(where: includes)
        }
        var result: [Row] = []
        func append(_ node: USBTopologyNode, depth: Int, inheritedMatch: Bool) {
            if portFilter.hasPrefix("physical:") {
                let number = Int(portFilter.dropFirst(9))
                guard node.allNodes.contains(where: { $0.physicalPort == number }) else { return }
            } else if !portFilter.isEmpty && node.id != portFilter && !node.id.hasPrefix(portFilter + "/") && !portFilter.hasPrefix(node.id + "/") { return }
            guard inheritedMatch || includes(node) else { return }
            result.append(Row(node: node, depth: depth))
            if !query.isEmpty || !collapsed.contains(node.id) {
                node.children.forEach { append($0, depth: depth + 1, inheritedMatch: inheritedMatch || (!query.isEmpty && matches(node))) }
            }
        }
        topology.nodes.forEach { append($0, depth: 0, inheritedMatch: false) }
        return result
    }
    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            HStack(spacing: 0) {
                tree.frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                ScrollView { details.padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(width: 290)
            }
            Divider()
            HStack {
                Text(tr("{0} devices · {1} idle bus ports", topology.devices.count, topology.idlePortCount))
                Spacer()
                Text(tr("{0} theoretical risks", topology.findings.count))
                    .foregroundStyle(topology.findings.isEmpty ? Color.secondary : Color.orange)
            }
            .font(.caption).foregroundStyle(.secondary).padding(12)
        }
        .frame(minWidth: 695, minHeight: 450)
        .onChange(of: selectedID) { _, _ in alias = selected.flatMap { aliases[$0.aliasKey] } ?? "" }
        .onChange(of: topology.flattenedNodes.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
            if portFilter.hasPrefix("physical:") {
                if !physicalPorts.contains(Int(portFilter.dropFirst(9)) ?? -1) { portFilter = "" }
            } else if !portFilter.isEmpty && !ids.contains(portFilter) { portFilter = "" }
            collapsed.formIntersection(ids)
        }
        .alert(tr("Topology"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button(tr("OK")) { notice = nil }
        } message: { Text(translated(notice ?? "")) }
    }
    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                TextField(tr("Search name, alias, VID or PID"), text: $search)
                    .textFieldStyle(.roundedBorder)
                Button {
                    if let current = monitor.snapshot?.topology { copy(current.textReport) }
                } label: { Label(tr("Copy tree"), systemImage: "doc.on.doc") }
                Menu(tr("Export")) {
                    Button(tr("Complete topology graph (SVG)…")) { export(graph: true) }
                    Button(tr("Complete topology data (JSON)…")) { export(graph: false) }
                }
            }
            HStack {
                Picker(tr("Port"), selection: $portFilter) {
                    Text(tr("All ports")).tag("")
                    ForEach(physicalPorts, id: \.self) { number in
                        Text(tr("Physical USB-C {0} · all protocols", number)).tag("physical:\(number)")
                    }
                    ForEach(ports.filter { $0.physicalPort == nil }) { port in
                        Text("\(port.name) · \(port.registryClass)").tag(port.id)
                    }
                }.frame(maxWidth: 340)
                Spacer()
                Button { collapsed.removeAll() } label: { Image(systemName: "arrow.up.and.down.text.horizontal") }.help(tr("Expand all"))
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $zoom, in: 0.7...1.6).frame(width: 100).accessibilityLabel(tr("Topology zoom"))
                Button("\(Int(zoom * 100))%") { zoom = 1 }.monospacedDigit().frame(width: 52)
            }
        }.padding(12)
    }
    private var tree: some View {
        ScrollView([.vertical, .horizontal]) {
            if topology.nodes.isEmpty {
                ContentUnavailableView(tr("No USB controllers"), systemImage: "cable.connector", description: Text(tr("No controllers were reported by IORegistry.")))
                    .frame(width: 365, height: 260)
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: search).frame(width: 365, height: 260)
            } else {
                LazyVStack(alignment: .leading, spacing: 5 * zoom) {
                    ForEach(rows) { row in rowView(row) }
                }.padding(12).frame(minWidth: 370 * zoom, alignment: .leading)
            }
        }.background(Palette.sidebar)
    }
    private func rowView(_ row: Row) -> some View {
        let node = row.node
        return HStack(spacing: 8 * zoom) {
            if row.depth > 0 {
                Text("└").foregroundStyle(.tertiary)
                    .padding(.leading, CGFloat(row.depth - 1) * 20 * zoom)
            }
            if node.children.isEmpty {
                Color.clear.frame(width: 12 * zoom, height: 12 * zoom)
            } else {
                Button {
                    if collapsed.contains(node.id) { collapsed.remove(node.id) } else { collapsed.insert(node.id) }
                } label: { Image(systemName: collapsed.contains(node.id) ? "chevron.right" : "chevron.down") }
                    .buttonStyle(.plain).frame(width: 12 * zoom).accessibilityLabel(tr("Toggle {0}", title(node)))
            }
            Button {
                selectedID = node.id
            } label: {
                HStack(spacing: 9 * zoom) {
                    Image(systemName: icon(node.kind)).foregroundStyle(Palette.accent).frame(width: 20 * zoom)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title(node)).font(.system(size: 12 * zoom, weight: .semibold)).lineLimit(1)
                        Text(node.kind == .port && node.children.isEmpty ? tr("Idle enumerated bus port") : translated(node.speedLabel))
                            .font(.system(size: 10 * zoom)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if topology.findings.contains(where: { $0.nodeID == node.id }) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(tr("Theoretical resource risk"))
                    }
                }
                .padding(10 * zoom).frame(width: 270 * zoom, alignment: .leading)
                .background(selectedID == node.id ? Palette.accent.opacity(0.16) : Palette.surface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(selectedID == node.id ? Palette.accent : Color.clear))
            }.buttonStyle(.plain)
                .contextMenu { Button(tr("Copy device information")) { copy(node.information) } }
        }.font(.system(size: 11 * zoom))
    }
    @ViewBuilder private var details: some View {
        if let node = selected {
            VStack(alignment: .leading, spacing: 14) {
                Label(title(node), systemImage: icon(node.kind)).font(.headline)
                Text(translated(node.kind.rawValue.capitalized) + " · " + translated(node.classificationEvidence)).font(.caption).foregroundStyle(.secondary)
                TextField(tr("Local route alias"), text: $alias).textFieldStyle(.roundedBorder).onSubmit { saveAlias(node) }
                HStack {
                    Button(tr("Save route alias")) { saveAlias(node) }
                    Button(tr("Clear")) { alias = ""; saveAlias(node) }.disabled(aliases[node.aliasKey] == nil)
                }
                Text(tr("Route alias: follows this port and model, including replacement devices of the same model. Stored only on this Mac."))
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                Text(translated(node.information)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Button(tr("Copy information")) { copy(node.information) }
                let findings = topology.findings.filter { $0.nodeID == node.id }
                ForEach(findings) { finding in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(tr("Theoretical risk"), systemImage: "exclamationmark.triangle").font(.caption.bold()).foregroundStyle(.orange)
                        Text(translated(finding.message)).font(.caption)
                    }
                }
                Divider()
                Text(tr("Observed USB storage I/O")).font(.subheadline.bold())
                LiveSnapshot(monitor: monitor) { snapshot in
                    if let current = snapshot.topology {
                        ForEach(node.allNodes) { child in
                            if let samples = current.storageTraffic[child.id] {
                                Text(title(child)).font(.caption.bold())
                                ForEach(samples.indices, id: \.self) { i in
                                    Text(translated(samples[i].label)).font(.caption).monospacedDigit()
                                }
                            }
                        }
                        Text(translated(current.observationSummary)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Label(tr("Device inspector"), systemImage: "info.circle").font(.headline)
                Text(tr("Select a controller, port, hub or device to inspect its route and reported descriptors.")).font(.callout).foregroundStyle(.secondary)
                Text(tr("Empty USB bus ports may include companion protocol ports and internal connections; they do not establish an unused physical connector.")).font(.caption).foregroundStyle(.secondary)
                Divider()
                Text(tr("Resource analysis")).font(.subheadline.bold())
                let riskCount = topology.findings.count
                LiveSnapshot(monitor: monitor) { snapshot in
                    if let current = snapshot.topology {
                        Text(tr("{0} theoretical risks. {1}", riskCount, translated(current.observationSummary))).font(.caption)
                    }
                }
                ForEach(topology.findings) { finding in
                    Button { selectedID = finding.nodeID } label: { Text(translated(finding.message)).font(.caption).multilineTextAlignment(.leading) }
                        .buttonStyle(.plain).foregroundStyle(.orange)
                }
            }
        }
    }
    private func saveAlias(_ node: USBTopologyNode) {
        var updated = aliases
        let value = String(alias.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        updated[node.aliasKey] = value.isEmpty ? nil : value
        if let data = try? JSONEncoder().encode(updated), let json = String(data: data, encoding: .utf8) { aliasesJSON = json }
    }
    private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    private func export(graph: Bool) {
        // The inventory drives the tree. Capture traffic and timestamp when export is requested.
        guard let current = monitor.snapshot?.topology else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = graph ? "MakkuroScope-topology.svg" : "MakkuroScope-topology.json"
        panel.allowedContentTypes = graph ? [.svg] : [.json]
        panel.message = tr("Exports the complete topology. Serial numbers, UUIDs and local aliases are excluded.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = graph ? Data(current.svgDocument.utf8) : try current.jsonData()
            try data.write(to: url, options: .atomic)
        } catch { notice = tr("Export failed: {0}", translated(error.localizedDescription)) }
    }
    private func icon(_ kind: USBTopologyNode.Kind) -> String {
        switch kind {
        case .controller: "cpu"; case .port: "cable.connector"; case .hub: "point.3.connected.trianglepath.dotted"
        case .dock: "externaldrive.connected.to.line.below"; case .adapter: "cable.connector.horizontal"; case .device: "externaldrive"
        }
    }
}
