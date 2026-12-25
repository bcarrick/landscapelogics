import SwiftUI
import UIKit

struct FieldBriefView: View {
    @EnvironmentObject private var model: AppModel
    var project: LoadedProject
    @State private var selectedPhoto = 1

    var briefText: String {
        project.summaries.first?.text
            ?? (project.json["crm"] as? [String: Any])?["requirements"] as? String
            ?? project.client?.requirements
            ?? ""
    }

    var requirements: String {
        project.client?.requirements
            ?? (project.json["crm"] as? [String: Any])?["requirements"] as? String
            ?? ""
    }

    var photoIds: [String] {
        project.photos.filter(\.before).map(\.id)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !model.presentationMode {
                        Text("Field walk & talk").font(.largeTitle.weight(.bold))
                    } else {
                        Text("Site visit brief").font(.largeTitle.weight(.bold))
                    }
                    if !requirements.isEmpty {
                        Text("Client requirements").font(.title2.weight(.semibold))
                        Text(requirements).font(.title3)
                    }
                    ForEach(Array(VisitNotes.parse(briefText).enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 10) {
                            if !section.heading.isEmpty {
                                Text(section.heading).font(.title3.weight(.bold)).foregroundStyle(BrandTheme.lime)
                            }
                            ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                                Button {
                                    if let n = line.photos.first { selectedPhoto = n }
                                } label: {
                                    HStack(alignment: .top) {
                                        Text(line.text).font(.title3).multilineTextAlignment(.leading)
                                        Spacer()
                                        ForEach(line.photos, id: \.self) { n in
                                            Text("Photo \(n)")
                                                .font(.caption.weight(.bold))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(BrandTheme.unread, in: Capsule())
                                        }
                                    }
                                }
                                .buttonStyle(FocusCardButtonStyle())
                            }
                        }
                    }
                    if briefText.isEmpty {
                        Text("No Field brief is saved on this project yet. Open a Field visit on the phone, then return here.")
                            .foregroundStyle(BrandTheme.mist)
                    }
                }
            }
            photoPane
                .frame(width: 720)
        }
    }

    private var photoPane: some View {
        let photos = project.photos.filter(\.before)
        let index = max(0, min(photos.count - 1, selectedPhoto - 1))
        return VStack(alignment: .leading, spacing: 12) {
            Text("Photo \(photos.isEmpty ? 0 : index + 1) of \(photos.count)")
                .font(.headline)
            if photos.indices.contains(index), let data = photos[index].data, let image = downsample(data, maxPixel: 1920) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else {
                BrandTheme.inkSoft.overlay { Text("No numbered site photo") }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            HStack {
                Button("Previous") { selectedPhoto = max(1, selectedPhoto - 1) }
                Button("Next") { selectedPhoto = min(max(photos.count, 1), selectedPhoto + 1) }
            }
        }
    }
}
