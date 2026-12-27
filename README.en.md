<img src="Screenshots/echobox/app-icon.png" width="88" align="right" alt="">

# EchoBox · 回声盒

[简体中文](README.md) · [Quick start](#quick-start) · [Build and install](DOCUMENTATION.en.md)

Turn a Xiaomi Bluetooth Remote 2 Pro into a Mac controller. Hold the voice button to dictate a note, scroll a document with the arrow keys, and give the same button a different job in each app.

![Button Mapping showing Return on a single press of OK and Copy on a long press](Screenshots/echobox/buttons-en.png)

*In this example, a quick press of OK sends Return. Hold it to copy the selection.*

## Quick start

EchoBox supports **RC003 and RC003-MS** remotes on **macOS 14 or later**. This repository contains source code. Follow the [build instructions](DOCUMENTATION.en.md) to install a local copy. Button mapping and scrolling work without an audio driver.

1. **Pair the remote.** Use Bluetooth in macOS System Settings. In EchoBox, open **Connect** and confirm that the remote appears as connected under **Connection check**.
2. **Check permissions.** Open **Settings** and allow Bluetooth, Input Monitoring and Accessibility. Some macOS versions label the last permission **Device Control and Data Access**. Follow the name shown in the app.
3. **Try a button.** Open **Buttons**, turn on **Custom Buttons**, select **OK**, then assign **Copy** to **Long Press**. Select a line of text in Notes, hold OK and press ⌘V to check the result.

## Hold to speak, release to finish

Select a virtual microphone in **Connect** and choose the same device as the input in your dictation tool. You can keep an existing compatible two-channel device or install BlackHole 2ch separately. EchoBox does not include an audio driver.

Open **Voice**, choose your tool and match its shortcut. Click the test field, hold the voice button, speak and release. With Typeless, for example, EchoBox sends the start shortcut when you press the button and the stop shortcut when you release it. Your chosen tool handles recognition and text entry.

![Voice Input in dark mode with Typeless, the Fn trigger and the hold-to-talk instructions](Screenshots/echobox/voice-en.png)

## Make the controls fit the app

| When you want to… | Set this up |
| --- | --- |
| Read a document | In **Focus**, select the reader and teach EchoBox which area to scroll. Bind the arrows to page through the document while the sidebar stays in place. |
| Capture a note | In **Actions**, combine opening an app, waiting, focusing the text field and sending a shortcut. Test the sequence before assigning it to a button. |
| Switch tasks | Save a mapping in **Profiles** and associate it with an app. It takes effect when that app comes to the front. Other buttons inherit the base mapping. |
| Reuse short replies | Store up to five phrases per group in **Phrases**. Assign **Open Common Phrases** to a gesture so you can pick a reply from the remote. |

![Focus and Scrolling showing separate controls for focusing a field and choosing the scroll region in Notes](Screenshots/echobox/focus-en.png)

### Navigate a window from the remote

Search for **Global Navigation** in **Buttons**. Assign it to a spare button so the arrows, OK and Back remain available. Use the arrows to move the blue outline and press OK to activate a control. Hold OK to switch to a free pointer, move it with the arrows and press OK to click. Back returns to the outline. Changing the frontmost app ends navigation.

The free pointer is useful when a custom control does not expose its position to macOS Accessibility.

## History and privacy

- **Echo** starts with history off. You can limit capture to selected apps and choose separately whether to keep original audio. Search by app or text and keep records for 7, 30 or 90 days, or indefinitely.
- **Local access** requires separate authorization for each MCP client. The app allowlist also applies to queries when enabled. Audio processing by third-party dictation tools depends on their own settings and terms.
- **Backups** are available in **Settings**. Export an `.echobox` file before changing your setup. Review what will be replaced before importing. Button profiles can also be exported as JSON.

The screenshots use demo device status, app lists and button assignments in the running application.

The code is licensed under [GPL-3.0-only](LICENSE.md). See [copyright and third-party notices](COPYRIGHT.en.md) for attribution.

[Development and build documentation](DOCUMENTATION.en.md)
