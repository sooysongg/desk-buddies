import AppKit
import CoreGraphics
import EventKit

/// Watches this Mac for signals about my own status, without any special permissions:
/// - idle time (seconds since the last keyboard/mouse input)
/// - what Spotify or Apple Music is playing (they broadcast changes)
/// - the first activity of the day
final class SelfMonitor {
    var awayAfter: TimeInterval = 300
    var onIdleChanged: (Bool) -> Void = { _ in }
    var onTrackChanged: (String?) -> Void = { _ in }
    var onFirstActivityToday: () -> Void = {}

    private var timer: Timer?
    private var isIdle = false
    private var lastActiveDay = AppState.today
    private var observers: [NSObjectProtocol] = []

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }

        let center = DistributedNotificationCenter.default()
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                self?.handlePlayer(note.userInfo)
            })
        }
    }

    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func tick() {
        let idle = Self.idleSeconds >= awayAfter
        if idle != isIdle {
            isIdle = idle
            onIdleChanged(idle)
        }
        if !idle, lastActiveDay != AppState.today {
            lastActiveDay = AppState.today
            onFirstActivityToday()
        }
    }

    private func handlePlayer(_ info: [AnyHashable: Any]?) {
        guard let info, (info["Player State"] as? String) == "Playing" else {
            onTrackChanged(nil); return
        }
        let name = info["Name"] as? String ?? ""
        let artist = info["Artist"] as? String ?? ""
        let track = [name, artist].filter { !$0.isEmpty }.joined(separator: " – ")
        onTrackChanged(track.isEmpty ? "Music" : track)
    }
}


/// Watches the calendar for events happening right now (not all-day, not
/// "free", not declined). macOS asks for calendar access once.
final class CalendarMonitor {
    var onMeetingChanged: (Bool) -> Void = { _ in }
    private let store = EKEventStore()
    private var timer: Timer?
    private var busy = false
    private var changeObserver: NSObjectProtocol?

    func start() {
        let granted: (Bool, Error?) -> Void = { [weak self] ok, _ in
            DispatchQueue.main.async { if ok { self?.begin() } }
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents(completion: granted)
        } else {
            store.requestAccess(to: .event, completion: granted)
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        if busy { busy = false; onMeetingChanged(false) }
    }

    private func begin() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                                queue: .main) { [weak self] _ in self?.check() }
        check()
    }

    private func check() {
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-60),
                                                 end: now.addingTimeInterval(60), calendars: nil)
        let meeting = store.events(matching: predicate).contains { e in
            guard !e.isAllDay, e.startDate <= now, e.endDate > now, e.availability != .free,
                  e.status != .canceled else { return false }
            if let me = e.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined { return false }
            return true
        }
        if meeting != busy {
            busy = meeting
            onMeetingChanged(meeting)
        }
    }
}
