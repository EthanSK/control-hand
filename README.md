# Control Hand

Control Hand is the continuation of the Magic Finger webcam prototype. It uses Apple Vision to track your hands on this Mac.

[Website](https://ethansk.github.io/control-hand/) · [Releases](https://github.com/EthanSK/control-hand/releases) · [Ethan’s setup](https://ethansk.github.io/ethan-setup/)

Control Hand needs an Apple silicon Mac with macOS 26 or later and a camera. Spotify controls use the Spotify desktop app.
YouTube controls need a compatible Agent Flow Bridge and its connected Chrome extension.

## Volume controls

1. Open **Control Hand**, choose a **Camera**, click **Start camera**. **Volume controls** turn on when the camera has a live picture. Turn them off to use preview only.
2. Show one open palm with your fingers spread and your palm facing the camera. Keep your whole hand, wrist and enough forearm visible to identify the side. Hold briefly at any height or starting angle until its target shows **Engaged**. **Draw hand outline** shows detected hands in cyan and the engaged hand in green. Turn on **Hand detection sound** in Settings to hear a short cue when the camera starts tracking your hand.
3. Twist like turning a knob. **YouTube (Agent Flow Bridge)** is on the left hand, and **Spotify** is on the right hand. Their knobs each show the direction and degrees of your twist. Turn right to raise the volume or left to lower it. While a twist is changing the volume, a floating knob with the new level appears in the top-left corner of your main screen for the left hand and the top-right corner for the right hand. It never takes clicks or focus and fades out shortly after you stop. **Mirror preview** only changes what you see.
4. Relax your fingers or turn your palm away to disengage. The target's knob stays at its last angle while idle and resets to zero when you engage it again.

Control Hand saves the selected device by its macOS ID and keeps that selection if the device disconnects. It reports unavailable or busy devices, black images, and interrupted frame delivery. Gesture controls need a live image. Volume changes are relative to the current level, five points at a time within 0–100. Control Hand shows the level reported by the destination. It sends no play, pause, mute or output-routing commands.

With no hand in view, Control Hand scans for hands up to five times a second. Once any hand appears, it tracks every available frame and stays fast through brief hand losses. The preview keeps receiving camera frames independently, so a slow hand scan does not hold up the preview. Camera resolution and hand controls stay the same.

The YouTube action uses Agent Flow Bridge's existing relative volume contract. The bridge chooses the supported player, prioritizing a unique Picture in Picture player and then the last focused playing tab when available. It refuses an ambiguous target. Spotify uses its existing app-local sound-volume property. If asked, use **Allow Spotify control** to grant this app permission. H Chat continues to own its own Voice volume policy, which can still change Spotify volume.

## Settings

Open **Settings** with the gear button at the top right of the Control Hand window, **Control Hand > Settings…** (⌘,), or **Settings…** in the menu bar. **General** has **Launch at Login**, **Docking** has the settings below, and **About** shows the installed version, the website and **Check for Updates…**. Open **Log** to see recent status changes.

## Start when docked

In **Settings**, **Start camera when docked** is off by default. Choose **Any external display**, or connect your desk display and choose its name. Control Hand starts the selected camera when the display and camera are both available, including if they are already connected when the app opens. Turn on **Launch at Login** to have Control Hand ready after you sign in. Use **Start camera** once to grant camera access if needed.

**Stop camera when undocked** is on by default. It stops a camera started by docking when the display disconnects. A manually started camera keeps running as long as it remains available. **Stop camera** pauses automatic start until Control Hand sees the display disconnect, even if the app relaunches. A dock without a display does not trigger this setting.

Open **Test docking** to simulate connecting or disconnecting your chosen display. It shows what the current settings would do with a simulated camera.

## Pointer controls

The standard app has no pointer controls. For local development only, explicitly launch the executable with `--enable-pointer-controls`, then open **Pointer controls** and turn on **Move and click**. Pinch thumb and index finger to move the pointer. Keep pinching and hold still after moving to click. A stationary pinch can repeat the click every second. Release before pausing to move without clicking. This mode uses macOS Accessibility permission. Volume and pointer modes are mutually exclusive.

## Privacy

Camera frames stay in memory for on-device Vision requests and the preview. Control Hand does not record, save, or transmit frames and does not use the microphone. The status **Log** in Settings never includes images or landmarks.

## Build and test

```sh
zsh scripts/test.sh
zsh scripts/build.sh
```

The build produces `build.noindex/Control Hand.app`. The app keeps its original bundle identifier and Developer ID team so macOS can recognise the signed upgrade. Release packaging and verification are described in [RELEASE.md](RELEASE.md).

The automated tests use generated frames and hands; they do not open a camera or change real audio. For tracking performance, compare camera-on CPU with no hands present, then check first-hand acquisition, partial hands, brief occlusion and both hand-volume targets on the same camera and resolution. Confirm the preview stays smooth during tracking. Preserve a deliberately stopped camera until a live check is coordinated.

A running camera is normal during updates. Check which camera and volume setting are active, quit Control Hand normally, install the signed build, and reopen in the same state. Resume the same camera after the handoff if it was running. Leave it off if it was deliberately stopped. Verify a fresh preview and the version in the window title.

Choose **Check for Updates…** in the menu bar or in **Settings** to check the stable Sparkle feed. A normal update resumes an already-running camera with the prior volume setting.

A bounded camera diagnostic runs the installed capture path with camera, media and pointer permission prompts disabled. Run it only while the app is closed and the selected camera is free:

```sh
"$HOME/Applications/Control Hand.app/Contents/MacOS/ControlHand" --check-camera
```
