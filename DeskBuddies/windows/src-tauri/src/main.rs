// Desk Buddies for Windows: a frameless, always-on-top strip above the taskbar,
// a tray icon for status and settings, and native idle / music detection.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_autostart::MacosLauncher;
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};
use tauri_plugin_updater::UpdaterExt;

/// Checks for a new version at start and every 6 hours. Updates are signed with
/// the project's key, downloaded from the public updates repo and installed
/// quietly; the app restarts on the new version.
fn keep_updated(app: AppHandle) {
    tauri::async_runtime::spawn(async move {
        loop {
            if let Ok(updater) = app.updater() {
                if let Ok(Some(update)) = updater.check().await {
                    if update.download_and_install(|_, _| {}, || {}).await.is_ok() {
                        app.restart();
                    }
                }
            }
            tokio::time::sleep(std::time::Duration::from_secs(6 * 60 * 60)).await;
        }
    });
}

/// Seconds since the last keyboard or mouse input (no permissions needed).
#[tauri::command]
fn idle_seconds() -> u64 {
    platform::idle_seconds()
}

/// "Title – Artist" of what Spotify is playing, or nothing. Other players are never shared.
#[tauri::command]
async fn now_playing() -> Option<String> {
    platform::now_playing()
}

/// Moves and resizes the strip in one step, so it never visibly jumps.
#[tauri::command]
fn set_bounds(window: tauri::WebviewWindow, x: i32, y: i32, width: u32, height: u32) {
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::HWND;
        use windows::Win32::UI::WindowsAndMessaging::{SetWindowPos, SWP_NOACTIVATE, SWP_NOZORDER};
        if let Ok(h) = window.hwnd() {
            unsafe {
                let _ = SetWindowPos(HWND(h.0 as _), HWND(std::ptr::null_mut()), x, y,
                                     width as i32, height as i32, SWP_NOZORDER | SWP_NOACTIVATE);
            }
            return;
        }
    }
    let _ = window.set_size(tauri::PhysicalSize::new(width, height));
    let _ = window.set_position(PhysicalPosition::new(x, y));
}

#[tauri::command]
fn open_settings(app: AppHandle) {
    show_settings(&app);
}

