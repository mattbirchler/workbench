import BenchKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock
    @Environment(\.companionPalette) private var palette
    @State private var pairing = false
    @AppStorage("next.lockScreenDetail") private var lockScreenDetail = "projects"
    @AppStorage("next.liveActivity") private var liveActivity = true
    @State private var notificationsAllowed: Bool?

    var body: some View {
        @Bindable var appearance = model.appearance
        @Bindable var lock = lock
        @Bindable var model = model
        Form {
            if model.isDemo {
                Section {
                    Button("Pair with Your Mac", systemImage: "qrcode.viewfinder") { pairing = true }
                    Button("Exit Demo", systemImage: "xmark") {
                        if let demo = model.mac(DemoConnection.macKey) { model.remove(demo) }
                    }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("You're looking at sample projects. Pair with Workbench on your Mac to see your own.")
                }
            }

            Section("Macs") {
                ForEach(model.macs) { mac in
                    NavigationLink(value: Route.mac(id: mac.id)) {
                        HStack {
                            Image(systemName: "desktopcomputer")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mac.name)
                                Text(status(mac)).font(.caption).foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
                Button { pairing = true } label: { Label("Pair another Mac", systemImage: "plus") }
            }

            let waiting = model.oldMacs.filter { $0.state != .moved }
            if !waiting.isEmpty {
                Section {
                    ForEach(waiting) { old in OldMacRow(old: old) }
                        .onDelete { offsets in offsets.map { waiting[$0].host }.forEach(model.forgetOldMac) }
                    if waiting.contains(where: { $0.state == .waiting }) {
                        Button("Try Again") { model.moveFromOldApp() }
                    }
                } header: {
                    Text("From Workbench 1")
                } footer: {
                    Text("Macs you paired in the last version come over by themselves once this device can reach them. Swipe one away to stop waiting for it.")
                }
            }

            Section {
                Button("Allow notifications") {
                    Task { notificationsAllowed = await NotificationActions.requestPermission() }
                }
                if notificationsAllowed == false {
                    Text("Turn notifications on for Workbench Next in the Settings app.").font(.footnote).foregroundStyle(palette.inkMuted)
                }
                Toggle("Live Activity", isOn: $liveActivity)
                    .onChange(of: liveActivity) { GlanceFeed.update(model, force: true) }
                Picker("Lock Screen shows", selection: $lockScreenDetail) {
                    Text("Project names").tag("projects")
                    Text("Session titles").tag("sessions")
                    Text("Nothing").tag("nothing")
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("This beta checks on your Macs in the background every so often and tells you when something needs you.")
            }

            let withUsage = model.macs.filter { $0.usage != nil }
            if !withUsage.isEmpty {
                Section {
                    ForEach(withUsage) { mac in
                        NavigationLink {
                            UsageScreen(mac: mac)
                        } label: {
                            HStack {
                                Label(model.macs.count > 1 ? "Usage and Costs on \(mac.name)" : "Usage and Costs",
                                      systemImage: "chart.bar.xaxis")
                                Spacer()
                                if let usage = mac.usage {
                                    Text(UsageText.money(usage.cost(lastDays: 30)))
                                        .foregroundStyle(palette.inkMuted)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                } footer: {
                    Text("What the last 30 days of Claude Code would cost at API prices.")
                }
            }

            Section("Appearance") {
                Picker("Colors", selection: $appearance.source) {
                    ForEach(Appearance.Source.allCases) { Text($0.title).tag($0) }
                }
                if appearance.source == .builtIn {
                    Picker("Light", selection: $appearance.lightThemeID) {
                        ForEach(BuiltInTheme.light) { Text($0.name).tag($0.id) }
                    }
                    Picker("Dark", selection: $appearance.darkThemeID) {
                        ForEach(BuiltInTheme.dark) { Text($0.name).tag($0.id) }
                    }
                }
            }

            Section("Privacy") {
                Toggle("Face ID to open", isOn: $lock.isEnabled)
                Toggle("Face ID to push, bypass or discard", isOn: $lock.guardsActions)
                Picker("Keep conversations", selection: $model.keepDays) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.version)
                LabeledContent("This device", value: model.key.fingerprint)
                    .font(.footnote.monospaced())
                Link(destination: URL(string: "https://workbenchapp.dev/support")!) {
                    Label("Help and Support", systemImage: "questionmark.circle")
                }
                Link(destination: URL(string: "https://workbenchapp.dev/privacy")!) {
                    Label("Privacy", systemImage: "hand.raised")
                }
                if !model.isDemo {
                    Button("Try the Demo", systemImage: "sparkles") {
                        model.startDemo()
                        router.showSidebar()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .canvas()
        .navigationTitle("Settings")
        .sheet(isPresented: $pairing) { PairSheet() }
    }

    private func status(_ mac: MacState) -> String {
        switch mac.state {
        case .connected(let path):
            switch path {
            case .local: "Connected on your home network"
            case .tailscale: "Connected through Tailscale"
            case .relay: "Connected through the relay"
            }
        case .connecting: "Connecting"
        case .needsPairing: "Needs pairing again"
        case .offline: mac.updated.map { "Last seen " + $0.formatted(.relative(presentation: .named)) } ?? "Not connected"
        }
    }
}

/// A Mac from the 1.x app and how its move is going.
struct OldMacRow: View {
    let old: OldMacMove
    @Environment(\.companionPalette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch old.state {
                case .moving: ProgressView()
                case .moved: Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.done)
                case .waiting: Image(systemName: "clock").foregroundStyle(palette.inkMuted)
                case .needsCode: Image(systemName: "qrcode.viewfinder").foregroundStyle(palette.waiting)
                }
            }
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(old.name).foregroundStyle(palette.ink)
                Text(detail).font(.caption).foregroundStyle(palette.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch old.state {
        case .moving: "Moving over"
        case .moved: "Moved over"
        case .waiting: "Waiting for it. Make sure it's awake and running the latest Workbench."
        case .needsCode: "Its pairing code has changed. Scan the new one to pair."
        }
    }
}

struct MacSettingsScreen: View {
    let mac: MacState
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.companionPalette) private var palette
    @State private var confirmingRemove = false
    @State private var devices: [PairedDevice] = []
    /// What answered at its address the last time it wouldn't connect.
    @State private var knock: MacProbe.Answer?

    private var isDemo: Bool { mac.id == DemoConnection.macKey }

    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: mac.name)
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(status.color).frame(width: 8, height: 8)
                        Text(status.text)
                    }
                }
                if let version = (mac.connection as? MacLink)?.macAppVersion {
                    LabeledContent("Workbench", value: version)
                }
                if let address {
                    LabeledContent("Address", value: address)
                        .textSelection(.enabled)
                }
                LabeledContent("Reaches it by", value: paths)
                if let updated = mac.updated {
                    LabeledContent("Last update", value: updated.formatted(date: .abbreviated, time: .shortened))
                }
                if case .needsPairing(let reason) = mac.state { Text(reason).foregroundStyle(DK.error) }
            }
            if !isDemo {
                Section {
                    Button("Reconnect", systemImage: "arrow.clockwise") { reconnect() }
                } footer: {
                    if !mac.isConnected, let hint = status.hint { Text(hint) }
                }
            }
            Section("Notifications from \(mac.name)") {
                ForEach(mac.snapshot.topLevel) { project in
                    Toggle(project.name, isOn: Binding(
                        get: { project.notifiesPhone ?? true },
                        set: { mac.perform(.setNotifiesPhone(projectID: project.id, isOn: $0)) }))
                }
            }
            Section("Add a project") {
                NavigationLink("Browse folders on \(mac.name)") { FolderBrowser(mac: mac, path: nil) }
            }
            Section {
                Button("Remove this Mac", role: .destructive) { confirmingRemove = true }
            } footer: {
                Text("Removes everything saved from it on this device. Remove this device on the Mac too, in Workbench's settings under Remote Access.")
            }
        }
        .scrollContentBackground(.hidden)
        .canvas()
        .navigationTitle(mac.name)
        // Knocks again each time the connection changes while it's down.
        .task(id: mac.state) {
            guard !mac.isConnected, let url = MacProbe.address(host: mac.pairing.host) else {
                if mac.isConnected { knock = nil }
                return
            }
            knock = await MacProbe.knock(url)
        }
        .confirmationDialog("Remove \(mac.name)?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                model.remove(mac)
                dismiss()
            }
        }
    }

    /// Closes the connection and opens a new one, which also tries again
    /// after the Mac turned this device away.
    private func reconnect() {
        knock = nil
        mac.connection.stop()
        mac.connection.start()
        Haptics.tap()
    }

    /// Where it is, when it has an address of its own.
    private var address: String? {
        let host = mac.pairing.host
        return host == "demo" || host.hasSuffix(".local-only.workbench") ? nil : host
    }

    /// How it's doing, in a dot and a few words. When it can't be reached,
    /// a Mac that's awake with Workbench closed is told apart from one
    /// that's asleep, where its address lets us ask.
    private var status: (text: String, color: Color, hint: String?) {
        switch mac.state {
        case .connected: return ("Connected", palette.done, nil)
        case .needsPairing: return ("Needs pairing again", DK.error, "Scan the code in Workbench's settings on that Mac to pair again.")
        case .connecting, .offline:
            switch knock {
            case .macOnly:
                return ("Workbench isn't open", palette.waiting, "\(mac.name) is awake, but Workbench isn't open on it. Open Workbench there and it connects by itself.")
            case .nothing:
                return ("Asleep or offline", palette.inkMuted, "\(mac.name) isn't answering. It may be asleep, off, or away from the network.")
            case .workbench, nil:
                if case .connecting = mac.state { return ("Connecting", palette.waiting, nil) }
                return ("Not connected", palette.inkMuted, nil)
            }
        }
    }

    private var paths: String {
        var paths: [String] = []
        if mac.pairing.mac != nil { paths.append("Home network") }
        if !mac.pairing.host.hasSuffix(".local-only.workbench") && mac.pairing.host != "demo" { paths.append("Tailscale") }
        if mac.pairing.relay != nil { paths.append("Relay") }
        return paths.isEmpty ? "Demo" : paths.joined(separator: ", ")
    }
}

/// Folders on the Mac, for adding one as a project.
struct FolderBrowser: View {
    let mac: MacState
    let path: String?
    @Environment(\.companionPalette) private var palette
    @State private var added = false

    var body: some View {
        List {
            if let listing = mac.folder, listing.path == path ?? listing.path {
                ForEach(listing.folders, id: \.self) { name in
                    NavigationLink(name) { FolderBrowser(mac: mac, path: (listing.path as NSString).appendingPathComponent(name)) }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(path.map { ($0 as NSString).lastPathComponent } ?? "Home")
        .toolbar {
            if let path {
                Button(added ? "Added" : "Add") {
                    mac.perform(.addProject(path: path))
                    added = true
                }
                .disabled(added)
            }
        }
        .onAppear { mac.ask(.browseFolder(path: path)) }
    }
}

extension Bundle {
    var version: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
