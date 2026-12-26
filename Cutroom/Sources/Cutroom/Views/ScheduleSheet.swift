import SwiftUI

/// Claude's proposed post. Nothing goes to Buffer until the caption and time are approved here.
struct ScheduleSheet: View {
    let plan: PostPlan
    let approve: (String, Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var caption: String
    @State private var when: Date

    init(plan: PostPlan, approve: @escaping (String, Date) -> Void) {
        self.plan = plan
        self.approve = approve
        _caption = State(initialValue: plan.captions.first ?? "")
        _when = State(initialValue: plan.when ?? Date().addingTimeInterval(86400))
    }

    private var text: String { caption.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Schedule \(plan.episode)").font(.title3.bold())
            Text("Caption").font(.headline)
            ForEach(plan.captions, id: \.self) { c in
                Button { caption = c } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: caption == c ? "largecircle.fill.circle" : "circle")
                        Text(c).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            TextField("Write your own", text: $caption, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
            DatePicker("Goes out (\(PostPlan.zoneName))", selection: $when).font(.headline)
                .environment(\.timeZone, PostPlan.zone)
            if !plan.why.isEmpty { Text(plan.why).font(.callout).foregroundStyle(.secondary) }
            if !plan.upcoming.isEmpty {
                Text("Posts around it").font(.headline)
                ForEach(plan.upcoming) { u in
                    HStack {
                        Text(u.what)
                        Spacer()
                        Text(u.when.map(PostPlan.display) ?? "").foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            Text("Make sure you may use every picture in the video. Where Claude found them: 02_work/\(plan.episode)/img/SOURCES.md")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Schedule") { dismiss(); approve(text, when) }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty || when < Date().addingTimeInterval(600))
                    .help("The time has to be at least 10 minutes from now")
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
