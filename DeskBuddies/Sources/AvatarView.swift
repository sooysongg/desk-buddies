import SwiftUI

/// One desk buddy, made from the person's Memoji. Props (laptop, headphones,
/// waving hand) are placed using the detected face. If they added Apple's
/// "behind the computer" sticker, it is used at the desk instead of our laptop.
struct AvatarView: View {
    @ObservedObject var member: Member
    let size: CGFloat
    var animated = true
    /// Fixed moment used when not animating (Dock icon, previews).
    var stillTime: Double = 0.3

    private enum Laptop { case none, open, closed }
    private static let lidHeight: CGFloat = 0.36

    /// Everything is still: states switch without motion.
    private let t: Double = 0.9

    var body: some View {
        ZStack(alignment: .bottom) {
            if showsFigure {
                figure.offset(y: figureOffset)
            }
            switch laptop {
            case .open:
                if let apple = member.avatars[.deskLaptop] {
                    Image(nsImage: apple).resizable().interpolation(.high).frame(width: size, height: size)
                } else {
                    LaptopLid(size: size)
                }
            case .closed:
                if let apple = member.avatars[.deskLaptop] {
                    // Apple's laptop folded flat.
                    Image(nsImage: apple).resizable().interpolation(.high).frame(width: size, height: size)
                        .scaleEffect(x: 1, y: 0.14, anchor: .bottom)
                        .padding(.bottom, size * 0.03)
                } else {
                    ClosedLaptop(size: size)
                }
            case .none: EmptyView()
            }
        }
        .frame(width: size, height: size, alignment: .bottom)
        .mask { Rectangle().padding(.top, -size * 0.12) } // clip the bottom (peek), allow a little overflow at the top (headphones)
        .overlay(alignment: .topTrailing) {
            if let badge = statusBadge {
                Text(badge).font(.system(size: size * 0.24))
                    .offset(x: size * 0.04, y: -size * 0.02)
            }
        }
        .opacity(member.presence == .offline && member.gesture == nil ? 0.6 : 1)
        .transaction { $0.animation = nil }
    }

    // MARK: Figure: the Memoji plus props placed on it

    private var figure: some View {
        let r = faceRect
        return ZStack(alignment: .topLeading) {
            if let img = currentImage {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
            } else {
                Monogram(initials: member.initials, rect: r)
            }
            if showsHeadphones {
                Headphones(head: headRect)
            }
            if member.gesture == .wave, member.avatars[.wave] == nil {
                let head = headRect
                Text("👋")
                    .font(.system(size: size * 0.32))
                    .position(x: min(head.maxX + size * 0.07, size * 0.86), y: head.maxY - size * 0.04)
            }
        }
        .frame(width: size, height: size)
    }

    // MARK: Geometry

    /// Face in view points. Falls back to a typical Memoji layout.
    private var faceRect: CGRect {
        let f = (atDesk ? member.deskFace : member.face) ?? CGRect(x: 0.32, y: 0.26, width: 0.36, height: 0.36)
        return CGRect(x: f.minX * size, y: f.minY * size, width: f.width * size, height: f.height * size)
    }

    /// Head outline in view points (top of hair, sides at ear height).
    private var headRect: CGRect {
        let r = faceRect
        guard let img = currentImage else {
            return CGRect(x: r.minX - r.width * 0.1, y: r.minY - r.height * 0.3,
                          width: r.width * 1.2, height: r.height * 0.85)
        }
        let h = MemojiProcessor.head(in: img, face: atDesk ? member.deskFace : member.face)
        return CGRect(x: h.minX * size, y: h.minY * size, width: h.width * size, height: h.height * size)
    }

    private var lidTop: CGFloat { size * (1 - Self.lidHeight) - 1 }

    private var figureOffset: CGFloat {
        let r = faceRect
        if atDesk {
            // Sink behind Apple's laptop so only the top of the head shows.
            return member.gesture == .peek ? size * 0.22 : 0
        }
        if member.gesture == .peek {
            // Eyes just above the laptop edge.
            let eyes = r.minY + r.height * 0.42
            return lidTop - size * 0.06 - eyes
        }
        if laptop == .open {
            // Chin a little below the lid so the face rests behind the laptop.
            return min(max(lidTop + size * 0.06 - r.maxY, -size * 0.12), size * 0.18)
        }
        return 0
    }