/// The settings window is created once at startup (hidden) and only shown/hidden
/// afterwards: creating windows from tray or command handlers on Windows can
/// hang WebView2 and leave the window blank.
fn show_settings(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("settings") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

fn create_settings(app: &tauri::App) -> tauri::Result<()> {
    let w = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title("Desk Buddies")
        .inner_size(520.0, 680.0)
        .resizable(false)
        .center()
        .visible(false)
        .build()?;
    let handle = w.clone();
    // Closing only hides it, so it can be opened again instantly.
    w.on_window_event(move |event| {
        if let WindowEvent::CloseRequested { api, .. } = event {
            api.prevent_close();
            let _ = handle.hide();
        }
    });
    Ok(())
}

/// Puts the strip in the bottom-right corner, just above the taskbar.
fn place_strip(app: &AppHandle) {
    let Some(w) = app.get_webview_window("strip") else { return };
    let (Ok(Some(m)), Ok(size)) = (w.current_monitor(), w.outer_size()) else { return };
    let scale = m.scale_factor();
    let x = m.position().x + m.size().width as i32 - size.width as i32 - (16.0 * scale) as i32;
    let y = m.position().y + m.size().height as i32 - size.height as i32 - (60.0 * scale) as i32;
    let _ = w.set_position(PhysicalPosition::new(x, y));
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, None))
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, shortcut, event| {
                    // Alt + comma anywhere: open the message box (like ⌥, on the Mac).
                    if event.state() == ShortcutState::Pressed && shortcut.matches(Modifiers::ALT, Code::Comma) {
                        if let Some(w) = app.get_webview_window("strip") {
                            let _ = w.set_focus();
                            let _ = w.emit("compose", ());
                        }
                    }
                })
                .build(),
        )
        .invoke_handler(tauri::generate_handler![idle_seconds, now_playing, open_settings, set_bounds])
        .setup(|app| {
            create_settings(app)?;
            let _ = app.global_shortcut().register(Shortcut::new(Some(Modifiers::ALT), Code::Comma));

            let working = MenuItem::with_id(app, "working", "Working", true, None::<&str>)?;
            let focus = MenuItem::with_id(app, "focus", "Focus (do not disturb)", true, None::<&str>)?;
            let done = MenuItem::with_id(app, "offline", "Done for today", true, None::<&str>)?;
            let message = MenuItem::with_id(app, "compose", "Send a message…  Alt+,", true, None::<&str>)?;
            let settings = MenuItem::with_id(app, "settings", "Settings…", true, None::<&str>)?;
            let devtools = MenuItem::with_id(app, "devtools", "Open developer tools", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit Desk Buddies", true, None::<&str>)?;
            let sep1 = PredefinedMenuItem::separator(app)?;
            let sep2 = PredefinedMenuItem::separator(app)?;
            let menu = Menu::with_items(app, &[&working, &focus, &done, &sep1, &message, &settings, &sep2, &devtools, &quit])?;

            #[allow(deprecated)]
            let mut tray = TrayIconBuilder::with_id("main")
                .tooltip("Desk Buddies")
                .menu(&menu)
                // Left-click opens Settings; right-click shows the menu.
                .menu_on_left_click(false)
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                        show_settings(tray.app_handle());
                    }
                })
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "quit" => app.exit(0),
                    "settings" => show_settings(app),
                    "devtools" => {
                        for w in app.webview_windows().values() {
                            w.open_devtools();
                        }
                    }
                    "compose" => {
                        if let Some(w) = app.get_webview_window("strip") {
                            let _ = w.set_focus();
                            let _ = w.emit("compose", ());
                        }
                    }
                    p @ ("working" | "focus" | "offline") => {
                        let _ = app.emit("set-presence", p.to_string());
                    }
                    _ => {}
                });
            if let Some(icon) = app.default_window_icon() {
                tray = tray.icon(icon.clone());
            }
            tray.build(app)?;

            place_strip(app.handle());
            keep_updated(app.handle().clone());
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running Desk Buddies");
}

#[cfg(windows)]
mod platform {
    use windows::Media::Control::{
        GlobalSystemMediaTransportControlsSessionManager as Manager,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus as Status,
    };
    use windows::Win32::System::SystemInformation::GetTickCount;
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};

    pub fn idle_seconds() -> u64 {
        let mut info = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
        unsafe {
            if GetLastInputInfo(&mut info).as_bool() {
                (GetTickCount().wrapping_sub(info.dwTime) / 1000) as u64
            } else {
                0
            }
        }
    }

    pub fn now_playing() -> Option<String> {
        let manager = Manager::RequestAsync().ok()?.get().ok()?;
        // Only Spotify: look through the media sessions for Spotify's own.
        let session = manager.GetSessions().ok()?.into_iter().find(|s| {
            s.SourceAppUserModelId().map(|id| id.to_string().to_lowercase().contains("spotify")).unwrap_or(false)
        })?;
        if session.GetPlaybackInfo().ok()?.PlaybackStatus().ok()? != Status::Playing {
            return None;
        }
        let props = session.TryGetMediaPropertiesAsync().ok()?.get().ok()?;
        let title = props.Title().map(|s| s.to_string()).unwrap_or_default();
        let artist = props.Artist().map(|s| s.to_string()).unwrap_or_default();
        let text = [title, artist].into_iter().filter(|s| !s.is_empty()).collect::<Vec<_>>().join(" – ");
        Some(if text.is_empty() { "Music".to_string() } else { text })
    }
}

#[cfg(not(windows))]
mod platform {
    pub fn idle_seconds() -> u64 {
        0
    }
    pub fn now_playing() -> Option<String> {
        None
    }
}
