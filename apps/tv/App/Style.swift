import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

extension Color {
    static let llInk = Color(red: 0.055, green: 0.165, blue: 0.133)
    static let llLime = Color(red: 0.714, green: 0.949, blue: 0.227)
    static let llEmerald = Color(red: 0.098, green: 0.765, blue: 0.49)
    static let llTeal = Color(red: 0.043, green: 0.624, blue: 0.769)
    static let llLeaf = Color(red: 1, green: 0.882, blue: 0.302)
}

struct BotanicalBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.llInk, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.llEmerald.opacity(0.16)).frame(width: 900).blur(radius: 100).offset(x: 700, y: -380)
            Circle().fill(Color.llTeal.opacity(0.14)).frame(width: 700).blur(radius: 110).offset(x: -650, y: 420)
        }
        .ignoresSafeArea()
    }
}

struct GlassPanel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            }
    }
}

struct ProjectCard: View {
    let project: TVProject
    @FocusState private var focused: Bool

    var body: some View {
        NavigationLink(value: project) {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .topLeading) {
                    RemoteImage(url: project.firstImage?.url, token: nil)
                        .frame(height: 250)
                        .clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
                    HStack {
                        Label(project.stage.title, systemImage: "circle.fill")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(.black.opacity(0.58), in: Capsule())
                        Spacer()
                        if project.isUnread {
                            Circle().fill(Color.blue).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                    .padding(18)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(project.name).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(project.clientName).foregroundStyle(.secondary).lineLimit(1)
                    if !project.address.isEmpty {
                        Label(project.address, systemImage: "mappin").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding([.horizontal, .bottom], 24)
            }
            .frame(width: 530, height: 385)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.card)
        .hoverEffect(.highlight)
        .focusable()
        .focused($focused)
        .scaleEffect(focused ? 1.035 : 1)
        .animation(.spring(response: 0.32, dampingFraction: 0.75), value: focused)
    }
}

struct RemoteImage: View {
    let url: URL?
    let token: String?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed || url == nil {
                ZStack {
                    LinearGradient(colors: [Color.llEmerald.opacity(0.45), Color.llInk], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "leaf.circle.fill").font(.system(size: 90)).foregroundStyle(Color.llLeaf.opacity(0.65))
                }
            } else {
                Rectangle().fill(.white.opacity(0.06))
                    .overlay(ProgressView().tint(.llLime))
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { failed = true; return }
        var request = URLRequest(url: url)
        if let token { request.setValue("Firebase \(token)", forHTTPHeaderField: "Authorization") }
        request.cachePolicy = .returnCacheDataElseLoad
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let decoded = downsample(data, maximumPixels: 8_000_000) else {
                failed = true; return
            }
            await MainActor.run { image = decoded }
        } catch { await MainActor.run { failed = true } }
    }

    private func downsample(_ data: Data, maximumPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return UIImage(data: data)
        }
        let scale = min(1, sqrt(Double(maximumPixels) / Double(width * height)))
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: Int(Double(max(width, height)) * scale)] as CFDictionary
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return UIImage(data: data) }
        return UIImage(cgImage: thumbnail)
    }
}

struct QRCodeView: View {
    let text: String
    var size: CGFloat = 260
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
            } else {
                ProgressView()
            }
        }
        .frame(width: size, height: size)
        .padding(16)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
        .onAppear { image = makeQR(text) }
    }

    static func makeImage(from text: String) -> UIImage? { QRCodeView(text: "").makeQR(text) }

    private func makeQR(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "H"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct KPI: View {
    let value: String
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        GlassPanel {
            HStack(spacing: 20) {
                Image(systemName: symbol).font(.title2).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(value).font(.title.weight(.bold)).monospacedDigit()
                    Text(title).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(width: 300)
        }
    }
}
