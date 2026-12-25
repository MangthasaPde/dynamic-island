<img src="docs/icon.png" width="128" alt="Dynamic Island logo">

# Dynamic Island for Mac

Turns the notch on your MacBook into a Dynamic Island. It stays small and black until you hover, then opens into a glass panel. On screens without a notch it sits at the top as a small tab.

![The open island showing music, calendar, a timer, the file shelf, an incoming call and AirPods](docs/open.png)

When you're not hovering, it shows only what matters right now:

![The small island showing album art, a timer, a meeting countdown, a call, charging, low battery, volume and Siri](docs/small.png)

## What it does

- **Music:** album art, playback buttons and a scrubber for Spotify and Apple Music. It follows whichever started playing last.
- **Calls:** shows who is calling, with Accept and Decline, for FaceTime, iPhone and WhatsApp calls. Shows running calls in other apps too.
- **Calendar:** your next events. Five minutes before one starts, it counts down and offers Join for Zoom, Google Meet, Teams, Webex, FaceTime and WhatsApp links.
- **Timer:** counts down beside the notch and chimes when it ends.
- **File shelf:** drag files near the notch to keep them handy, then drag them out later. Your files stay where they are until then.
- **Siri:** call it from the island, which lights up while Siri is open.
- **Battery:** an animation when you plug in, and a warning at 20%, 10% and 5%.
- **Headphones:** the name and, when macOS knows them, the battery levels of Bluetooth headphones and speakers as they connect.
- **Volume and brightness:** shown in the island as well as in the macOS pop-up.

## Install

You need a Mac with Apple silicon (M1 or newer) and macOS 14.4 or newer. There is no ready-made download, so you build the app on your own Mac.

1. Open **Terminal** and install Apple's free command line tools. Skip this if you already have them or Xcode (version 16 or newer).

   ```bash
   xcode-select --install
   ```

2. Download the code and build the app.

   ```bash
   git clone https://github.com/MangthasaPde/dynamic-island.git
   cd dynamic-island
   ./build.sh
   ```

3. Copy it to your Applications folder and open it.

   ```bash
   cp -R "build/Dynamic Island.app" /Applications/
   open "/Applications/Dynamic Island.app"
   ```

4. To start it with your Mac, right-click the island and choose **Open at Login**.

**To update:** quit the app from its right-click menu. In the `dynamic-island` folder, run `git pull` and `./build.sh`, then `rm -rf "/Applications/Dynamic Island.app"` and step 3 again. macOS may ask for the permissions again.

**To uninstall:** turn off **Open at Login**, quit the app and move it from Applications to the Trash.

## Permissions

macOS asks for these when they are needed. The island works without them, minus that feature. Nothing it reads is sent anywhere.

| Permission | What it is for |
| --- | --- |
| Automation > Spotify, Music | Album art and the playback buttons |
| Accessibility | Reading call banners, to show the caller and press Accept or Decline |
| Calendars | Your next events. Asked when you click Allow Calendar |

## Using it

- Hover to open the island. The icons beside the notch switch between Music, Calendar, Timer and Shelf.
- Right-click the island, or use the capsule icon in the menu bar, for options. **Preview** shows calls, meetings, charging and more without waiting for a real one.

## Good to know

- Accept, Decline and End call buttons are found by their English names, so they need macOS in English.
- Brightness uses a private part of macOS, so a future update could break it.
- This is a personal project and is not connected to Apple or Spotify.

## Development

- `./build.sh test` runs the tests.
- `./build.sh look` also saves pictures of every state and animation to `build/`.
- `./build.sh screenshots` remakes the pictures on this page, and `./build.sh icon` the logo.

## License

[MIT](LICENSE)
