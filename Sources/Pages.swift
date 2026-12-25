import SwiftUI

/// Buttons beside the notch that switch what the island shows.
struct TabStrip: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        HStack(spacing: 2) {
            tab("Spotify", "music.note", .music)
            tab("Calendar", "calendar", .calendar)
            tab("Timer", "timer", .timer)
            Spacer()
            tab("Shelf", "tray", .shelf)
            Button(action: model.callSiri) { SiriOrb(size: 16).frame(width: 34, height: 24).contentShape(Rectangle()) }
                .buttonStyle(PressStyle()).accessibilityLabel("Ask Siri").help("Ask Siri")
        }.padding(.horizontal, 14)
    }

    private func tab(_ label: String, _ icon: String, _ page: IslandPage) -> some View {
        let selected = model.filesIncoming ? page == .shelf : model.page == page
        return Button { model.page = page } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 22)
                .background(.white.opacity(selected ? 0.22 : 0), in: Capsule())
                .opacity(selected ? 1 : 0.7)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityLabel(label).help(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SiriOrb: View {
    let size: CGFloat
    var spinning = false
    @State private var turned = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Circle()
            .fill(AngularGradient(colors: [.cyan, .blue, .purple, .pink, .orange, .cyan], center: .center))
            .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.85), .clear], center: .center, startRadius: 0, endRadius: size * 0.42)))
            .rotationEffect(.degrees(turned ? 360 : 0))
            .frame(width: size, height: size)
            .onAppear {
                guard spinning, !reduceMotion else { return }
                withAnimation(.linear(duration: 2.5).repeatForever(autoreverses: false)) { turned = true }
            }
    }
}

struct CalendarPanel: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        let now = Date()
        HStack(alignment: .center, spacing: 18) {
            VStack(spacing: 0) {
                Text(now.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Color(red: 1, green: 0.42, blue: 0.38))
                Text(now.formatted(.dateTime.day())).font(.system(size: 38, weight: .semibold))
                Text(now.formatted(.dateTime.month(.abbreviated))).font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
            }.frame(width: 58)
            if !model.calendarAllowed {
                message("See your next events here") {
                    Button("Allow Calendar", action: model.allowCalendar)
                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(.white.opacity(0.18), in: Capsule())
                }
            } else if model.events.isEmpty {
                message("Nothing today or tomorrow") { EmptyView() }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.events.prefix(3)) { event in
                        HStack(spacing: 8) {
                            Capsule().fill(event.color).frame(width: 3, height: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(event.when(now: now)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.82))
                            }
                            if event.link != nil, event.start <= now + 900 {
                                Spacer(minLength: 8)
                                JoinButton(event: event, small: true, action: model.joinMeeting)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: model.openCalendar)
        .help("Open Calendar")
    }

    private func message(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text).font(.system(size: 14, weight: .semibold))
            action()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
