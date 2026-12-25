import AppKit
import SwiftUI

/// Bottom drawer with the current job's log: monospaced, follows the end while the job runs.
struct LogDrawer: View {
    @Environment(AppState.self) private var app
    let job: Job

    private var status: String {
        if job.running { return "running" }
        if job.failed { return "failed (exit \(job.exitCode.map(String.init) ?? "?"))" }
        return "done"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(job.title).font(.headline)
                Text(status).font(.caption)
                    .foregroundStyle(job.failed ? .red : .secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.log.joined(separator: "\n"), forType: .string)
                }
                Button { app.showLog = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Close the log")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(job.log.enumerated()), id: \.offset) { i, line in
                            Text(line).id(i)
                        }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .onChange(of: job.log.count) { _, n in
                    if job.running, n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
                }
                .onAppear { if !job.log.isEmpty { proxy.scrollTo(job.log.count - 1, anchor: .bottom) } }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
