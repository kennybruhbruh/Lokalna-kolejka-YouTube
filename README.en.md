[Polski](README.md) | **English**

# YouTube Local Queue

A YouTube tweak that creates a local video queue. It also works in LiveContainer and in IPAs with an injected dylib.

## Features

- Add videos to the local queue from the context menu (the "Add to queue" action)
- Automatically move on to the next video when the current one ends
- Background playback without waking the screen
- Support for the "next" button on the lock screen and in Control Center
- Queue management: view, reorder, remove
- Settings inside the YouTube settings (the "Local Queue" section)

## How it works

The tweak does not use Cydia Substrate. It relies entirely on method swizzling in the Objective-C runtime, so it can be loaded in environments without a jailbreak.

### Adding to the queue

The tweak adds its own **"Add to Local Queue"** entry to the video menu (the "..." button), right below the native "Add to queue" action. YouTube's own action is left completely untouched and works as usual, e.g. while controlling a TV (Cast), where it adds videos to the TV's queue. The video identifier is read from the menu's own data; when that is not possible the tweak tries to work it out from the tapped item. The labels of the native action (matched against a list of titles in many languages) are only used to pick the place where the new entry appears.

### Auto advance

The tweak hooks into YouTube's native autonav/autoplay mechanism:

1. Hooks on `nextEndpointForAutonav`, `nextEndpointForAutoplay`, `autonavEndpoint` and `autoplayEndpoint` return the next video from the queue instead of recommendations.
2. Hooks on `playNext`, `playAutonav` and `playAutoplay` take the item off the queue when moving on.
3. The native transition also works in the background, without waking the screen.
4. Seeking to the end of a video advances the queue as well.

## Building

The YouTube headers are required in the `Headers/YouTubeHeader` directory (the PoomSmart/YouTubeHeader repository). The workflows in `.github/workflows` download them automatically.

```bash
make package THEOS_PACKAGE_SCHEME=rootless
```

## Usage

1. Build the dylib or download it from the GitHub Actions artifacts.
2. Load it in LiveContainer (Tweaks folder) or inject it into an IPA.
3. You will find the settings under YouTube Settings → Local Queue.

## Settings

- **Auto advance**: plays the next item from the queue when a video ends
- **Show Play Next button** / **Show Queue button**: buttons in the player overlay
- **Show Queue button in the top bar**: a round Liquid Glass button next to YouTube's own buttons (chat, notifications, search) that opens the local queue
- **Open Local Queue**: view and manage the queue
- **Clear Local Queue**: removes all items

## Changelog

### 0.0.5
- Change: the tweak no longer replaces the native "Add to queue" action. It always adds a separate "Add to Local Queue" entry and YouTube's own code stays untouched (it keeps working e.g. on a TV). The "Separate menu item for the local queue" toggle was removed because this is now the only mode.
- Fix: the top bar button now imitates the style of the native buttons. With Liquid Glass it is glass; with an older header (no glass) it is a plain icon with the size of the native icons. Its position comes from the distance between the buttons' centers, and when switching tabs or leaving a video the button is no longer torn down and created again (it does not disappear and reappear).
- New: with "Diagnostics" on, a long press on the top bar button copies the bar's layout data to the clipboard.
- New: a local queue button in the top bar, to the left of the native buttons. It uses the Liquid Glass effect (`UIGlassEffect`, iOS 26+), falls back to a system blur on older versions, and follows the light/dark appearance. Its position is detected from the bar's geometry, so it does not depend on YouTube class names. It can be turned off in the settings.

### 0.0.4
- New: the "Separate menu item for the local queue" option. It keeps YouTube's own queue action (which works e.g. when controlling a TV) and adds a separate "Add to Local Queue" entry next to it. In this mode the tweak also no longer depends on the label of the native action.
- Fix: the toast (e.g. "Added to queue") had the opposite theme of the device: light in dark mode and the other way round. The tweak now shows its own toast whose colors follow the light/dark appearance. When there is no window to show it in, YouTube's own toast is used.
- Makefile: the version number update now also works on Linux (GitHub Actions), and `BASE_VERSION` is set to 0.0.4.

### 0.0.3
- Fix: "Add to queue" opened the YouTube Premium ad, because newer YouTube renamed the native action.
- Fix: crash when changing settings, caused by a wrong signature of the `sendActionsForControlEvents:` hook.
- The `setHidden:` and `setRelatedVideosVisible:` hooks are installed only once, and only when the class implements the method itself.
- Fix: with auto advance enabled, the current video was replayed instead of the next one from the queue (stale ID of the "taken" item).
- Fix: a double transition (native autonav + our own navigation) could skip a queue item.
- Fix: adding to the queue from some places (e.g. a channel's "Videos" tab) failed or added the video you were currently watching. The video ID is now read from the menu's own data, and when that is not possible the tweak no longer adds the current video blindly.
- New: the "Diagnostics" option in the settings copies the menu data to the clipboard when the video cannot be determined.
- The dylib is built for arm64 only, with the install name `@rpath/YTLocalQueue.dylib` (better compatibility with the injectors in Feather/FlareStore).
- Interface translated to Polish.
- New: translation system. The strings live in `Localization/*.strings` and are embedded into the dylib at build time; anyone can add their own language (see TRANSLATING.md). Polish is the first translation.

## Known issues

- Moving on to the next video may not work in every scenario.
- End-of-video detection can be unreliable in some cases.

## License

MIT
