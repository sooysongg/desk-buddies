import AppKit
import ImageIO
import UniformTypeIdentifiers

struct TeammateConfig: Codable {
    var id: String
    var name: String
    var city: String
}

struct Connection: Codable, Equatable {
    var projectURL: String
    var key: String
    var room: String
    /// Private rooms need sign-in and membership (see supabase/setup.sql).
    var isPrivate: Bool? = nil
}

struct Profile: Codable {
    /// Identifies this Mac on the shared channel.
    var clientId: String = UUID().uuidString
    var connection: Connection?
    var name: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me"
    var awayMinutes: Double = 5
    var shareTrack: Bool = true
    /// Show "In a meeting" during calendar events.
    var useCalendar: Bool = true
    var teammates: [TeammateConfig] = [
        TeammateConfig(id: "sara", name: "Sara", city: "London"),
        TeammateConfig(id: "ola", name: "Ola", city: "Oslo"),
    ]

    init() {}

    /// Tolerates profiles saved by older versions (missing fields get defaults).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Profile()
        clientId = try c.decodeIfPresent(String.self, forKey: .clientId) ?? d.clientId
        connection = try c.decodeIfPresent(Connection.self, forKey: .connection)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        awayMinutes = try c.decodeIfPresent(Double.self, forKey: .awayMinutes) ?? d.awayMinutes
        shareTrack = try c.decodeIfPresent(Bool.self, forKey: .shareTrack) ?? d.shareTrack
        useCalendar = try c.decodeIfPresent(Bool.self, forKey: .useCalendar) ?? d.useCalendar
        teammates = try c.decodeIfPresent([TeammateConfig].self, forKey: .teammates) ?? d.teammates
    }
}

/// Files live in ~/Library/Application Support/DeskBuddies.
enum Storage {
    static let root: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeskBuddies", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func avatarURL(member: String, slot: Slot) -> URL {
        root.appendingPathComponent("avatars/\(member)/\(slot.rawValue).png")
    }

    static func saveAvatar(_ png: Data, member: String, slot: Slot) {
        let url = avatarURL(member: member, slot: slot)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: url)
    }

    static func removeAvatar(member: String, slot: Slot) {
        try? FileManager.default.removeItem(at: avatarURL(member: member, slot: slot))
    }

    static func loadAvatars(member: String) -> [Slot: NSImage] {
        var out: [Slot: NSImage] = [:]
        for slot in Slot.allCases {
            if let img = NSImage(contentsOf: avatarURL(member: member, slot: slot)) { out[slot] = img }
        }
        return out
    }

    static func faceURL(member: String, file: String = "face") -> URL {
        root.appendingPathComponent("avatars/\(member)/\(file).json")
    }

    static func saveFace(_ r: CGRect, member: String, file: String = "face") {
        let url = faceURL(member: member, file: file)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode([r.minX, r.minY, r.width, r.height]).write(to: url)
    }

    static func loadFace(member: String, file: String = "face") -> CGRect? {
        guard let d = try? Data(contentsOf: faceURL(member: member, file: file)),
              let v = try? JSONDecoder().decode([CGFloat].self, from: d), v.count == 4 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    static func removeFace(member: String, file: String = "face") {
        try? FileManager.default.removeItem(at: faceURL(member: member, file: file))
    }

    static var profileURL: URL { root.appendingPathComponent("profile.json") }

    static func loadProfile() -> Profile {
        guard let data = try? Data(contentsOf: profileURL),
              let p = try? JSONDecoder().decode(Profile.self, from: data) else {
            let fresh = Profile(); saveProfile(fresh); return fresh
        }
        saveProfile(p) // keeps a newly created clientId stable
        return p
    }

    static func saveProfile(_ p: Profile) {
        let enc = JSONEncoder(); enc.outputFormatting = .prettyPrinted
        try? enc.encode(p).write(to: profileURL)
    }
}

// MARK: - Reading a Memoji sticker from the pasteboard

/// Turns whatever was pasted or dropped into PNG data. Memoji copied from
/// Messages arrive as an adaptive image glyph inside rich text (verified with
/// Memoji Probe); plain images and image files work too.
enum StickerReader {
    private final class GlyphTextView: NSTextView {
        override var supportsAdaptiveImageGlyph: Bool { true }
    }

    static func png(from pb: NSPasteboard) -> Data? {
        // 1. Rich text (Memoji / Genmoji / stickers)
        let tv = GlyphTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        tv.isRichText = true
        tv.importsGraphics = true
        if tv.readSelection(from: pb), let storage = tv.textStorage, storage.length > 0 {
            let full = NSRange(location: 0, length: storage.length)
            var found: Data?
            storage.enumerateAttribute(.adaptiveImageGlyph, in: full) { value, _, stop in
                if let g = value as? NSAdaptiveImageGlyph, let png = bestPNG(g.imageContent) {
                    found = png; stop.pointee = true
                }
            }
            if let found { return found }
            storage.enumerateAttribute(.attachment, in: full) { value, _, stop in
                guard let att = value as? NSTextAttachment else { return }
                if let d = att.fileWrapper?.regularFileContents ?? att.contents, let png = bestPNG(d) {
                    found = png; stop.pointee = true
                } else if let tiff = att.image?.tiffRepresentation, let png = bestPNG(tiff) {
                    found = png; stop.pointee = true
                }
            }
            if let found { return found }
        }
        // 2. Image files
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL],
           let url = urls.first, let data = try? Data(contentsOf: url) {
            return bestPNG(data)
        }
        // 3. Plain image data
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation {
            return bestPNG(tiff)
        }
        return nil
    }

    /// Picks the largest image in the data (HEIC glyphs hold several sizes) and encodes it as PNG.
    static func bestPNG(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        var best: CGImage?
        for i in 0..<CGImageSourceGetCount(src) {
            if let img = CGImageSourceCreateImageAtIndex(src, i, nil), img.width > (best?.width ?? 0) { best = img }
        }
        guard let best else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, best, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

// MARK: - Today's conversations (this Mac only)

extension Storage {
    static func chatURL(day: String) -> URL { root.appendingPathComponent("chat-\(day).json") }

    static func loadChat(day: String) -> [String: [ChatLine]] {
        guard let data = try? Data(contentsOf: chatURL(day: day)),
              let log = try? JSONDecoder().decode([String: [ChatLine]].self, from: data) else { return [:] }
        return log
    }

    static func saveChat(_ log: [String: [ChatLine]], day: String) {
        try? JSONEncoder().encode(log).write(to: chatURL(day: day), options: .atomic)
        // Keep only today's file.
        if let files = try? FileManager.default.contentsOfDirectory(atPath: root.path) {
            for f in files where f.hasPrefix("chat-") && f != "chat-\(day).json" {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(f))
            }
        }
    }
}
