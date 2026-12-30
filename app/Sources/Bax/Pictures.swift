import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct Picture: Identifiable, Equatable {
    static let limit = 8

    let id = UUID()
    let path: String
    let file: String?

    init?(file: URL) {
        guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true,
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let path = Self.save(source) else { return nil }
        self.path = path
        self.file = file.path
    }

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let path = Self.save(source) else { return nil }
        self.path = path
        file = nil
    }

    var params: [String: Any] {
        var params: [String: Any] = ["path": path]
        if let file { params["file"] = file }
        return params
    }

    func discard() {
        try? FileManager.default.removeItem(atPath: path)
    }

    private static func save(_ source: CGImageSource) -> String? {
        guard let image = scaled(source, to: 2000), let flat = flattened(image) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "bax-pictures")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(UUID().uuidString).jpg")
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, flat, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(target) ? url.path : nil
    }

    private static func scaled(_ source: CGImageSource, to side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    private static func flattened(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.draw(image, in: box)
        return context.makeImage()
    }

    private static let previews = NSCache<NSString, NSImage>()

    static func preview(_ path: String) -> NSImage? {
        if let known = previews.object(forKey: path as NSString) { return known }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = scaled(source, to: 560) else { return nil }
        let preview = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        previews.setObject(preview, forKey: path as NSString)
        return preview
    }
}

struct Outgoing: Equatable {
    var text = ""
    var pictures: [Picture] = []
    var research = false
    var making: Making?
    var context = ""
    var snippets: [Snippet] = []

    var isEmpty: Bool { text.isEmpty && pictures.isEmpty }

    var label: String {
        if !text.isEmpty { return text }
        return pictures.count == 1 ? "Picture" : "\(pictures.count) pictures"
    }
}

struct PictureTile: View {
    let path: String
    let size: CGSize
    var radius: CGFloat = 12

    var body: some View {
        ZStack {
            Theme.code
            if let preview = Picture.preview(path) {
                Image(nsImage: preview).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: radius))
        .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border) }
        .contentShape(.rect(cornerRadius: radius))
    }
}

struct PictureStrip: View {
    let pictures: [Picture]
    let remove: (Picture) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(pictures.enumerated()), id: \.element.id) { index, picture in
                    PictureTile(path: picture.path, size: CGSize(width: 64, height: 64))
                        .help(picture.file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Pasted picture")
                        .accessibilityElement()
                        .accessibilityLabel("Picture \(index + 1)")
                        .overlay(alignment: .topTrailing) {
                            Button { remove(picture) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 18, height: 18)
                                    .background(.black.opacity(0.65), in: .circle)
                                    .padding(4)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help("Remove")
                            .accessibilityLabel("Remove picture \(index + 1)")
                        }
                }
            }
        }
        .scrollIndicators(.never)
    }
}

struct SentPictures: View {
    let paths: [String]

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(Array(stride(from: 0, to: paths.count, by: 3)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(start..<min(start + 3, paths.count), id: \.self) { index in
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: paths[index])) } label: {
                            PictureTile(path: paths[index], size: size(paths[index]), radius: 14)
                        }
                        .buttonStyle(.plain)
                        .help("Open the picture")
                        .accessibilityLabel("Picture \(index + 1)")
                    }
                }
            }
        }
    }

    private func size(_ path: String) -> CGSize {
        guard paths.count == 1 else { return CGSize(width: 110, height: 110) }
        guard let real = Picture.preview(path)?.size, real.width > 0, real.height > 0 else { return CGSize(width: 110, height: 110) }
        let scale = min(280 / real.width, 220 / real.height, 1)
        return CGSize(width: max(real.width * scale, 56), height: max(real.height * scale, 56))
    }
}
