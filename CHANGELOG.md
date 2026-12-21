# Changelog

## 2.1.0: big screen, no app

- **Android TV:** Hyperlane appears on the TV home screen with its own banner, and every screen works with the remote. The arrows move between buttons, rows and tabs, and OK presses them. A blue frame shows where you are, only when moving by keys, never on touch. When files arrive, **Catch it** is already selected.
- **TVs without a file picker:** the buttons that need one are hidden, with a note. Catching works as usual, and files shared to Hyperlane from other apps can still be passed.
- **No app needed:** **Catch > Open a page for a browser** (or **Pass > Pass to a browser**) opens a page on your network, with an address and a QR code. Any phone or computer that opens it in a browser can download what is in your hand, one file or everything as a zip, and pass you files. You still choose **Catch it** or **Not now**, and they show in transit and in the Log like any other transfer. Either direction can be switched off, and the page closes when you close it or Hyperlane.
- **The page is local and plain HTTP:** its address carries a one-time code, nothing goes through the internet, and it says on the page that the app is faster.
- **Keyboard:** on Windows, macOS and Linux every control can be reached with Tab and the arrows, and pressed with Enter or Space.
- **macOS:** no `.dmg` for this release. Macs stay on 2.0.0 for now.

## 2.0.0: pass

- **A new look for every screen.** Hyperlane is redesigned around one gesture: what you want to send is "in your hand", and you pass it to a device around you. Plain type on paper-white or ink-black, one ultramarine blue, and the speed shown large enough to read from across the room.
- **Pass and Catch:** the send and receive screens are now called Pass and Catch, and the Logbook is now the Log. Around you lists nearby devices as large rows. Tap one to pass it what is in your hand, or drag your hand onto it, with a mouse or a finger.
- **Drop straight onto a device (desktop):** files dragged in from the file manager can be dropped onto a device row to pass them at once. A blue strip says where they will go. Ctrl O (Cmd O on a Mac) adds files.
- **Pass to several** is now easy to find: a link under the devices, or a long press on one.
- **Incoming offers take over the screen** in blue, with the sender, the files and their total size, so they are hard to miss and easy to answer.
- **In transit:** the speed fills the screen, each parallel lane is drawn as a moving line, and on phones the screen fills with blue as the transfer progresses.
- **Light and dark themes,** both built from the same few colours. Every animation stops when the device asks for reduced motion.
- **Works with every device on Hyperlane 1.1 or later:** the transfer protocol does not change.
- **macOS:** the universal `.dmg` is back, built for this release after the others.

## 1.4.0: off the grid

- **No router needed (Android):** Exit can open a local-only Wi-Fi hotspot, with no internet, and show its name and password as a QR code. Another phone scans it and joins; a Windows PC joins from its Wi-Fi list. The devices then find each other as usual, and every transfer stays encrypted.
- **Needs Android 10 or later** to host or join this way. Android asks for the location permission (up to Android 12) or "Nearby devices" (Android 13 and later) before it opens a hotspot; Hyperlane never reads your location.
- **macOS:** no `.dmg` for this release. Macs stay on 1.3.0 for now.

## 1.3.0: more desktops

- **Linux:** AppImage (`hyperlane-linux-x64.AppImage`) and `.deb` (`hyperlane-linux-x64.deb`) builds with desktop integration, drag and drop, and in-app updates.
- **macOS:** universal `.dmg` (`hyperlane-macos-universal.dmg`) for Apple Silicon and Intel, with drag and drop, Downloads save folder, and in-app updates.
- **Windows right-click menu:** the `.msi` installer adds **"Send with Hyperlane"** to the Explorer context menu for files and folders (per-user, no admin prompt), forwarding selections into the running window on the On-ramp.

## 1.2.0: everyday sharing

- **Text and clipboard:** send notes or the clipboard directly, or receive them to the clipboard.
- **Multi-device send:** select several devices under Nearby and send to all of them at once.
- **Resend from Logbook:** send a past transfer again when its files are still on disk.
- **Windows notifications:** toast notifications for incoming and finished transfers.
- **Accept rules per paired device:** always accept, accept only media, or always ask, plus a custom receive folder per device.

## 1.1.0: sealed lane

- **Every transfer is encrypted.** Offers, file names and control messages go over TLS 1.3; file data is sealed with ChaCha20-Poly1305 under a fresh key for each transfer. Nobody else on the network can read or change your files, or see their names.
- **Each device has its own key,** and its device id comes from that key. An offer is only accepted if it is signed by the device it names.
- **Pairing:** tap PAIR next to a device in Nearby and compare the 6-digit code on both screens. Paired devices carry a PAIRED tag, and nothing else can pass as them.
- **Always accept is now for paired devices only.** Devices trusted in 1.0 are listed once in Settings, to pair again.
- **1.0 devices** show up with an UPDATE IT tag; sending to them, or from them to 1.1, says to update instead of failing silently.

## 1.0.3

- **Fixed (Android):** the GALLERY button no longer splits its label over two lines on narrower phones; GALLERY, FOLDER and CLEAR stay the same height.

## 1.0.2

- **Support Hyperlane** (from 1.0.1, which was never published).
- **Fixed:** a sender that reconnected almost instantly could make the receiver start the files over instead of continuing them.

## 1.0.1 (not published)

- **Support Hyperlane:** Settings now ends with donation addresses (USDT on TRON, and Bitcoin), each with a copy button and a QR code. Nothing else changes, and nothing ever asks you to donate.

## 1.0.0

The first stable release. Everything from the 0.x previews, now considered ready for everyday use on Windows and Android. Nothing changes in how the app works compared with 0.7.0.

- The README shows the app and explains every feature.
- Releases now carry written notes, shown in the app's update prompt.

## 0.7.0: resume and robustness

- Transfers survive dropped connections. The sender reconnects by itself for about a minute and a half, follows the other device to a new address, and then offers **Resume** or **Give up**. Nothing that already arrived is sent again, and the receiver does not ask again.
- A connection that dies without a goodbye is noticed within about 20 seconds.
- **Trusted devices:** "Always accept from ..." in the incoming prompt; manage them in Settings.
- Files that would not fit are refused when accepting, with the sizes; a disk that fills up says so.
- Two transfers of the same file name into one folder never overwrite each other.
- Android: send whole folders with the new **Folder** button.

## 0.6.0: Windows polish and QR codes

- Windows Firewall: Hyperlane notices when it keeps other devices out (a cancelled prompt, or a Public network) and fixes it with one admin prompt.
- Drag files and folders onto the Windows window.
- Exit shows a QR code; on Android, **Connect by IP > Scan its code** reads it.

## 0.5.1

- Windows: updates installed with the `.msi` now apply and reopen the app.

## 0.5.0: Android polish

- Transfers keep running with the screen off, with progress in a notification.
- Notifications for incoming files and finished transfers while the app is in the background.
- **Share > Hyperlane** from any Android app.
- Picked files are sent in place, without copying them first, so large videos start at once.

## 0.4.0: the app

- On-ramp, Exit, In transit, Logbook and Settings screens.
- The incoming prompt appears over any screen.
- The transfer engine runs in the background, so the app stays smooth at full speed.

## 0.3.0: finding devices

- Devices on the same network find each other automatically; **Connect by IP** for networks where they cannot.
- Windows installer (`.msi`) with an optional desktop shortcut; the Lane H app icon.

## 0.2.0: the engine

- Transfers over parallel connections, with checksums and automatic retry of damaged chunks.
- Cancel from either side.
- In-app updates, checked before installing.

## 0.1.0

- First build of the app for Windows and Android.
