# Annotated Recorder

Record a selected area of your screen, narrate with a microphone, and draw over gameplay without leaving the game. Annotations appear in the saved MOV. Everything runs locally using native macOS frameworks.

[Download 1.2 for Apple silicon](https://github.com/chasemc67/annotated-recorder/releases/download/v1.2/Annotated-Recorder-1.2-arm64.zip) · [Release notes](https://github.com/chasemc67/annotated-recorder/releases/tag/v1.2)

## What's new since 1.0

- Hold **Control + Shift** to draw. Release either key to clear the marks and return to gameplay. Use **Hold** to keep them visible.
- Customize Draw, Undo, and Hold independently in **Shortcuts**.
- Save to **Downloads** or choose a folder that the app remembers.
- The area picker uses a new label to fix a crash during selection.
- Audio capture is microphone-only. Version 1.2 removes the system audio mixer.

## Install

Version 1.2 requires macOS 15 or newer. Quit any previous version, unzip the download, and drag **Annotated Recorder.app** into Applications. Replace the old copy if prompted. Open the app and drag its icon to the Dock for quick access.

The release is ad-hoc signed and has no Apple notarization. macOS may block a downloaded build. You can review the source and build it locally with Apple's developer tools using the instructions below.

## Record a clip

1. Put the game in a window and leave room for the panel. Click **Select area** and drag across one display. Escape or right-click cancels. The minimum is 64 × 64 points.
2. Choose **System default** or a named audio input. For a webcam, choose its microphone or USB audio entry. Click refresh after connecting it. Click **Check mic**, speak and watch the meter, then click **End check**. This check saves nothing.
3. Adjust the microphone slider between 0% and 200%. Red indicates clipping risk. System audio is disabled. Turn off **Microphone** for silent video.
4. Click **Start recording**. Wait for the timer before narrating. The capture starts in **Game** mode, so mouse input reaches the game.
5. Hold **Control + Shift** and drag to mark up the game. Release either key to clear the marks and play. To keep the marks, tap **C** before releasing the two keys. **Hold** stays on across drawing sessions until you toggle it off or stop recording. Tap **X** with both modifiers down to undo one stroke. Erasing marks leaves earlier video frames intact.
6. Stop and wait for **Saved**. Clips go directly into **Downloads** by default. Click **Change…** next to **Save to** while idle to pick a different folder. The app remembers it across launches. Click the folder name to open it in Finder. Changing folders leaves previous recordings in place. Review the clip before sharing it.

## Default shortcuts

| Shortcut | Action |
| --- | --- |
| Control + Option + R | Start or stop, or select an area if none is set |
| Hold Control + Shift | Draw while held, release to play and clear unless Hold is on |
| Control + Shift + X | Undo the last stroke |
| Control + Shift + C | Toggle Hold |

Hold starts off for each recording. Turning Hold off while drawing clears the marks on release. Turning it off from the panel during gameplay clears them immediately.

Open **Shortcuts** while idle to configure the two drawing modifiers and the modifier pairs and letters for Undo and Hold (US keyboard positions). Changes persist across launches. **Restore defaults** resets all three. Record has a fixed shortcut. Undo and Hold are registered only during recording.

The game can still receive the modifier keys themselves. Pick another pair if the game uses them for actions like sprint or shift lock. Use the panel if another app occupies a shortcut. Minimize the panel if it covers the game.

## Permissions

Allow folder access if macOS asks when saving a recording. Grant **Screen & System Audio Recording** when prompted for screen capture and **Microphone** if recording narration. If needed, check **System Settings → Privacy & Security** for Annotated Recorder, then quit and reopen the app. Moving or rebuilding an ad-hoc signed app can prompt again. No camera video, Accessibility, or Input Monitoring permission is required.

## What gets saved

- ScreenCaptureKit captures a fixed display rectangle with the cursor and the transparent AppKit pen window. The recorder requests exclusion of its control panel. Other windows that cover the region can appear in the recording. Keep the panel outside the region when possible.
- AVFoundation writes H.264 at up to 30 fps, scaled to fit 3840 × 2160 or the portrait equivalent. The optional sound track is a 48 kHz mono AAC microphone recording. Pen marks are part of the video.
- Choose the microphone before starting. Its gain can change live. Use windowed mode and release mouse lock before drawing if the game captures the pointer. Avoid changing displays or Spaces mid-recording. Protected content can appear blank.
- Stop normally to finalize the MOV. Force quitting or running out of space can leave an unusable file.

## Build and test

From a checkout on macOS with a macOS 15+ SDK, Swift compiler, and Apple's iconutil and codesign tools available, run

```sh
./build.sh
open "Annotated Recorder.app"
```

The build targets the Mac's current architecture. Run `./build.sh test` to rebuild and run synthetic checks. They verify saved preferences, crop coordinates, freehand drawing, auto-clear, Hold, Undo, microphone timing, silent video, MOV finalization, static-frame duration, and decoded video pixels and audio. They require access to native codecs and do not record the screen or microphone.

For a live smoke test, make a short clip with the microphone enabled, speak, draw a line, toggle Hold on, release the modifiers, click in the game, toggle Hold off, release again and stop. Play it in QuickTime Player and check the crop, the line appearing and disappearing, and the narration. This checks the live capture path that the synthetic tests cannot exercise.
