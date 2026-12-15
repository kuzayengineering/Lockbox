# Lockbox

A private, encrypted vault for photos, videos, audio **and any other files**
(documents, PDFs, spreadsheets, archives…), for **Android** and **Windows**, with
Google Photos–style viewing and playback built in.

Nothing leaves your device. The Android app has no internet permission, and
there are no accounts or cloud servers.

## Features

**Privacy**
- Every file, thumbnail, file name, date, tag and folder is encrypted with
  AES-256 on the device.
- Your passcode is turned into the encryption key with Argon2id, which makes
  guessing passcodes slow and expensive.
- Screenshots, screen recording, screen sharing and the recent-apps preview are
  always blocked on Android. On Windows the window is excluded from screen
  capture.
- There is no share button. The only way out of the vault is **Restore**.
- Auto-lock when the app is in the background (immediately, or after 30 s,
  1, 5 or 15 min).

**Library**
- Folders (including folders inside folders) and tags.
- Tags are created automatically from the words in a file's name. Numbers are
  ignored, so `Beach trip with Sam 2024.mp4` is tagged *Beach, trip, with, Sam*.
- Sort by date taken, date added, length, file size, name or resolution.
- Filters that combine: type, tags (any or all), untagged, favourites,
  HDR/HLG/Dolby Vision, 60 fps or more, length, file size, and date range.
- Search across names, tags and notes.
- Photo grid grouped by day or month. Pinch to change the grid size.
- Video thumbnails show **4K / 8K** and **HDR** (HLG, HDR10, DV) badges in the
  bottom corner, small enough to stay visible at 5–6 per row (each can be
  turned off in the View options).
- **Folders page**: all your folders as a grid of square covers (the newest
  photo or video in each). Pinch for 2–4 per row; sort by *Recently added
  to* (default), *Name* or *Most items*. It can be the first screen after
  unlocking (*Settings › Start screen*).
- Long lists get a Google Photos–style handle on the right while scrolling:
  drag it to jump through the list, with a bubble showing the date.
- **View** button: Grid or Details (thumbnail with name, tags and details
  beside it), and choose what's shown: file name, length, frame rate, tags,
  file size, date taken, HDR badge. In the grid, names and tags appear on the
  thumbnails at 3 or fewer per row.
- Views are remembered **per folder** (layout, details, zoom and **sort
  order**): changing them inside a folder saves them for that folder only; changing it in Library sets the default (also in
  *Settings › Default view*).

**Playback (Google Photos style)**
- Swipe left and right between items. Swipe down to close, swipe up for info.
- Photos: pinch or double-tap to zoom.
- Videos play automatically, with a scrub bar, play/pause, **back/forward
  10 s** buttons beside play/pause while playing (and ±10 s on double-tap at
  the sides), **previous/next frame** buttons when paused, speed control from 0.25× to 2×,
  loop and mute.
- **HDR10, HLG and Dolby Vision** play in true HDR on Android at full frame
  rate (60 fps and higher) using Android's own ExoPlayer and the phone's
  hardware decoders.
- **Save frame**: pause a video and tap the camera button. The frame is saved
  as a photo in the *Screenshots* folder inside Lockbox, dated like the source
  video and given the same tags.
- Windows: drag files or whole folders from Explorer onto Lockbox to add
  them (same as the Add button).
- Windows keyboard shortcuts: ← → next/previous item, Space play/pause,
  `,` `.` previous/next frame, F favourite, Esc close.

**Documents and other files**
- Any kind of file can be stored, with the same encryption, folders, tags,
  sorting, filters, search, restore and backup.
- PDFs get a first-page thumbnail. PDFs and text files (txt, csv, json, log…)
  open in a reader inside Lockbox; the file is decrypted in memory only, and
  text can't be selected or copied out.
- Other types (Word, Excel, zip…) can't be shown inside Lockbox. Use
  **Restore** to put a copy back on the device and open it with another app.

**Adding and restoring**
- **Move** files into Lockbox (the originals are deleted) or **Copy** them.
- **Share › Lockbox** (Android): share files from Files, Photos or any other
  app. **No passcode needed**: they are encrypted straight into Lockbox and
  appear in the **Unsorted** folder (no tags from their names) when you next
  unlock. Apps usually don't let Lockbox delete the shared originals; Lockbox
  says so, and you can delete them in that app.
- **Camera widget** (Android): add the 1×1 *Lockbox camera* widget to the
  home screen. It opens the phone's normal camera (photo/video switch, 10-bit
  HDR). When you come back to Lockbox, the photos and videos taken since are
  encrypted into Lockbox (no passcode) and deleted from the gallery. Lockbox
  asks for access to photos and videos the first time; Android asks before
  each deletion unless *Settings › Camera widget: delete without asking* is
  turned on. **Note:** until you come back, the shots are in the gallery, and
  Google Photos backup may upload them; turn backup off to keep them private.
- **Lockbox photo / Lockbox video** shortcuts (long-press the Lockbox icon):
  the camera saves straight into Lockbox's private storage, never the
  gallery, but in this mode the camera offers no photo/video switch and
  records standard (not HDR) video. No permission needed.
- **Restore** puts an unencrypted copy back on the device: to the **original
  location**, to the **default restore folder** chosen in Settings, or to any
  folder you choose. You can keep a copy in Lockbox or remove it.
- On Android, restoring decrypts straight into the destination, so no
  temporary unencrypted copy is ever written.
