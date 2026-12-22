import SwiftUI
import UIKit

/// What a person has to do on the server for the usage chip to have numbers.
/// The app shows and copies the text. It never edits a file on the host.
struct ClaudeUsageSetupView: View {
    var body: some View {
        Form {
            Section {
                Text("Paste it directly under the first line, the one that starts with #!. It is for a shell script: sh, bash, zsh or ksh.")
                CopyableText(text: ClaudeUsageHost.snippet, copyID: "copyClaudeUsageSnippet")
            } header: {
                Text("1. Add this to your status line script")
            } footer: {
                Text("It writes your usage limits, context, model name and cost to a private folder in your home folder on this server, .aplusterminal-usage. Nothing else is written. The file of a Claude Code that has ended is deleted when another one starts, once it is two days old.")
            }

            Section {
                Text("Save the text above as ~/.claude/statusline.sh, with #!/bin/sh as its first line, and make it executable. Then add this to ~/.claude/settings.json:")
                CopyableText(text: ClaudeUsageHost.statusLineSetting, copyID: "copyClaudeStatusLineSetting")
            } header: {
                Text("No status line script yet?")
            } footer: {
                Text("If your status line runs something else, such as a Python script or a single command, do the same and put your present command on the last line.")
            }

            Section {
                Text("While a terminal of this server is on screen, a+Terminal looks at that folder about every 30 seconds over the connection you already have. It reads the figures of all running Claude Codes, up to 24, also those in other terminals. To find the Claude Code on screen, it also goes through the running processes and tmux clients there, and takes back only their process numbers and terminal names.")
            } header: {
                Text("2. Switch on “Claude Code usage” for this server")
            }

            Section {
                Text("Switch it off here, and delete the lines from your script and the folder .aplusterminal-usage.")
            } header: {
                Text("To remove it")
            }
        }
        .navigationTitle("Claude Code Usage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Code on one line each, scrolling sideways, with a Copy button.
private struct CopyableText: View {
    let text: String
    let copyID: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                Text(text)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(.bottom, 6)
            }
            Button {
                UIPasteboard.general.string = text
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .accessibilityIdentifier(copyID)
        }
        .padding(.vertical, 4)
    }
}
