import AppKit
import SwiftUI

/// The open island's surface: dark glass that fades to black where it meets the notch.
struct GlassSurface: View {
    let radius: CGFloat
    let notchHeight: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
        if reduceTransparency {
            shape.fill(.black)
        } else {
            ZStack {
                // Reaches past the top of the screen so only the bottom corners show.
                GlassMaterial(radius: radius).padding(.top, -radius * 2)
                GeometryReader { geo in
                    let edge = min(notchHeight / max(geo.size.height, 1), 1)
                    LinearGradient(stops: [.init(color: .black.opacity(0.75), location: 0),
                                           .init(color: .black.opacity(0.32), location: edge),
                                           .init(color: .black.opacity(0.12), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }.clipShape(shape)
                // Light catching the lower rim.
                shape.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.2), .white.opacity(0.6)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
        }
    }
}

/// Liquid Glass on macOS 26. The class is looked up by name because the
/// installed SDK is older than the system; earlier systems get a blur.
private struct GlassMaterial: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if let type = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = type.init(frame: .zero)
            if glass.responds(to: NSSelectorFromString("setTintColor:")) {
                glass.setValue(NSColor.black.withAlphaComponent(0.08), forKey: "tintColor")
            }
            return glass
        }
        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.masksToBounds = true
        return blur
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.appearance = NSAppearance(named: .darkAqua)
        if view is NSVisualEffectView {
            view.layer?.cornerRadius = radius
        } else if view.responds(to: NSSelectorFromString("setCornerRadius:")) {
            view.setValue(radius, forKey: "cornerRadius")
        }
    }
}
