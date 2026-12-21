#if MESHYY
import SwiftUI
import UIKit

/// A temporary view of a PC. No server record, restored route, floating
/// window or Monitor controls live on this screen.
struct PCViewerScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured
    @State private var model = PCViewerModel()

    var body: some View {
        NavigationStack {
            Group {
                if phase != .active || captured {
                    ContentUnavailableView("Private view hidden", systemImage: "eye.slash")
                } else {
                    content
                }
            }
            .navigationTitle("Windows PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(closeLabel) {
                        model.stop()
                        dismiss()
                    }
                    .accessibilityIdentifier("pc.close")
                }
            }
        }
        .privacySensitive()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            model.stop()
        }
        .onChange(of: phase) { _, state in
            if state != .active { model.stop() }
        }
        .onChange(of: captured, initial: true) { _, recording in
            if recording { model.stop() }
        }
        .onDisappear { model.stop() }
    }

    private var closeLabel: String {
        switch model.phase {
        case .viewing: return "Disconnect"
        case .connecting, .approval, .receiving: return "Cancel"
        default: return "Close"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .entry, .invalid:
            entry
        case .connecting:
            progress("Verifying the PC…", "Checking the certificate in your invitation.")
        case .approval:
            progress("Approve on the PC", "Ask the person at the PC to approve viewing within two minutes.")
        case .receiving:
            progress("Receiving the screen…", "Waiting for the first complete picture.")
        case .viewing:
            if let image = model.image {
                PCDisplay(image: image)
                    .background(.black)
                    .safeAreaInset(edge: .top) {
                        Label("View only", systemImage: "eye")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(.bar)
                            .accessibilityIdentifier("pc.viewOnly")
                    }
            }
        case .interrupted:
            ended("Viewing stopped", "For privacy, leaving this screen or recording it ends viewing and clears the invitation.")
        case .wrongCertificate:
            ended("PC could not be verified", "Check the invitation with the person at the PC before trying again.")
        case .timedOut:
            ended("Connection timed out", "Check that both devices can reach each other and ask for a new invitation.")
        case .unavailable:
            ended("Connection closed", "The PC may be unavailable or viewing may have been declined or ended.")
        case .incompatible:
            ended("Unsupported connection", "Use an invitation from a compatible version of a+VNC for Windows.")
        }
    }

    private var entry: some View {
        @Bindable var model = model
        return Form {
            Section {
                Label("View only", systemImage: "eye")
                    .font(.headline)
                    .accessibilityIdentifier("pc.viewOnly")
                Text("Open a+VNC on the PC and reveal a one-use invitation. Only use a PC you trust. The person there must approve viewing.")
            } footer: {
                Text("No keyboard, mouse or clipboard is shared. Leaving the app ends viewing.")
            }
            Section {
                PCInvitationField(model: model)
                    .frame(minHeight: 44)
                if model.count > 0 {
                    Button("Clear invitation", role: .destructive) { model.clear() }
                        .accessibilityIdentifier("pc.clear")
                }
                if model.phase == .invalid {
                    Label("Check the complete invitation and type it again.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("pc.invalid")
                }
            } header: {
                Text("Private invitation")
            } footer: {
                Text("Type the single line beginning with APV1, including the spaces. It stays hidden and isn’t saved. Never enter a password.")
            }
            Section {
                Toggle("Use 16-bit color", isOn: $model.reducedColour)
                    .accessibilityIdentifier("pc.reducedColour")
            } footer: {
                Text("Uses less data at the cost of some color detail.")
            }
            Section {
                Button("Request access") { model.requestAccess() }
                    .disabled(model.count == 0)
                    .accessibilityIdentifier("pc.request")
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func progress(_ title: String, _ detail: String) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                ProgressView().accessibilityHidden(true)
                Text(title).font(.title2.bold()).accessibilityIdentifier("pc.progress")
                Text(detail).foregroundStyle(.secondary)
                Label("View only", systemImage: "eye")
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private func ended(_ title: String, _ detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(detail)
        }
    }
}
#endif
