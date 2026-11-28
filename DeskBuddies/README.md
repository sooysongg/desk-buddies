# Desk Buddies (prototype 0.1)

Ambient presence for remote teammates: Memoji behind laptops, next to the Dock.
Based on the "Virtual desk buddies" exploration in the Diploma Report.

## Build & run

```bash
./build.sh && open "Desk Buddies.app"
```

## What's in it

- **Your avatar is the app's Dock icon** and changes with your status.
  Click it for setup, right-click for status, note and the demo controls.
- **Teammates sit in a glass strip** you can drag next to the Dock. Click one to peek
  (shows their status and note; your avatar peeks over the laptop).
- **Bubbles**: "just started working → Wave back", "coffee break → Join", waves, joins.
- **Automatic status**: away after idle time, headphones while Spotify/Apple Music plays,
  wave on the first activity of the day. No permissions needed.
- **Memoji setup**: copy stickers from Messages and paste into the slots
  (Default required; Wave, Coffee, Music optional, otherwise an emoji badge is shown).
- **Demo teammates**: simulated by `DemoTransport` until there is a server.

## Files

| File | Role |
|---|---|
| `Sources/Model.swift` | Presence, events, members, app state and interactions |
| `Sources/AvatarView.swift` | Avatar drawing per state (laptop, peek, badges) |
| `Sources/Strip.swift` | Floating strip, bubbles, Dock icon |
| `Sources/Setup.swift` | Setup window and Memoji paste wells |
| `Sources/SelfMonitor.swift` | Idle, music and start-of-day detection |
| `Sources/DemoTransport.swift` | Simulated teammates (swap for a real backend) |
| `Sources/Storage.swift` | Profile and avatars in `~/Library/Application Support/DeskBuddies` |
| `Sources/Preview.swift` | `--render-preview out.png` draws all avatar states |

## Next

- Later: let people customise their look — their own computer (laptop model/colour, desk items) and avatar, not only Memoji.

- Native Windows app for teammates on PCs (starts with Windows, sits by the taskbar without a frame, can detect music). Agreed for later; the browser version is the stopgap.

- Real presence backend (same `Event` enum over e.g. Supabase Realtime) and invites.
- A "team today" widget as a companion (needs an Xcode project).

## Private rooms (Supabase)

- One-time setup: run `supabase/setup.sql` in the SQL Editor, turn on **anonymous sign-ins**
  (Authentication → Sign In / Providers) and turn off **Allow public access** (Realtime → Settings).
- Every device gets an anonymous account. A room's members are the only ones who can
  send or receive on its private channel (RLS on `realtime.messages`).
- Invites are one-time codes (14 days). "Create file for them…" builds a fresh invite into the
  Windows file; "Copy invite code" is for Mac teammates.
