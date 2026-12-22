import SwiftUI

/// Add/edit form for a "Monitor (VNC)" entry: host, port (default 5900),
/// what kind of computer it is (a Mac signs in with its account; another
/// computer by a method chosen here), credentials into the Keychain via the
/// shared PasswordStore.
struct VNCMonitorEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ServerStore.self) private var serverStore
    @Environment(PasswordStore.self) private var passwords
    @Environment(VNCMonitorManager.self) private var vncManager

    @State private var server: Server
    @State private var portText: String
    @State private var authMethod: VNCAuthMethod
    @State private var hostKind: VNCHostKind
    @State private var passwordText = ""
    @State private var errorMessage: String?

    private let isNew: Bool
    /// The entry the form was opened with.
    private let opened: Server

    init(server: Server? = nil) {
        let initial = server ?? Server(
            name: "", host: "", port: 5900, username: "",
            kind: .vncMonitor, vncAuthMethod: .ard
        )
        _server = State(initialValue: initial)
        _portText = State(initialValue: String(initial.port))
        // A Mac signs in with its account, whatever an older save says.
        _authMethod = State(initialValue: initial.effectiveVNCHostKind == .mac ? .ard : (initial.vncAuthMethod ?? .ard))
        _hostKind = State(initialValue: initial.effectiveVNCHostKind)
        isNew = server == nil
        opened = initial
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $server.name)
                        .textInputAutocapitalization(.never)
                    TextField("Host (IP or hostname)", text: $server.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", text: $portText)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Screen Sharing Host")
                } footer: {
                    Text("Connects directly to your own computer's screen sharing (VNC) — nothing in between. On macOS, enable System Settings › General › Sharing › Screen Sharing. Reach it over Tailscale or an SSH tunnel: classic VNC's own encryption is weak.")
                }

                Section {
                    Picker("This computer is", selection: $hostKind) {
                        Text("Mac").tag(VNCHostKind.mac)
                        Text("Other computer (VNC)").tag(VNCHostKind.vnc)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("vnc.hostKind")
                    // A Mac signs in with its account; another computer
                    // starts from the VNC password. The entry follows at once,
                    // like the method below, so the input rows show the
                    // defaults for the kind picked here.
                    .onChange(of: hostKind) { _, kind in
                        server.vncHostKind = kind
                        if kind == .mac {
                            authMethod = .ard
                        } else if authMethod == .ard {
                            authMethod = .vncPassword
                        }
                    }
                } header: {
                    Text("This Computer Is")
                }

                Section {
                    // A Mac has no method to choose: it signs in with its
                    // account.
                    if hostKind == .vnc {
                        Picker("Method", selection: $authMethod) {
                            Text("macOS (ARD)").tag(VNCAuthMethod.ard)
                            Text("VNC Password").tag(VNCAuthMethod.vncPassword) // lastgate-ignore (UI label, not a credential)
                            Text("None").tag(VNCAuthMethod.none)
                        }
                        .pickerStyle(.segmented)
                    }

                    if authMethod == .ard {
                        TextField("Username", text: $server.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    if authMethod != .none {
                        SecureField(
                            server.passwordRef != nil ? "Password (saved — leave blank to keep)" : "Password",
                            text: $passwordText
                        )
                    }
                } header: {
                    Text("Authentication")
                } footer: {
                    Text(footerText)
                }

                #if MESHYY
                if hostKind == .mac {
                    Section {
                        Picker("Session", selection: Binding(
                            get: { server.macSessionMode ?? VNCMacSessionMode.automatic.rawValue },
                            set: { server.macSessionMode = $0 == VNCMacSessionMode.automatic.rawValue ? nil : $0 }
                        )) {
                            ForEach(VNCMacSessionMode.allCases) { mode in
                                Text(mode.label).tag(mode.rawValue)
                            }
                        }
                        .accessibilityIdentifier("vnc.sessionMode")
                    } header: {
                        Text("Session")
                    } footer: {
                        Text(VNCMacBackendChoice.sessionNote(for: asSaved))
                    }
                }
                #endif

                Section {
                    Picker("Quality", selection: $server.effectiveVNCQuality) {
                        ForEach(VNCQuality.allCases, id: \.self) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("vnc.quality")
                } header: {
                    Text("Quality")
                } footer: {
                    Text(qualityFooterText)
                }

                Section {
                    Picker("Pointer", selection: $server.effectiveVNCPointerMode) {
                        Text("Trackpad").tag(VNCPointerMode.trackpad)
                        Text("Touch").tag(VNCPointerMode.touch)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("vnc.pointerMode")
                    Toggle("⌘ sends Ctrl", isOn: $server.effectiveVNCCommandSendsControl)
                        .accessibilityIdentifier("vnc.commandSendsControl")
                } header: {
                    Text("Keyboard and Pointer")
                } footer: {
                    Text("On, for Windows and Linux: ⌘ and its shortcuts send Ctrl, and the key bar shows Ctrl, Alt and a Windows key. Off, for a Mac: ⌘ is Command. Trackpad moves the pointer like a laptop's trackpad; Touch clicks where you tap.")
                }

                Section {
                    Picker("SSH server", selection: Binding(
                        get: { server.cursorBridgeSSHServerID },
                        set: { server.cursorBridgeSSHServerID = $0 }
                    )) {
                        Text(autoBridgeName.map { "Automatic (\($0))" } ?? "Automatic")
                            .tag(UUID?.none)
                        ForEach(sshServers) { ssh in
                            Text(ssh.name).tag(UUID?.some(ssh.id))
                        }
                    }
                } header: {
                    Text("Cursor Bridge")
                } footer: {
                    Text("macOS screen sharing doesn't report where the mouse pointer is, so on its own the monitor can only show a cursor for taps you make. When you have this machine saved as an SSH server, a+Terminal reads the real pointer position over SSH automatically — the cursor then tracks the physical mouse and anything running on the Mac. Pick a specific SSH server here to override the automatic match.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            // The entry follows the method at once (save() stores the same
            // value): until the user has chosen them, the two rows under
            // "Keyboard and Pointer" show the defaults for the method picked.
            .onChange(of: authMethod) { _, method in
                server.vncAuthMethod = method
            }
            .navigationTitle(isNew ? "Add Monitor" : "Edit Monitor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!isValid)
                }
            }
        }
    }

    private var sshServers: [Server] {
        serverStore.servers.filter { $0.kind == .ssh }
    }

    /// The SSH server the automatic match would pick (host match), for the
    /// "Automatic (name)" label — so the user can see it will just work.
    private var autoBridgeName: String? {
        guard server.cursorBridgeSSHServerID == nil else { return nil }
        let host = server.host.lowercased()
        return sshServers.first { $0.host.lowercased() == host }?.name
    }

    private var footerText: String {
        if hostKind == .mac {
            var text = "Sign in with the Mac's user account — it lands straight on the desktop instead of a login screen. If the Mac's screen is locked you'll see its lock screen: enable Control in the monitor, tap the keyboard button, switch on Secure Typing (the lock on the last page of the key bar) and type the login password, just like sitting at the Mac. The password is stored in this device's Keychain."
            #if MESHYY
            if VNCMacBackendChoice.current == .plusARD, let note = VNCMacBackendChoice.signInNote(for: asSaved) {
                text += " " + note
            }
            #endif
            return text
        }
        switch authMethod {
        case .ard:
            return "Sign in with the Mac's user account — ARD authentication lands straight on the desktop instead of a login screen. If the Mac's screen is locked you'll see its lock screen: enable Control in the monitor, tap the keyboard button, switch on Secure Typing (the lock on the last page of the key bar) and type the login password, just like sitting at the Mac. The password is stored in this device's Keychain."
        case .vncPassword:
            return "Classic VNC authentication uses only the first 8 characters of the password. On modern macOS it usually lands on a login screen — prefer macOS (ARD)."
        case .none:
            return "For VNC servers that accept connections without authentication."
        }
    }

    #if MESHYY
    /// The entry as Save would store it now, for the footers: another
    /// address is another computer, whose proof is not on record
    /// (`ServerStore` drops it the same way).
    private var asSaved: Server {
        var entry = server
        entry.port = Int(portText) ?? 5900
        entry.vncHostKind = hostKind
        if !entry.sharesMacAddress(with: opened) {
            entry.macHostRecord = nil
        }
        return entry
    }
    #endif

    /// Fast is 16 bits a pixel with the VNC client. PlusARD (beta) shows
    /// every quality in full colour, and no video with Fast.
    private var qualityFooterText: String {
        #if MESHYY
        if hostKind == .mac, VNCMacBackendChoice.current == .plusARD {
            return "On the same network, Sharp and Balanced show a newer Mac as video, at up to 60 pictures a second. Fast uses less data and shows no video."
        }
        #endif
        return "Sharp uses more data. Fast suits slow connections and shows fewer colors."
    }

    private var isValid: Bool {
        let hasHost = !server.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !server.host.trimmingCharacters(in: .whitespaces).isEmpty
            && Int(portText).map { (1...65535).contains($0) } == true
        let hasCredential: Bool
        switch authMethod {
        case .ard:
            hasCredential = !server.username.trimmingCharacters(in: .whitespaces).isEmpty
                && (!passwordText.isEmpty || server.passwordRef != nil)
        case .vncPassword:
            hasCredential = !passwordText.isEmpty || server.passwordRef != nil
        case .none:
            hasCredential = true
        }
        return hasHost && hasCredential
    }

    private func save() {
        server.port = Int(portText) ?? 5900
        server.kind = .vncMonitor
        server.vncHostKind = hostKind
        // A Mac is saved with the Mac sign-in as its method too, so that a
        // build older than the kind reads it as it always did.
        server.vncAuthMethod = hostKind == .mac ? .ard : authMethod
        server.keyID = nil
        if authMethod == .none {
            if let ref = server.passwordRef {
                passwords.removePassword(for: ref)
                server.passwordRef = nil
            }
        } else if !passwordText.isEmpty {
            // Mirror ServerEditView: Keychain write must succeed before the
            // store mutation; blank keeps the existing entry.
            let ref = server.passwordRef ?? UUID()
            do {
                try passwords.setPassword(passwordText, for: ref)
            } catch {
                errorMessage = "Couldn't save the password to the Keychain: \(error.localizedDescription)"
                return
            }
            server.passwordRef = ref
        }
        if authMethod != .ard {
            server.username = ""
        }
        if isNew {
            serverStore.add(server)
        } else {
            // Stores it; a changed Quality also reconnects the open monitor.
            vncManager.saveEdited(server, in: serverStore)
        }
        dismiss()
    }
}
