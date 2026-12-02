// SPDX-License-Identifier: Apache-2.0
// A terminal on the Mac. No screen is captured while it is open.

import PortholeCore
import SwiftUI

struct TerminalSessionView: View {
    @StateObject var model: SessionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.host.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(model.state == .connected ? model.summary : "Terminal")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Disconnect", role: .destructive) { close() }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            ZStack {
                TerminalScreen(model: model)
                    .opacity(model.state == .connected ? 1 : 0.35)
                    .disabled(model.state != .connected)
                overlay
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    @ViewBuilder
    private var overlay: some View {
        switch model.state {
        case .connected: EmptyView()
        case .connecting:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Opening a terminal on \(model.host.name)…")
            }
        case .ended(let reason):
            VStack(spacing: 14) {
                Text(reason).multilineTextAlignment(.center).frame(maxWidth: 320)
                HStack(spacing: 12) {
                    if model.canRetry { Button("Reconnect") { model.start() }.buttonStyle(.borderedProminent) }
                    Button("Close") { close() }.buttonStyle(.bordered)
                }
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func close() {
        model.stop()
        dismiss()
    }
}
