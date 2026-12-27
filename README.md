# Annotated Recorder

Record a rectangle of gameplay, narrate it, and draw directly over the action. A floating macOS panel controls everything. The result is a local QuickTime MOV with the annotations visible in the video. The app has no upload feature or third-party dependencies.

## Install

The [latest release](https://github.com/chasemc67/annotated-recorder/releases/latest) targets Apple silicon and macOS 15 or newer. Unzip the archive, drag **Annotated Recorder.app** into Applications, and open it. Drag it to the Dock for quick access.

The release is ad-hoc signed and has no Apple notarization. macOS may block a downloaded build. You can review the source and build it locally with Apple's developer tools using the instructions below.

## Record a clip

1. Put the game in a window and leave room for the panel. Click **Select area** and drag across one display. Escape or right-click cancels. The minimum is 64 × 64 points.
2. Choose **System default** or a named audio input. For a webcam, choose its microphone or USB audio entry. Click refresh after connecting it. Click **Check mic**, speak and watch the meter, then click **End check**. This check saves nothing.
3. Enable **System audio** for game sound. It can include other apps and notifications. Headphones help prevent echo. Use the sliders to adjust the recorded mix between 0% and 200% without changing device volume. Leave headroom for both sources together. Red indicates clipping risk. The system meter runs during recording.
4. Click **Start recording**. Wait for the timer before narrating. The capture starts in **Game** mode, so mouse input reaches the game.
5. Hold **Control + Shift** and drag to mark up the game. Release either key to play with the marks still visible. Choose a color and stroke width in the panel. Undo and Clear affect future frames only.
6. Stop and wait for **Saved**. Clips go directly into **Downloads** by default. Click **Change…** next to **Save to** while idle to pick a different folder. The app remembers it across launches. Click the folder name to open it in Finder. Changing folders leaves previous recordings in place. Review the clip before sharing it.

| Global shortcut | Action |
| --- | --- |
| Control + Option + R | Start or stop, or select an area if none is set |
| Hold Control + Shift | Draw while held, release to play |
| Control + Option + Z | Undo the last stroke |
| Control + Shift + X | Clear the drawing |

Open **Shortcuts** while idle to select the two modifiers for drawing, the two modifiers for Clear, and the Clear letter (US keyboard positions). Changes persist between launches. **Restore defaults** resets both. Record and Undo keep their fixed shortcuts. Clear is registered only during recording.

The game can still receive the modifier keys themselves. Pick another pair if the game uses them for actions like sprint or shift lock. Use the panel if another app occupies a shortcut. Minimize the panel if it covers the game.

## Permissions

Allow folder access if macOS asks when saving a recording. Grant **Screen & System Audio Recording** when prompted for screen capture and **Microphone** if recording narration. If needed, check **System Settings → Privacy & Security** for Annotated Recorder, then quit and reopen the app. Moving or rebuilding an ad-hoc signed app can prompt again. No camera video, Accessibility, or Input Monitoring permission is required.

## What gets saved

- ScreenCaptureKit captures a fixed display rectangle with the cursor and the transparent AppKit pen window. The recorder requests exclusion of its control panel. Other windows that cover the region can appear in the recording. Keep the panel outside the region when possible.
- AVFoundation writes H.264 at up to 30 fps, scaled to fit 3840 × 2160 or the portrait equivalent. The optional sound track is a single 48 kHz mono AAC mix. Audio sources and pen marks cannot be edited separately afterward.
- Choose devices and enable sources before starting. Gains can change live. Use windowed mode and release mouse lock before drawing if the game captures the pointer. Avoid changing displays or Spaces mid-recording. Protected content can appear blank.
- Stop normally to finalize the MOV. Force quitting or running out of space can leave an unusable file.

## Build and test

From a checkout on macOS with a macOS 15+ SDK, Swift compiler, and Apple's iconutil and codesign tools available, run

```sh
./build.sh
open "Annotated Recorder.app"
```

The build targets the Mac's current architecture. Run `./build.sh test` to rebuild and run synthetic checks. They verify crop coordinates, freehand drawing and undo, PCM alignment and mixing, MOV finalization, static-frame duration, and decoded video pixels and audio. They require access to native codecs and do not record the screen or microphone.

For a live smoke test, make a short clip with game sound, speak, draw a line, switch to Game, click in the game, clear the line and stop. Play it in QuickTime Player and check the crop, the line appearing and disappearing, and both audio sources. This checks the live capture path that the synthetic tests cannot exercise.
