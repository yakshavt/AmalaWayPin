#if canImport(UIKit)
import SwiftUI
import UIKit

/// The system share sheet for a file (AirDrop, Mail, WhatsApp, Files...).
public struct ShareSheet: UIViewControllerRepresentable {
    public let items: [Any]
    public init(items: [Any]) { self.items = items }
    public func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    public func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// "Share logs": builds the redacted bundle and opens the share sheet. For a debug or settings screen.
public struct ShareLogsButton: View {
    @State private var file: URL?
    @State private var sharing = false
    public init() {}

    public var body: some View {
        Button("Share logs") {
            file = try? DiagBundle.make().writeToTemporaryFile()
            sharing = file != nil
        }
        .sheet(isPresented: $sharing) { if let file { ShareSheet(items: [file]) } }
    }
}

/// "Report an issue" for test builds: a title and a description, what will be sent, Send. The answer is the
/// ticket id. With no network, or no sign-in, the logs go to the share sheet instead.
public struct ReportIssueView: View {
    public enum State: Equatable { case editing, sending, sent(String), offline, failed(String) }

    @SwiftUI.State private var title = ""
    @SwiftUI.State private var detail = ""
    @SwiftUI.State private var contact = ""
    @SwiftUI.State private var signedIn = TicketAuthStore.load() != nil
    @SwiftUI.State private var state: State = .editing
    @SwiftUI.State private var shareFile: URL?
    @SwiftUI.State private var sharing = false
    private let baseURL: URL?
    private let venue: String?
    private let close: () -> Void

    /// `baseURL`: the ticket API base (test: https://meeneko.yaksha.io/api-test). nil = sharing only.
    public init(baseURL: URL?, venue: String? = nil, close: @escaping () -> Void) {
        self.baseURL = baseURL; self.venue = venue; self.close = close
    }

    private var bundleSummary: String { DiagBundle.make().summary }

    public var body: some View {
        NavigationStack {
            Form {
                switch state {
                case .sent(let id):
                    Section {
                        Label("Report sent", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Ticket \(id)").font(.title3.monospaced()).textSelection(.enabled)
                        Text("Quote this number when you ask about it.").foregroundStyle(.secondary)
                    }
                default:
                    Section("What went wrong?") {
                        TextField("Short title", text: $title)
                        TextEditor(text: $detail).frame(minHeight: 110)
                        TextField("Your e-mail (optional, for questions)", text: $contact)
                            .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                    }
                    Section("What will be sent") {
                        Text(bundleSummary).font(.footnote.monospaced())
                        Text("The log lines and request summaries above, your title and description. No photos, no keys, no position.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !signedIn {
                        Section { Text("Reports need the tester link (it carries the report key). Open it once on this phone, or use Share logs.")
                            .font(.footnote).foregroundStyle(.secondary) }
                    }
                    Section {
                        Button(state == .sending ? "Sending..." : "Send report") { Task { await send() } }
                            .disabled(state == .sending || title.trimmingCharacters(in: .whitespaces).isEmpty || !signedIn)
                        Button("Share logs instead") { shareNow() }
                    }
                    if case .failed(let why) = state { Section { Text(why).foregroundStyle(.red) } }
                    if case .offline = state {
                        Section { Text("No connection. Share the logs file by e-mail or WhatsApp instead.").foregroundStyle(.orange) }
                    }
                }
            }
            .navigationTitle("Report an issue")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) } }
            .sheet(isPresented: $sharing) { if let shareFile { ShareSheet(items: [shareFile]) } }
        }
    }

    private func shareNow() {
        shareFile = try? DiagBundle.make(server: baseURL?.absoluteString, notes: title + "\n" + detail).writeToTemporaryFile()
        sharing = shareFile != nil
    }

    private func send() async {
        guard let baseURL, let auth = TicketAuthStore.load() else { state = .failed("No ticket service or sign-in in this build."); return }
        state = .sending
        let bundle = DiagBundle.make(server: baseURL.absoluteString, notes: TicketAuthStore.testerId.map { "tester: \($0)" } ?? "")
        let client = TicketClient(config: .init(baseURL: baseURL, auth: auth))
        do {
            let id = try await client.submit(TicketFields(title: title, description: detail, venue: venue, contact: contact, tester: TicketAuthStore.testerId), bundle: bundle)
            DiagLog.shared.log(.info, "support", "ticket \(id) sent")
            state = .sent(id)
        } catch TicketClient.Failure.offline {
            DiagLog.shared.log(.warning, "support", "ticket not sent: offline")
            state = .offline
            shareFile = try? bundle.writeToTemporaryFile()
            sharing = shareFile != nil
        } catch TicketClient.Failure.unauthorized {
            // Wrong or revoked key: forget it so the screen asks for the tester link again.
            DiagLog.shared.log(.warning, "support", "ticket refused: key not accepted (401)")
            TicketAuthStore.clear()
            signedIn = false
            state = .failed("The report key is not valid any more. Open your tester link again, or share the logs instead.")
        } catch TicketClient.Failure.rateLimited {
            DiagLog.shared.log(.warning, "support", "ticket refused: too many reports (429)")
            state = .failed("Too many reports from this phone (10 an hour). Try again later, or share the logs instead.")
        } catch {
            DiagLog.shared.log(.error, "support", "ticket failed: \(error)")
            state = .failed("Could not send the report (\(error)). You can share the logs instead.")
        }
    }
}
#endif
