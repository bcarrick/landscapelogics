import LLTVCore
import SwiftUI
import UIKit

/// Synchronized 10-foot Split View pairing Client Requirements and AI-sorted Walk & Talk
/// Field Site Visit Briefs (`VisitNotes.parse`) directly with their numbered site photos (`Photo 1`, `Photo 3`, ...).
struct FieldBriefSplitView: View {
    @Environment(TVAppStore.self) private var store
    let project: CloudProjectRecord

    @State private var selectedPhotoNumber: Int = 1
    @State private var selectedSummaryIndex: Int = 0

    private var doc: ProjectDocument? { store.loadedDocuments[project.id] }
    private var client: ClientRecord? { store.client(for: project) }
    private var summaries: [FieldSummary] { store.loadedFieldSummaries[project.id] ?? [] }
    private var fieldPhotos: [(number: Int, id: String, data: Data)] { store.loadedFieldPhotos[project.id] ?? [] }

    private var requirements: String {
        let clientReq = (client?.requirements ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !clientReq.isEmpty { return clientReq }
        return doc?.requirementsText ?? ""
    }

    private var activeSummary: FieldSummary? {
        guard summaries.indices.contains(selectedSummaryIndex) else { return summaries.first }
        return summaries[selectedSummaryIndex]
    }

    private var parsedSections: [VisitNotes.Section] {
        guard let text = activeSummary?.text, !text.isEmpty else { return [] }
        return VisitNotes.parse(text)
    }

    var body: some View {
        HStack(spacing: 36) {
            // Left Pane: Requirements + AI-Sorted Walk & Talk Brief
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !requirements.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("CLIENT REQUIREMENTS", systemImage: "checklist")
                                .font(.system(size: 16, weight: .bold))
                                .tracking(1.6)
                                .foregroundStyle(BotanicalTheme.lime)
                            Text(requirements)
                                .font(.system(size: 21))
                                .foregroundStyle(BotanicalTheme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(26)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .botanicalGlass(cornerRadius: 24)
                    }

                    if summaries.count > 1 {
                        HStack(spacing: 12) {
                            ForEach(Array(summaries.enumerated()), id: \.element.id) { idx, sum in
                                Button {
                                    selectedSummaryIndex = idx
                                } label: {
                                    Text(sum.reviewedAt.map { "Visit \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Brief \(idx + 1)")
                                        .font(.system(size: 18, weight: .semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(selectedSummaryIndex == idx ? BotanicalTheme.emerald : BotanicalTheme.surfaceRaised)
                            }
                        }
                    }

                    if !parsedSections.isEmpty {
                        ForEach(parsedSections) { section in
                            VStack(alignment: .leading, spacing: 14) {
                                Text((section.heading.isEmpty ? "Field Notes" : section.heading).uppercased())
                                    .font(.system(size: 16, weight: .bold))
                                    .tracking(1.5)
                                    .foregroundStyle(headingColor(section.heading))

                                ForEach(section.lines) { line in
                                    Button {
                                        if let firstPhoto = line.photos.first {
                                            withAnimation(.spring(response: 0.3)) {
                                                selectedPhotoNumber = firstPhoto
                                            }
                                        }
                                    } label: {
                                        HStack(alignment: .top, spacing: 14) {
                                            Circle()
                                                .fill(headingColor(section.heading))
                                                .frame(width: 8, height: 8)
                                                .padding(.top, 10)
                                            VStack(alignment: .leading, spacing: 8) {
                                                Text(line.text)
                                                    .font(.system(size: 21, weight: .medium))
                                                    .foregroundStyle(BotanicalTheme.textPrimary)
                                                    .multilineTextAlignment(.leading)
                                                if !line.photos.isEmpty {
                                                    HStack(spacing: 10) {
                                                        ForEach(line.photos, id: \.self) { num in
                                                            let isActive = selectedPhotoNumber == num
                                                            Label("Photo #\(num)", systemImage: "camera.fill")
                                                                .font(.system(size: 16, weight: .bold))
                                                                .foregroundStyle(isActive ? BotanicalTheme.botanicalInk : BotanicalTheme.lime)
                                                                .padding(.horizontal, 12)
                                                                .padding(.vertical, 5)
                                                                .background(
                                                                    Capsule().fill(isActive ? BotanicalTheme.lime : BotanicalTheme.botanicalInk)
                                                                )
                                                        }
                                                    }
                                                }
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .padding(16)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .fill(
                                                    line.photos.contains(selectedPhotoNumber)
                                                        ? BotanicalTheme.accentFill.opacity(0.45)
                                                        : BotanicalTheme.surfaceRaised.opacity(0.55)
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .hoverEffect(.highlight)
                                }
                            }
                            .padding(24)
                            .botanicalGlass(cornerRadius: 24)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("WALK & TALK FIELD BRIEF", systemImage: "figure.walk")
                                .font(.system(size: 17, weight: .bold))
                                .tracking(1.5)
                                .foregroundStyle(BotanicalTheme.sageAccent)
                            Text("No reviewed Field site visit brief is attached to this project yet. Record and review a walk-and-talk summary in Landscape Logics Field on iPhone or Android and it will sync here automatically.")
                                .font(.system(size: 21))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                        }
                        .padding(28)
                        .botanicalGlass(cornerRadius: 24)
                    }

                    // Internal project notes — strictly hidden when Client Presentation Mode is ON!
                    if let privateNotes = store.presentationFilter.visibleNotes(
                        projectNotes: doc?.info.notes ?? "",
                        clientNotes: client?.notes ?? ""
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("INTERNAL DESIGNER NOTES (HIDDEN IN CLIENT MODE)", systemImage: "lock.fill")
                                .font(.system(size: 15, weight: .bold))
                                .tracking(1.4)
                                .foregroundStyle(BotanicalTheme.warningAmber)
                            Text(privateNotes)
                                .font(.system(size: 19))
                                .foregroundStyle(BotanicalTheme.textSecondary)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .botanicalGlass(cornerRadius: 24, tint: Color(hex: "#252016"))
                    }
                }
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)

            // Right Pane: Synchronized Numbered Site Photo Viewer
            VStack(spacing: 20) {
                HStack {
                    Text("SYNCHRONIZED SITE PHOTOS")
                        .font(.system(size: 17, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(BotanicalTheme.lime)
                    Spacer()
                    if !fieldPhotos.isEmpty {
                        Text("Photo #\(selectedPhotoNumber) of \(fieldPhotos.count)")
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .foregroundStyle(BotanicalTheme.textPrimary)
                    }
                }

                if let activePhoto = fieldPhotos.first(where: { $0.number == selectedPhotoNumber }) ?? fieldPhotos.first {
                    ZStack(alignment: .bottomLeading) {
                        if let uiImage = TVImageCache.downsample(data: activePhoto.data, maxPixelSize: 1920) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(maxWidth: .infinity, maxHeight: 500)
                                .clipped()
                        }
                        Text("SITE PHOTO #\(activePhoto.number)  ·  ID \(activePhoto.id)")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.68), in: Capsule())
                            .padding(22)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(BotanicalTheme.border, lineWidth: 1.5))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(fieldPhotos, id: \.id) { photo in
                                Button {
                                    withAnimation(.spring(response: 0.25)) {
                                        selectedPhotoNumber = photo.number
                                    }
                                } label: {
                                    ZStack(alignment: .topLeading) {
                                        if let thumb = TVImageCache.downsample(data: photo.data, maxPixelSize: 320) {
                                            Image(uiImage: thumb)
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(width: 175, height: 112)
                                                .clipped()
                                        }
                                        Text("#\(photo.number)")
                                            .font(.system(size: 17, weight: .heavy))
                                            .foregroundStyle(BotanicalTheme.botanicalInk)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(BotanicalTheme.lime, in: Capsule())
                                            .padding(8)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(photo.number == activePhoto.number ? BotanicalTheme.lime : .clear, lineWidth: 3)
                                    )
                                }
                                .buttonStyle(.card)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                } else {
                    VStack(spacing: 18) {
                        CachedProjectImageView(
                            dataURL: project.meta.thumb,
                            remoteURL: nil,
                            rawData: nil,
                            authHeader: nil,
                            cacheKey: "brief-fallback-\(project.id)",
                            maxPixelSize: 1200,
                            fallbackTitle: project.meta.name
                        )
                        .frame(height: 440)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

                        Text("Numbered Field site photos appear here automatically when this project is linked to a Field Visit package.")
                            .font(.system(size: 19))
                            .foregroundStyle(BotanicalTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                Spacer()
            }
            .frame(width: 720)
        }
        .padding(.horizontal, BotanicalTheme.tvHorizontalPadding)
        .padding(.vertical, 24)
    }

    private func headingColor(_ heading: String) -> Color {
        switch heading.lowercased() {
        case "client wishes": BotanicalTheme.lime
        case "problems on site": BotanicalTheme.warningAmber
        case "keep as is": BotanicalTheme.approvalMint
        case "measurements": BotanicalTheme.unreadBlue
        case "open questions": Color(hex: "#F8BCE9")
        default: BotanicalTheme.sageAccent
        }
    }
}
