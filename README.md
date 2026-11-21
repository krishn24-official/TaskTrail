# TaskTrail

A local-first task timer for Windows: track time on tasks, plan your day, keep notes, and see which apps you used — with everything stored only on your own device.

> **Branches:** `main` holds this README and `.gitignore`. The app's source code is on the **`dev`** branch.

## Features

- **Task timers:** start, pause and resume a timer per task, with an optional reason for each pause.
- **Planning and reminders:** give a task a start time and an optional expected end, with reminders before it starts (once, or repeating, for example every 5 minutes from 30 minutes before).
- **Finish times:** when you mark a task done, record when you actually finished, even if it was earlier.
- **Calendar:** day, week and month views showing tracked time as filled blocks and planned tasks as outlined blocks.
- **Notes:**
  - text notes and link notes, where links are clickable;
  - password notes hidden behind Windows Hello or the phone's lock;
  - any note can be linked to a task.
- **App activity (Windows):** time per app and window, recorded locally; idle time is skipped, and recording can be turned off.
- **Your data:**
  - **Backup and restore:** a complete copy you can restore later.
  - **Reports:** a task report as CSV and HTML (each task with its sessions and their notes), plus your notes and daily activity.
  - **Cleanup:** remove or summarise old data.
- **System tray:** closing the window can keep TaskTrail running in the tray, so tracking and reminders continue.

## Privacy

TaskTrail has **no backend, no account, no cloud sync and no analytics**, and it never connects to the internet.

- **Where data lives:** a SQLite database on your device.
- **Backups and exports:** written only to the folders you choose.
- **Password notes:** stored unencrypted in that database. They're hidden in the app behind the device lock and never included in exports, but backups contain them, so keep backup files private.

## Platforms

| Platform | Status |
|---|---|
| Windows | Main target; all features |
| Android | In progress |
| macOS, Linux | Builds, but app tracking, the tray and some file features aren't supported yet |

## Building

Requirements:
- **Flutter** (Dart SDK 3.14 or later).
- **For Windows:** Visual Studio or Build Tools with **Desktop development with C++** and **C++ ATL**.

```powershell
git checkout dev
flutter pub get
flutter run -d windows
```

Other commands:

```powershell
flutter test                         # run the tests
dart run build_runner build          # regenerate the database code after changing tables
flutter build windows                # release build
```

If TaskTrail is running in the tray, quit it first (right-click the tray icon, then **Quit TaskTrail**). Otherwise Windows won't let the build replace the running app.

## Tech

Flutter / Dart, Riverpod (state), Drift on SQLite (database), win32 FFI (app tracking), flutter_local_notifications, local_auth, file_selector, url_launcher, window_manager and tray_manager.
