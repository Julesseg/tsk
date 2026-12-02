import SwiftUI
import UIKit

@main struct TskActionFixtureApp: App {
    var body: some Scene { WindowGroup { ActionFixtureView() } }
}

private struct ActionFixtureView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingURL: URL?
    @State private var url = "tsk://add?description=Fixture"
    @State private var requestID = ""
    @State private var callback: URL?
    @State private var delivery = "Ready"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("tsk action caller").font(.headline)
            TextField("Task URL", text: $url, axis: .vertical)
                .lineLimit(1...3)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("action-fixture-url")
            Button("Open task URL") {
                guard let target = URL(string: url) else { delivery = "Invalid URL"; return }
                open(target)
            }.accessibilityIdentifier("action-fixture-open-" + requestID)
            Text(delivery).accessibilityIdentifier("action-fixture-delivery")
            if let callback {
                Text("Received callback: \(callback.host ?? "")")
                    .accessibilityValue(callback.absoluteString)
                    .accessibilityIdentifier("action-fixture-callback-" + requestID)
            }
        }
        .padding()
        .onOpenURL { incoming in
            guard incoming.host == "send" else { callback = incoming; return }
            guard let target = URLComponents(url: incoming, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value,
                  let action = URL(string: target), action.scheme == "tsk" else { return }
            url = target
            requestID = incoming.lastPathComponent
            callback = nil
            pendingURL = action
        }
        .onChange(of: scenePhase == .active ? pendingURL : nil) { _, target in
            guard let target else { return }
            pendingURL = nil
            open(target)
        }
    }

    private func open(_ target: URL) {
        callback = nil
        UIApplication.shared.open(target) { accepted in
            Task { @MainActor in delivery = accepted ? "Delivered" : "Rejected" }
        }
    }
}
