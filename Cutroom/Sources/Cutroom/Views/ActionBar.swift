import SwiftUI

/// Top of the episode view, left to right in the order of the work: Cut, Polish, Review, Schedule.
struct ActionBar: View {
    @Environment(AppState.self) private var app
    @Bindable var session: EpisodeSession
    @State private var askPolish = false

    private var busy: Bool { app.job?.running ?? false }
    private var pipeline: EpisodePipeline { EpisodePipeline(app: app, session: session) }

    /// "scheduled" / "posted" from the backlog, for posts made outside the app.
    private var backlogStatus: String? {
        let s = app.episodes.first { $0.name == session.name }?.status
        return s == "scheduled" || s == "posted" ? s : nil
    }

    var body: some View {
        @Bindable var app = app
        HStack(alignment: .center, spacing: 12) {
            Text(session.name).font(.headline).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 240, alignment: .leading)

            HStack(spacing: 2) {
                tab(.cut, "Cut", icon: "scissors", tint: nil, help: "Your cut (⌘1)")
                tab(.review, "Review", icon: reviewIcon, tint: reviewTint, help: reviewHelp)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
            .fixedSize()

            primary("Polish", on: session.reviewState != .ready) { askPolish = true }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .help("Claude fills in the lanes, finishes the edit and renders it (⇧⌘P)")
                .disabled(busy || session.pieces.isEmpty)

            if backlogStatus == "posted" {
                Label("Posted", systemImage: "checkmark.circle.fill").foregroundStyle(.green).fixedSize()
            } else if let d = session.scheduledFor {
                Label(PostPlan.display(d), systemImage: "calendar.badge.checkmark")
                    .foregroundStyle(.green).fixedSize().help("Scheduled in Buffer")
            } else if let s = backlogStatus {
                Label(s.capitalized, systemImage: "calendar.badge.checkmark").foregroundStyle(.green).lineLimit(1)
            } else {
                primary("Schedule", on: session.reviewState == .ready) { pipeline.planPost() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .help(session.reviewState == .ready
                          ? "Claude suggests a caption and time; you approve before anything is posted (⇧⌘S)"
                          : "Polish the cut first")
                    .disabled(busy || session.reviewState != .ready)
            }

            Spacer(minLength: 0)
            if let job = app.job {
                JobStatus(job: job).frame(minWidth: job.running ? 120 : 0, maxWidth: 220)
            }

            Toggle(isOn: $app.showLog) { Image(systemName: "text.alignleft") }
                .toggleStyle(.button)
                .help("Show the log")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .sheet(isPresented: $askPolish) {
            PolishSheet(session: session) { pipeline.polish(instructions: $0) }
        }
    }

    /// The next step in the sequence stands out.
    @ViewBuilder private func primary(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        if on { Button(title, action: action).buttonStyle(.borderedProminent) } else { Button(title, action: action) }
    }

    private func tab(_ mode: EpisodeSession.Mode, _ title: String, icon: String, tint: Color?, help: String) -> some View {
        let on = session.mode == mode
        return Button { session.mode = mode } label: {
            Label(title, systemImage: icon)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .foregroundStyle(tint ?? .primary)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill((tint ?? .primary).opacity(on ? 0.25 : tint == nil ? 0 : 0.1)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var reviewTint: Color? {
        switch session.reviewState {
        case .none: return nil
        case .ready: return .green
        case .stale: return .yellow
        }
    }

    private var reviewIcon: String {
        switch session.reviewState {
        case .none: return "play.rectangle"
        case .ready: return "checkmark.circle.fill"
        case .stale: return "exclamationmark.circle.fill"
        }
    }

    private var reviewHelp: String {
        switch session.reviewState {
        case .none: return "Nothing rendered yet (⌘2)"
        case .ready: return "Ready to review (⌘2)"
        case .stale: return "You changed the cut since this render (⌘2)"
        }
    }
}

/// Asked when Polish is clicked: what's about to happen, and anything to add.
private struct PolishSheet: View {
    let session: EpisodeSession
    let go: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var requests: String {
        let open = session.overlays.filter(\.isRequest)
        let p = open.filter(\.isPicture).count, b = open.count - p
        let parts = [p > 0 ? "\(p) picture\(p == 1 ? "" : "s")" : nil, b > 0 ? "\(b) b-roll clip\(b == 1 ? "" : "s")" : nil]
            .compactMap { $0 }
        return parts.isEmpty ? "" : "Claude will fill in the \(parts.joined(separator: " and ")) you asked for. "
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Polish this cut").font(.title3.bold())
            Text(requests + "It adds what's missing, then renders the video. Your timing stays as it is.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ReviewState.hasUnusedNotes(session.ws, session.name) {
                Label("Your earlier instructions weren't used yet. They'll be included.", systemImage: "note.text")
                    .font(.callout)
            }
            Text("Any extra instructions?")
            TextField("Optional", text: $text, axis: .vertical).lineLimit(4...8).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Polish") { dismiss(); go(text) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// The current job's stage, progress bar and Cancel.
private struct JobStatus: View {
    let job: Job

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.stage.isEmpty ? job.title : job.stage)
                    .font(.caption).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(job.failed ? .red : .secondary)
                if job.running {
                    if let p = job.progress { ProgressView(value: p) } else { ProgressView().progressViewStyle(.linear) }
                }
            }
            if job.running {
                Button("Cancel") {
                    job.append("Cancelled.")
                    job.cancel()
                }
                .controlSize(.small)
            }
        }
    }
}
