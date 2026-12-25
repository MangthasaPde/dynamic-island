# Dynamic Island for Mac

Shows Spotify, your calendar, a timer, a file shelf, Siri and calls around the notch, and as a pill at the top of other screens.

- Build: `./build.sh`, then open `build/Dynamic Island.app`
- Test: `./build.sh test` (`./build.sh look` also saves a picture of every state to `build/states.png`)
- Five minutes before a calendar event the island counts down to it, with Join for Zoom, Google Meet, Teams,
  Webex, FaceTime and WhatsApp links. Preview > Meeting in the menu shows a pretend one.
- Drag files near the island to keep them on the shelf, then drag them out later. The files stay where they are until then.
- Connecting AirPods or other Bluetooth headphones and speakers shows their name, and battery levels when macOS knows them.
- Volume and brightness changes show in the island as well as in the macOS pop-up. Turn it off in the menu.
- Plugging in shows the battery filling up. A warning shows at 20%, 10% and 5%.
- Hover to expand. Right-click the island, or use the capsule icon in the menu bar, for options.

Permissions macOS asks for:

- **Automation > Spotify**: album art and the playback buttons.
- **Calendars**: your next events. Asked when you click Allow Calendar.
- **Accessibility**: reads call banners to show the caller and press Accept or Decline.
  Calls already in progress are detected without it.

Accept, Decline and End are matched by their English button names.
