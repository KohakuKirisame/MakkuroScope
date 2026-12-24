// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

struct FirstRunView: View {
    static var completed: Bool {
        get { UserDefaults.standard.bool(forKey: "initialSetupComplete") }
        set { UserDefaults.standard.set(newValue, forKey: "initialSetupComplete") }
    }

    let monitor: Monitor
    let finish: (Bool) -> Void
    @State private var step = 0
    @State private var menuBar: Bool
    @State private var pet = PetPreferences.shared.enabled
    @State private var interfaces: Bool
    @State private var usage: Bool
    @State private var retryErasure = false

    init(monitor: Monitor, menuBar: Bool, finish: @escaping (Bool) -> Void) {
        self.monitor = monitor
        self.finish = finish
        _menuBar = State(initialValue: menuBar)
        _interfaces = State(initialValue: monitor.interfaceSharing.enabled)
        _usage = State(initialValue: monitor.usage.enabled)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                CompanionPortrait(mood: step == 0 ? .scout : .inspect, small: true)
                Text("MakkuroScope").font(.system(size: 17, weight: .semibold, design: .rounded))
                Spacer()
                Text(tr("Step {0} of {1}", step + 1, 3)).font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 5) {
                    ForEach(0..<3) { index in
                        Capsule().fill(index <= step ? Palette.accent : Color.secondary.opacity(0.2))
                            .frame(width: 24, height: 5)
                    }
                }.accessibilityHidden(true)
            }.padding(.horizontal, 32).padding(.vertical, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case 0: appearance
                    case 1: workspace
                    default: sharing
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 32).padding(.vertical, 10)
            }.id(step)
            Divider()
            HStack {
                if step > 0 {
                    Button(tr("Back")) { step -= 1 }
                }
                Spacer()
                Button(step == 2 ? tr("Finish setup") : tr("Next"), action: advance)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(.horizontal, 32).padding(.vertical, 16)
            .background(Palette.surface)
        }
        .tint(Palette.accent)
        .frame(width: 700, height: 610)
        .background(Palette.canvas)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 25, weight: .bold, design: .rounded))
            Text(detail).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var appearance: some View {
        heading(tr("Welcome to MakkuroScope"), tr("Pick a language and theme. You can change them later in Settings."))
        VStack(alignment: .leading, spacing: 15) {
            LanguageSelector().frame(maxWidth: 410)
            Divider()
            Text(tr("Appearance")).font(.headline)
            AppearanceSelector().frame(maxWidth: .infinity)
            Divider()
            Text(tr("Color scheme")).font(.headline)
            ColorSchemeSelector(compact: false)
        }.settingsSurface()
    }

    @ViewBuilder private var workspace: some View {
        heading(tr("Your workspace"), tr("Choose where MakkuroScope opens. You can switch modes at any time."))
        HStack(spacing: 14) {
            mode(false, icon: "macwindow", name: tr("Window"),
                 detail: tr("See live charts and explore connected hardware."))
            mode(true, icon: "menubar.rectangle", name: tr("Menu bar"),
                 detail: tr("Keep readings in the menu bar and open the panel with a click."))
        }.fixedSize(horizontal: false, vertical: true)
        Toggle(isOn: $pet) {
            Label(tr("Show the desktop pet"), systemImage: "pawprint.fill").font(.headline)
        }.toggleStyle(.switch).settingsSurface()
        Text(tr("Your choices take effect when you finish setup.")).foregroundStyle(.secondary)
    }

    private func mode(_ value: Bool, icon: String, name: String, detail: String) -> some View {
        let selected = menuBar == value
        return Button { menuBar = value } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon).font(.system(size: 30))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Palette.accent : .secondary.opacity(0.5))
                        .font(.title2)
                }.foregroundStyle(Palette.accent)
                Text(name).font(.title3.bold())
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(20).frame(maxWidth: .infinity, minHeight: 178, alignment: .topLeading)
            .background(selected ? Palette.selected : Palette.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selected ? Palette.accent : .secondary.opacity(0.18), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var sharing: some View {
        heading(tr("Help improve hardware support"),
                tr("We recommend sharing these summaries to help prioritize fixes for the Macs and accessories people use. Both are optional."))
        VStack(alignment: .leading, spacing: 12) {
            contribution($interfaces, title: tr("Hardware interfaces"), icon: "cable.connector",
                detail: tr("Once per macOS version. Share your Mac model, macOS version, interface types and available field names to help detect new or missing interfaces."))
                .disabled(!monitor.interfaceSharing.configured && !interfaces)
            Divider()
            contribution($usage, title: tr("Daily usage statistics"), icon: "chart.bar.fill",
                detail: tr("Share daily counts by model, system and app version, charging power and transfer speed. These help us test the configurations people use most."))
                .disabled((!monitor.usage.configured || monitor.usage.storageIssue != nil) && !usage)
        }.settingsSurface()
        if !monitor.interfaceSharing.configured || !monitor.usage.configured {
            Text(tr("Community service is not configured in this build.")).foregroundStyle(.orange)
        }
        if monitor.usage.storageIssue != nil {
            Text(tr("Could not save your sharing preference. Check Data sharing in Settings.")).foregroundStyle(.red)
        }
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Only your selections are sent after setup. Private diagnostic reports always require a separate action."))
                Text(tr("Interface reports use a random receipt. Usage summaries use rotating daily, weekly and monthly IDs."))
                Text(tr("Cloudflare keeps request logs that may include your IP address. Accepted aggregate counts cannot be withdrawn."))
                Text(tr("Change either choice later in Data sharing."))
            }.font(.callout).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func contribution(_ binding: Binding<Bool>, title: String, icon: String, detail: String) -> some View {
        Toggle(isOn: binding) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).foregroundStyle(Palette.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.toggleStyle(.switch)
    }

    private func advance() {
        guard step == 2 else { step += 1; return }
        // Keep choices local until Finish. Enabling interface sharing starts a scan immediately.
        if usage != monitor.usage.enabled || retryErasure {
            monitor.usage.setEnabled(usage)
            if monitor.usage.storageIssue != nil {
                retryErasure = !usage
                usage = monitor.usage.enabled
                return
            }
        }
        if interfaces != monitor.interfaceSharing.enabled { monitor.interfaceSharing.setEnabled(interfaces) }
        if pet != PetPreferences.shared.enabled { PetPreferences.shared.enabled = pet }
        finish(menuBar)
    }
}
