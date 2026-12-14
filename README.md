<p align="center"><img src="docs/icon.png" width="112" alt="KabeCam icon"></p>

<h1 align="center">KabeCam</h1>

<p align="center">Watch all your KBVision cameras at once on Mac, Windows, Android phones and Android TV, over your own network.</p>

<p align="center">
  <a href="https://tuanbt.github.io/KabeCam/"><b>Website</b></a> ·
  <a href="https://github.com/TuanBT/KabeCam/releases/latest"><b>Download</b></a>
</p>

<p align="center"><img src="docs/screenshots/live.png" width="900" alt="KabeCam on a Mac showing four cameras in a grid"></p>

KabeCam is a personal project and is not affiliated with KBVision. The app's interface is in Vietnamese.
Screenshots use illustrated demo footage.

## Features

- Live grid of all your cameras; double-click one to see it full size in HD
- Tick one or several cameras to show, in live view *(Mac, Windows)* and playback
- Pin the window so it stays above other apps *(Mac, Windows)*
- Playback from the recorder's disk with a timeline, up to 8× speed
- Works on Android phones held upright or sideways, and with a TV remote
- Finds your recorder by serial number, so you don't need to know its IP address
- Choose picture quality, aspect ratio and number of cameras

| Pick the cameras you want | Pin it on top |
|---|---|
| <img src="docs/screenshots/channels.png" alt="Channel menu with two cameras ticked"> | <img src="docs/screenshots/pinned.png" alt="A small KabeCam window floating above a document"> |

<p align="center"><img src="docs/screenshots/playback.png" width="900" alt="Playback of four cameras with a timeline"></p>

## Download

