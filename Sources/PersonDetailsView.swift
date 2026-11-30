import SwiftUI

/// A number on the preview links each estimate to its person in a group photo.
struct PersonMarkers: View {
    let people: [PersonDetail]

    var body: some View {
        GeometryReader { geometry in
            ForEach(people, id: \.index) { person in
                let box = person.faceBox ?? person.box
                if box.count == 4 {
                    let midX = CGFloat(box[0] + box[2] / 2) * geometry.size.width
                    let topY = CGFloat(1 - box[1] - box[3]) * geometry.size.height
                    Text(verbatim: String(person.index))
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .foregroundStyle(.white).background(.black.opacity(0.8), in: Capsule())
                        .position(x: max(10, min(geometry.size.width - 10, midX)),
                                  y: max(10, min(geometry.size.height - 10, topY)))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PersonDetailsPanel: View {
    let frame: FrameRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Person estimates · Frame \(frame.index)").font(.subheadline.bold())
            if frame.adult?.blocksFrame == true {
                Text("Skipped on this fully blocked frame.").foregroundStyle(.secondary)
            } else if let people = frame.personDetails {
                if people.isEmpty {
                    Text(frame.personDetailsError ?? "No people detected.").foregroundStyle(.secondary)
                } else {
                    ForEach(people, id: \.index) { person in
                        VStack(alignment: .leading, spacing: 3) {
                            if people.count > 1 { Text("Person \(person.index)").bold() }
                            LabeledContent("Age group", value: person.ageGroup)
                            LabeledContent("Appearance", value: person.presentation)
                            if let reason = person.reason { Text(reason).foregroundStyle(.secondary) }
                        }.accessibilityElement(children: .combine)
                    }
                    if let error = frame.personDetailsError { Text(error).foregroundStyle(.secondary) }
                }
            } else {
                Text(frame.personDetailsError ?? "Estimates unavailable for this frame.").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