    // MARK: State → picture and props

    /// Generated state images (animal buddies) win over drawn props.
    private var currentImage: NSImage? {
        let a = member.avatars
        if member.gesture == .wave, let w = a[.wave] { return w }
        if isListening, let m = a[.music] { return m }
        if atDesk, let d = a[.desk] { return d }
        return a[.base] ?? a[.desk]
    }

    /// At the desk (working, focus, wave, peek) with a "behind the computer" sticker.
    private var atDesk: Bool {
        member.avatars[.desk] != nil && showsFigure && baseLaptop == .open
    }

    /// Small sign in the corner: focus or meeting.
    private var statusBadge: String? {
        guard member.gesture == nil else { return nil }
        switch member.presence {
        case .focus: return "🌙"
        case .meeting: return "📅"
        default: return nil
        }
    }

    private var isListening: Bool {
        member.track != nil && (member.presence == .working || member.presence == .focus || member.presence == .meeting)
    }

    private var showsFigure: Bool {
        if member.gesture != nil { return true }
        switch member.presence {
        case .working, .focus, .meeting: return true
        case .away, .offline: return false
        }
    }

    private var laptop: Laptop { atDesk ? .none : baseLaptop }

    private var baseLaptop: Laptop {
        if member.gesture == .wave, member.avatars[.wave] != nil { return .none }
        if member.presence == .offline, member.gesture == nil { return .closed }
        return .open
    }

    private var showsHeadphones: Bool { isListening && member.avatars[.music] == nil }

}

// MARK: - Props

/// Over-ear headphones fitted to the head outline: cups on the sides at ear
/// height, band resting just above the hair.
struct Headphones: View {
    let head: CGRect

    var body: some View {
        let hw = head.width
        let cupW = hw * 0.19, cupH = hw * 0.34
        let cy = head.maxY
        let lx = head.minX + cupW * 0.15, rx = head.maxX - cupW * 0.15
        let start = cy - cupH * 0.4
        // A cubic's peak sits at 1/4 start + 3/4 control: put the peak just above the hair.
        let peak = head.minY - hw * 0.025
        let control = (peak - 0.25 * start) / 0.75
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: lx, y: start))
                p.addCurve(to: CGPoint(x: rx, y: start),
                           control1: CGPoint(x: lx - hw * 0.04, y: control),
                           control2: CGPoint(x: rx + hw * 0.04, y: control))
            }
            .stroke(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16)], startPoint: .top, endPoint: .bottom),
                    style: StrokeStyle(lineWidth: hw * 0.065, lineCap: .round))
            cup(w: cupW, h: cupH).position(x: lx, y: cy)
            cup(w: cupW, h: cupH).position(x: rx, y: cy)
        }
    }

    private func cup(w: CGFloat, h: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: w * 0.48, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Color(white: 0.46), Color(white: 0.14)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.stroke(Color.white.opacity(0.22), lineWidth: 0.6))
            .overlay(alignment: .top) {
                Capsule().fill(Color.white.opacity(0.25)).frame(width: w * 0.35, height: h * 0.12).padding(.top, h * 0.1)
            }
            .frame(width: w, height: h)
            .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
    }
}

/// Initials in a circle, for teammates without a Memoji.
struct Monogram: View {
    let initials: String
    let rect: CGRect

    var body: some View {
        let d = rect.width * 1.25
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.84), Color(white: 0.66)], startPoint: .top, endPoint: .bottom))
            Text(initials)
                .font(.system(size: d * 0.38, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: d, height: d)
        .position(x: rect.midX, y: rect.midY)
    }
}

/// Back of an open laptop, seen from across the desk.
struct LaptopLid: View {
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.05, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.80)],
                                      startPoint: .top, endPoint: .bottom))
            Circle().fill(Color.white.opacity(0.7)).frame(width: size * 0.06)
        }
        .frame(width: size * 0.60, height: size * 0.36)
        .overlay(shape.stroke(Color.black.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
        .padding(.bottom, 1)
    }
}

/// A closed laptop lying flat: the person is done for the day.
struct ClosedLaptop: View {
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.74)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size * 0.70, height: max(3, size * 0.07))
            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
            .padding(.bottom, size * 0.04)
    }
}
