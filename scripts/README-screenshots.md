# Screenshot Capture Script

Captures the READMEs' screenshots in English and Japanese into `docs/screenshots/en/` and `docs/screenshots/ja/`.

## Before the first run

The script needs **Screen Recording** for the app you run it from (Terminal, Cursor, …): System Settings >
Privacy & Security > Screen & System Audio Recording. Quit and reopen that app after allowing it. Without it the
script says so and stops before building anything.

## Running it

From the repo:

```bash
./scripts/capture-screenshots.swift                         # the five screens the READMEs show
./scripts/capture-screenshots.swift about login-failed      # only the screens named
```

The script builds the production app, quits your running Joker of Time, and opens the build in screenshot mode,
once per language. In that mode the app shows each screen as a sample: it syncs nothing, punches nothing, shows a
sample login, and neither reads nor changes your settings, keychain or login item. The app tells the script which
window each screen is in, and `screencapture` captures that window. At the end the script quits the build and opens
your Joker of Time again; Ctrl-C or closing the terminal does the same. If Joker of Time won't quit within 10
seconds, the capture stops; if it still runs at the end, the script tells you to quit it and open yours.

If the script is killed in a way it can't catch (`kill -9`, say), the build may be left running in your menu bar:
quit Joker of Time from its menu and open it again.

## Screens

Captured by default, the ones the READMEs show: `settings` (with every section in view), `start-work`,
`stop-work-on-time`, `stop-work-late` (with a sample "Over by 1h 20m") and `stop-work-early`.

Named on the command line: `menu`, `about`, `already-clocked-in`, `already-clocked-out`, `not-clocked-in`,
`cannot-clock-out`, `credentials-required`, `login-failed`, `network-offline`, `cannot-reach-site` and
`something-went-wrong`. For `menu`, the app opens its own menu-bar menu and closes it 5 seconds later.

Each is saved as `docs/screenshots/<language>/<screen>.png`. A screen the app doesn't know gets no window: the script
says so after 10 seconds, carries on, and exits with an error at the end. Last, it lists every image in
`docs/screenshots/en/` and `ja/` that the run didn't write, whatever its type, and the command that captures again the
screens among them; an image that isn't a screen's `<screen>.png` gets no command.
