import AppKit
import SwiftUI

/// The logo: the black island, with music playing, inside a ring of glass.
struct IconView: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.36), Color(red: 0.86, green: 0.36, blue: 0.66), Color(red: 0.28, green: 0.3, blue: 0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 6))
                .frame(width: 716, height: 372)
                .shadow(color: .black.opacity(0.25), radius: 36, y: 22)
            Capsule().fill(.black).frame(width: 612, height: 268)
            HStack {
                Circle()
                    .fill(AngularGradient(colors: [.cyan, .blue, .purple, .pink, .orange, .cyan], center: .center))
                    .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.85), .clear], center: .center, startRadius: 0, endRadius: 62)))
                    .frame(width: 148, height: 148)
                Spacer()
                HStack(spacing: 20) {
                    ForEach([64, 136, 92, 148] as [CGFloat], id: \.self) { Capsule().fill(.white).frame(width: 30, height: $0) }
                }
            }
            .padding(.leading, 60).padding(.trailing, 76).frame(width: 612)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 186, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 14, y: 10)
        .frame(width: 1024, height: 1024)
    }
}

/// Saves AppIcon.icns, docs/icon.png and a sheet of sizes to look over.
@MainActor func makeIcon() {
    guard let master = ImageRenderer(content: IconView()).cgImage else { return print("icon failed") }
    let set = URL(fileURLWithPath: "build/AppIcon.iconset")
    try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: "docs", withIntermediateDirectories: true)
    func resized(_ side: Int) -> CGImage {
        let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        c.draw(master, in: CGRect(x: 0, y: 0, width: side, height: side))
        return c.makeImage()!
    }
    func save(_ image: CGImage, _ url: URL) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
    for size in [16, 32, 128, 256, 512] {
        save(resized(size), set.appending(path: "icon_\(size)x\(size).png"))
        save(resized(size * 2), set.appending(path: "icon_\(size)x\(size)@2x.png"))
    }
    save(resized(256), URL(fileURLWithPath: "docs/icon.png"))
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    p.arguments = ["-c", "icns", set.path, "-o", "AppIcon.icns"]
    try? p.run(); p.waitUntilExit()
    let sheet = ImageRenderer(content: HStack(spacing: 0) {
        ForEach([Color.white, Color(white: 0.13)], id: \.self) { back in
            HStack(alignment: .bottom, spacing: 24) {
                ForEach([512, 128, 64, 32, 16], id: \.self) { Image(decorative: resized($0), scale: 1) }
            }.padding(20).background(back)
        }
    })
    if let image = sheet.cgImage { save(image, URL(fileURLWithPath: "build/icon-sizes.png")) }
    print("iconutil exit", p.terminationStatus)
}
