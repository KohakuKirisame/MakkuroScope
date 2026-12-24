// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Hikaridama

struct CompatibilitySharingView: View {
    let model: InterfaceSharingModel
    let compact: Bool
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("Hardware compatibility"), systemImage: "cpu")
                .font(compact ? .headline : .title2.bold())
            Toggle(tr("Share interface changes automatically"), isOn: Binding(
                get: { model.enabled }, set: { model.setEnabled($0) }
            )).toggleStyle(.switch).disabled(!model.configured && !model.enabled)
            Text(tr("Send once for this macOS version and again after updates. Includes Mac model, macOS version, interface types, available field names and a random receipt. No measured values or personal notes."))
                .font(.callout).foregroundStyle(.secondary)
            Text(tr("Cloudflare keeps request logs that may include your IP address. Accepted aggregate counts cannot be withdrawn."))
                .font(.caption).foregroundStyle(.secondary)
            if model.accepted {
                Label(tr("Counted for this macOS version"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Palette.accent)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { actions }
                    VStack(alignment: .leading) { actions }
                }
                if showDetails, let json = model.preview {
                    ScrollView {
                        Text(verbatim: json).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: compact ? 155 : 210).padding(10)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
                }
                if model.busy { ProgressView().controlSize(.small) }
                if let issue = model.issue { Text(translated(issue)).foregroundStyle(.orange).font(.callout) }
                if !model.configured { Text(tr("Community service is not configured in this build.")).font(.caption) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var actions: some View {
        Button { model.sendOnce() } label: {
            Label(tr("Send once"), systemImage: "paperplane")
        }.disabled(!model.configured || model.busy)
        Button(showDetails ? tr("Hide preview") : tr("Preview report")) {
            showDetails.toggle()
            if showDetails && model.preview == nil { model.showPreview() }
        }.disabled(model.busy)
    }
}