| Platform | File | Requirements |
|---|---|---|
| Mac | [KabeCam-Mac.dmg](https://github.com/TuanBT/KabeCam/releases/latest/download/KabeCam-Mac.dmg) (or [.zip](https://github.com/TuanBT/KabeCam/releases/latest/download/KabeCam-Mac.zip)) | Apple Silicon, macOS 12+ |
| Windows | [KabeCam-Windows.zip](https://github.com/TuanBT/KabeCam/releases/latest/download/KabeCam-Windows.zip) | 64-bit Windows |
| Android phone and TV | [KabeCam-TV.apk](https://github.com/TuanBT/KabeCam/releases/latest/download/KabeCam-TV.apk) | Android 6+; also TV boxes and Chromecast with Google TV |

The device you watch on must be on the same network as the recorder. Remote viewing over the internet is not supported.

## Setup

### Mac

1. Open the DMG and drag **KabeCam** to Applications.
2. The app is not notarized, so macOS blocks it the first time. Go to **System Settings → Privacy & Security** and click **Open Anyway**.
3. Allow local network access when asked.
4. Enter the recorder's serial number, user name and password, then click **Đăng nhập** (Sign in).

Your details are saved and filled in next time.

### Windows

The Windows version has no sign-in screen; it reads your account from the `.env` file next to `KabeCam.exe`.

1. Unzip `KabeCam-Windows.zip`.
2. Open `.env` in Notepad, fill in `SN`, `CAMERA_USER` and `CAMERA_PASSWORD`, and save.
3. Double-click `KabeCam.exe`. Close the black window to quit.

If SmartScreen warns you, choose **More info → Run anyway**.
Other settings (`CAMERA_CHANNELS`, `CAMERA_SUBTYPE`, `ASPECT`) are in the same file.

### Android phone

1. Open the link to `KabeCam-TV.apk` above on your phone and install it, allowing your browser to install unknown apps.
2. Open KabeCam and sign in. It remembers you afterwards.

Tap a camera to see it in HD. **Xem lại** opens playback: drag the timeline to move through the day, pinch to zoom it.

### Android TV

1. Install the **Downloader** app from Google Play on your TV.
2. In the TV settings, allow Downloader to install unknown apps.
3. In Downloader, enter the link to `KabeCam-TV.apk` above and install it. (Or copy the APK over on a USB stick.)
4. Open KabeCam and sign in. It remembers you afterwards.

On a TV the cameras fill the whole screen, with no black bars. The buttons fade out after a few seconds; press any key to bring them back.

With the remote: arrows to select a camera, **OK** to enlarge it in HD or go back to the grid, **Back** for the previous screen.

For playback, press **▲** to reach **Xem lại**. Playback opens with the timeline selected:

- **◀ ▶** move through the day and playback starts when you stop pressing. Hold the key to move faster and faster.
- **OK** pauses and resumes.
- **▲** reaches the buttons. On the time button, **OK** opens a table of hours, then minutes, so you can jump to any moment in a few presses. On the date button, **OK** opens a list of the last 30 days.
- The play, rewind and fast-forward keys on the remote work too.

## Using KabeCam

The buttons are labelled in Vietnamese. Shortcuts for Mac and Windows:

| Button | Meaning | Mac | Windows |
|---|---|---|---|
| **Ghim** | Pin the window on top | `⌘P` | `P` |
| **Tất cả kênh** | Choose which cameras to show | | |
| **Xem lại** | Playback | `⌘R` | `R` |
| **Trực tiếp** | Back to live view | `⌘R` | `Esc` |
| **Chụp ảnh** | Save a snapshot (Mac: `Pictures/KabeCam`, Windows: `Downloads`) | | |
| **Cài đặt** | Settings: quality, aspect ratio, number of cameras | `⌘,` | |
| **Đăng xuất** | Sign out | `⌘L` | |

On Mac, `⌘F` toggles full screen. KabeCam also lives in the menu bar: closing the window stops the video but keeps the icon there.

### Playback

Playback opens five minutes ago, with all selected cameras in sync. On Mac and Windows:

- The timeline is green where there is a recording. Click or drag to pick a time.
- Scroll on the timeline to zoom in, swipe sideways to move.
- Type a time and press Enter: `14`, `14:30`, `1430` and `14h30` all work.
- `‹ ›` changes the day. `1× 2× 4× 8×` changes the speed.
- `Space` plays or pauses. `←` `→` skip 10 seconds, or 1 minute with `Shift`.
- `1`–`9` enlarges one camera, `0` shows all of them.

If the recorder's clock is more than a minute off, an orange bar says by how much. **Chỉnh giờ đầu ghi** (Fix recorder clock)
sets its time and time zone from your computer and turns on internet time sync. Existing recordings keep their old timestamps.

## Troubleshooting

| Message | Meaning | What to do |
|---|---|---|
| Sai tên đăng nhập hoặc mật khẩu | Wrong user name or password | Enter them again. KabeCam doesn't retry by itself, so your account won't get locked. |
| Không tìm thấy SN này | Serial number not found | Check `SN` and that you're on the same network. If you know the IP address, set `CAMERA_HOST`. |
| Không kết nối được | Can't connect | Check that the recorder is on and on the same network. |
| Không có kênh này | No such channel | Remove that number from `CAMERA_CHANNELS`. |

## Build from source

All builds are made on a Mac.

**Mac** (needs Command Line Tools: `xcode-select --install`; `run.command` and a plain `build.sh` also need `brew install ffmpeg`)

```sh
./run.command            # build and run, using .env in this folder
./build.sh               # build/KabeCam.app
./build.sh --release     # also dist/KabeCam-Mac.dmg and .zip
./build.sh --private     # .dmg with the account from your .env built in
```

`--release` and `--private` put FFmpeg inside the app, so the Mac you copy it to needs nothing else.
The first time, `scripts/build-ffmpeg.sh` downloads and builds it, which takes a few minutes.

**Windows** (needs Go: `brew install go`)

```sh
./build-windows.sh --public   # empty .env, for sharing
./build-windows.sh            # with the account from your .env built in
```

**Android TV**

```sh
brew install openjdk@21 gradle
brew install --cask android-commandlinetools
sdkmanager --sdk_root=/opt/homebrew/share/android-commandlinetools "platforms;android-36" "build-tools;36.0.0"

./build-tv.sh             # with a sign-in screen, for sharing
./build-tv.sh --private   # with the account from your .env built in
```

The first build creates a signing key in `~/.kabecam/`. Back it up: without it, new versions can't be installed over old ones.

> **Warning:** builds with your account built in contain your password. Don't share them. `.env` and `dist/` are ignored by git.

## Credits

The Mac download includes [FFmpeg](https://ffmpeg.org) (LGPL 2.1 or later, see [license](Resources/ffmpeg-LICENSE.txt)).

Video playback on Windows uses [go2rtc](https://github.com/AlexxIT/go2rtc) by Alexey Khit (MIT License).