- **Tags travel with photos and videos.** When a JPEG, HEIC, MP4 or MOV is
  restored, its tags are written into the file as standard XMP keywords (the
  same place Windows and Lightroom keep keywords). Adding the file back to
  Lockbox later brings its tags back, whatever the file is called. Other apps
  can read these keywords; turn this off in *Settings › Keep tags in restored
  photos and videos*. The video and picture data are not changed: video tags
  are added at the end of the file, and Ultra HDR photos keep their HDR data.

**Backup**
- *Settings › Back up vault to a file* writes the whole vault as one
  `.lockbox` file. It is encrypted and can only be opened with Lockbox and your
  passcode.
- To restore, install Lockbox on the new device and tap *Restore from a backup
  file* on the first screen.
- On Windows you can also back up by copying the vault folder.

## Getting the app

Each update to the `main` branch is built automatically and published as a
numbered release (Lockbox 1.0.1, 1.0.2, …) on the repository's **Releases**
page. The five newest are kept:

- `Lockbox-android.apk`: install on the phone (allow "install unknown apps"
  for your browser or file manager when asked).
- `Lockbox-windows-setup.exe`: the Windows installer. Run it; it installs
  Lockbox for your Windows user (no administrator rights needed) with a Start
  menu shortcut and an uninstaller. Windows may show "Windows protected your
  PC" because the installer isn't code-signed: choose *More info › Run
  anyway*. Installing, updating or uninstalling never touches your vault.
- `Lockbox-windows.zip`: the same program without an installer; unzip
  anywhere and run `lockbox.exe`.

### Automatic updates on Windows

Each time it starts, the Windows version asks GitHub whether a newer
version exists (nothing about you or your files is sent). If there is one,
a banner offers **Install**: Lockbox downloads the installer, checks it
against the fingerprint GitHub publishes, closes, updates and reopens. Turn
this off in *Settings › Check for updates when Lockbox starts*.

### Automatic updates on Android (Obtainium)

Lockbox itself has no internet access, so it can't check for updates. The
free app [Obtainium](https://github.com/ImranR98/Obtainium) does it instead:
it watches this repository's releases (using a read-only GitHub token stored
in Obtainium, not in Lockbox), notifies you of new versions and installs them.
The installed version is shown in Lockbox under *Settings › About*.

### Android signing key (already set up)

Android only installs an update over an existing app if both were signed with
the same key, and uninstalling the app deletes the vault on the phone. The
permanent key is stored as two encrypted repository secrets
(`ANDROID_KEYSTORE_BASE64` and `ANDROID_KEY_PASSWORD`, under *Settings ›
Secrets and variables › Actions*); they stay private even if the repository is
public. Keep the backup copy of the key file and its password somewhere safe
(e.g. a password manager): if the secrets are ever lost, add them again from
that copy. Without them the build produces a `Lockbox-android-TEST-ONLY.apk`.

## How it works

| Piece | Technology |
|---|---|
| App (both platforms) | Flutter / Dart |
| Encryption | AES-256-GCM through BoringSSL (`webcrypto`), Argon2id key derivation |
| Android playback | Media3 ExoPlayer in a native SurfaceView (true HDR); decrypts inside the player |
| Windows playback | libmpv (`media_kit`), fed by a private loopback stream with a random token, bound to 127.0.0.1 only |
| Metadata | Built-in MP4/MOV reader (length, fps, HDR from the container *or* the HEVC stream), EXIF dates, Android MediaMetadataRetriever |

### Vault layout

```
Lockbox Vault/
  index.lbx        encrypted library: items, folders, tags, settings
  index.lbx.bak    previous copy of the index, used automatically if the main one is damaged
  inbox.pub        public "send-only" key (see below)
  inbox/           files sent in while locked, waiting for the next unlock
  blobs/ab/<id>    encrypted originals
  thumbs/ab/<id>   encrypted thumbnails
```

File names are random. Without the passcode, nothing about the contents can be
seen except how many files there are and roughly how large they are.

Each file is encrypted in 256 KB chunks, each with its own authentication
tag. Any part of a video can be decrypted on its own, so seeking is instant,
and any tampering or corruption is detected. Each file has its own random key,
which is protected by the vault's master key. The master key is protected by
your passcode, so changing the passcode is instant.

Files can be **sent in while Lockbox is locked** (Share, camera widget)
without the passcode, like posting a letter through a letterbox. The vault
has an inbox key pair: the public half (`inbox.pub`) can only *encrypt*
files to the vault; the private half that opens them is kept inside the
encrypted index, so it exists only after unlocking. Sending something in
gives no access to anything already in the vault, and the files waiting in
`inbox/` can't be read either (not even their names). On unlock they join
the vault without being re-encrypted (only each file's key is re-wrapped).
Details: `lib/core/inbox.dart`.

### Security notes

- **Choose a strong passcode.** Someone who copies your backup file can try to
  guess the passcode offline. Argon2id makes each guess slow, but a short PIN
  can still be guessed. A few random words work well.
- A forgotten passcode cannot be recovered by anyone.
- On Windows, HDR video is shown tone-mapped (correct colours, standard
  brightness). Windows apps built with Flutter can't output true HDR yet.

## For developers

```bash
flutter pub get
dart run webcrypto:setup   # once, so the tests can use the crypto library
flutter test
flutter run                # on a connected Android phone or on Windows
```

The core (`lib/core/`) contains no Flutter UI code and is covered by
`test/core_test.dart`. The encrypted file format is documented at the top of
`lib/core/blob_format.dart`. The Kotlin reader in
`android/app/src/main/kotlin/.../EncryptedBlobDataSource.kt` must stay in sync
with it.
