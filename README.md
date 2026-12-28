# Better Battery

Better Battery is a tiny, free menu bar utility for macOS 27 Golden Gate.

Golden Gate gives the system battery indicator a clean, iOS-inspired design,
but putting the percentage inside the battery makes it harder to read at a
glance. Better Battery restores that legibility without trying to become a
battery-management suite.

![The compact macOS 27 battery percentage beside Better Battery's larger, more legible icon and percentage](docs/better-battery-example.png)

The first indicator is macOS 27's compact percentage. Better Battery is shown
beside it with a larger battery icon and clearly separated percentage.

## Download

[Download the latest version of Better Battery](https://github.com/apollozac/Better-Battery/releases/latest/download/Better-Battery.dmg)

Better Battery requires macOS 27 or later. Open the disk image, drag
**Better Battery** to Applications, and open it. The downloadable build is
signed with Developer ID and notarized by Apple.

## What it does

- Shows the percentage beside the battery by default. In **General → Customize**,
  show it only below 50% or 20%, on battery, or while charging.
- Use the menu next to **Menu Bar** to show time remaining,
  hours and minutes (6:24), a percentage with time, or a projected empty or
  full time. The percentage returns when macOS has no applicable estimate.
- **Adaptive** (off by default) lets you use different layouts and formats as
  power changes. Preview three examples or choose **Edit rules** to adjust
  each state before turning Adaptive on. While Adaptive is on, **Presets**
  and **Customize** preview your General settings without changing which
  rule controls the menu bar.
  On battery, levels below 10% and 20% take priority over Low Power Mode.
  Connected Macs use the charging, full, or not charging row. Turn Adaptive
  off to return to General. Neither feature starts a new polling timer.
- Click the indicator for a charge bar, estimates, Low Power Mode, the next
  percentage alert and the adapter rating when reported (not live power draw).
  Elapsed time and battery used appear after an observed switch to battery.
  **Since plugging in** and **Battery gained** show progress on the adapter.
  If Better Battery starts mid-charge, it labels the first observation instead
  of guessing the plug-in time.
  Choose **Settings → General → Presets** for saved looks and built-in presets,
  or **Customize** to edit the indicator yourself.
- **Settings → History** plots charge over the last 24 hours. Hover or use the
  arrow keys for an actual reading. Drag or use Shift and the arrow keys to
  compare two readings. Dashed lines mark charging, dotted lines mark adapter
  power without charging, and moon bands mark recorded sleep on battery.
  Missing readings stay blank. It also shows seven days of awake battery
  use, today’s average drain after 15 minutes awake on battery, and the last
  five completed unplugged sessions. Session time includes sleep; awake
  totals and the rate do not. Screen-off time is a subset of awake time
  on battery. A drop counts there only between two screen-off readings.
  Sleep loss compares the last battery reading before sleep with the first
  one after wake. Overnight means at least three hours asleep, including
  at least one hour between local midnight and 6 a.m.
  **Recent average** compares hourly drain using total battery used divided
  by awake hours on battery over the preceding six days. Each contributing
  day needs at least 15 minutes of awake use on battery.
- **Charging sessions** shows the current session and three recent completed
  charges, with start and end levels, net gain, observed charging time and
  adapter rating when available. Charging time excludes pauses, sleep and
  gaps between readings. A dash means no charging interval was observed.
- **Power & Activity** runs only when requested. **Check Power** takes a
  snapshot of system power draw (when reported) and lists what’s keeping
  the Mac or its display awake. **Measure Apps** samples for 2.5 seconds
  and shows up to five estimates of CPU power for your user’s processes,
  grouping app helpers. This does not measure display or GPU power.
  Switching tabs, closing Settings or putting the Mac to sleep cancels
  the measurement and clears results.
- **Export History…** saves recorded levels, daily totals, completed charging and unplugged sessions
  and sleep intervals as CSV or JSON, with ISO 8601 timestamps. No diagnostic
  results or app names are included.
- Shows a lightning bolt while charging and an upright plug when connected to
  power without charging, including when the battery is full.
- On first launch, compare indicators, optionally hide Apple's battery
  and choose alerts. **Finish** applies your choices. Skip or close to discard
  the draft. In **Settings → General**, scroll below Presets or Customize to
  **Set Up Better Battery…**. Open at Login, the version number, tips, and
  Check for Updates are just below it.
  If you can't find the menu bar icon, open Better Battery again from Finder
  or Spotlight to bring setup or Settings forward.
- Compare nine looks in **General → Presets** or fine-tune the indicator
  in **Customize**. The reversed battery is available with the number on either side,
  with a live menu bar preview and optional examples at other levels.
  Choose **Tahoe** for a compact percentage to the left of a Classic battery
  with a translucent outline.
  Choose **High Visibility** for Large semibold digits, space for three digits
  and a high-contrast battery. Large is also available separately.
  Choose Modern, Classic, Legacy, Minimal, Vertical or Segmented under
  **Customize**. Minimal puts a charge bar under the readout.
  Enable **Translucent outline** for a softer border and tip on Classic,
  Legacy, Vertical, or Segmented. High-contrast fill keeps the outline solid.
  Digit style can be System, Rounded or Monospaced.
- Offers three digit weights independently of size, optional fixed-width numbers,
  and high-contrast fill that can follow macOS accessibility settings. An
  actual-size preview compares 1%, 11%, and 100% on light and dark backgrounds.
  Choosing a different suggested layout keeps these reading preferences.
- Number Only always shows the digits. Optionally add a bolt when charging
  or a plug when connected but not charging.
- Save a named appearance in General to restore it from **Presets → Saved**.
  Saved appearances include visibility and legibility, not the time or
  percentage format, notification levels or Open at Login. Deleting one
  leaves the current appearance in place.
- Shows maximum capacity relative to when the battery was new, battery condition,
  cycle count, and Apple's design cycle limit when the Mac model is recognized.
- Shows when battery health was last checked. After readings on two different
  days, a local journal compares capacity and cycles with the first reading.
  Monthly cycles count from the first available reading this month.
- Offers independent charging and draining alerts at preset or custom battery
  levels. The 20% low battery warning clears from Notification Center once
  the battery is above 20% on external power.
- Choose **Settings → Notifications → More alerts → One-Time Alert** for a single charging or draining
  target, including **Custom…**. Full Charge waits for charging to finish.
  The target clears when reached, when the power source changes, or when the
  app quits. Choose **Cancel Alert** in **Settings → Notifications**
  to clear it sooner. Recurring settings are unchanged, and matching alerts
  play only one sound.
- Uses distinct original tones for low battery, 1%, charge targets, and full charge,
  with previews in Notifications settings. Adjust **Alert volume** from 0%
  (silent) to 100% and choose Prominent (default) or Subtle tones. Use
  **Test Notification** to hear the result. Expand **More alerts** for other triggers.
  The Mac's volume, notification permissions and Focus still apply.
- Turn on **Clear alerts from Notification Center after 10 seconds** in
  **Settings → Notifications → Sound & Delivery** to automatically dismiss new
  alerts, including tests and the updating 5% warning. It's off by default.
  Alerts may appear briefly in Notification Center. This doesn't change macOS
  settings or erase older alerts. Selected levels and repeat reminders still fire.
- Optional alerts cover disconnecting from power, crossing 15, 30 or 60
  minutes remaining, and gaining fewer than five percentage points during
  30 minutes of active charging below 80%. Critical reminders repeat about
  every five minutes on battery at 5% or less. All four use existing power
  readings, so timing depends on when macOS reports battery data.
- Can open automatically when you log in.
- Checks for signed updates and can install them automatically.
- Uses native macOS power notifications with a low-frequency safety refresh.
- Includes no accounts, analytics, or advertising.

Better Battery reports battery status. It doesn't change charging limits or
control your Mac's power settings.

## Try Battery Buddy

Open **Settings → Experimental** and choose **Show Battery Buddy** to meet B.B.
Return there to hide B.B. or turn on **Show Battery Buddy in Dock**.
Click the Dock icon to bring B.B. out or send B.B. back.

Check how fast the battery is draining compared with recent days or use
**Will I make it?** to see whether a charge might last until a time you pick.
**Usage → Check Power & Apps** runs only when you ask.

B.B.’s helmet ring shows your charge. The tether lights up amber while charging
and green when full. The suit uses a single illustration; brief gestures respond
to interactions and existing battery updates, with no animation loop or extra
polling. Low Power Mode and Reduce Motion keep B.B. still.

Battery Buddy is off by default, still in development, and may change.
**Send Feedback…** in Experimental opens a draft in your email app.
No battery history, app names, or diagnostics are attached.

## Energy use

Better Battery uses existing power events for its history and adaptive layouts.
In a three-hour measurement of an earlier build covering charging, full charge, unplugging, and battery
use, it consumed 1.88 seconds of CPU time—about 0.017% of one CPU core on
average. Sampled power impact remained at 0.0 throughout.

## Build from source

Better Battery is a Swift Package and builds against the macOS 27 SDK.

```sh
./script/build_and_run.sh
```

Run the tests with:

```sh
swift test --disable-sandbox
```

Local app builds and release packaging also run `bash script/test_localizations.sh`
before replacing the app or release. This checks key uniqueness, paragraph breaks,
safe formatted arguments, localized percentages and dates, then
runs the full test suite, including suggested configurations and manual controls,
in each of the 19 supported languages. It does not change the Mac’s language
settings.

The interface supports English, German, Spanish, French, Italian, Brazilian
Portuguese, Japanese, Korean, Simplified and Traditional Chinese, Russian, Dutch,
Polish, Turkish, Ukrainian, Indonesian, Vietnamese, Hindi, and Thai.
Regional language preferences select the corresponding bundled translation.

Maintainers can create signed and notarized ZIP and DMG releases with:

```sh
BETTER_BATTERY_NOTARY_PROFILE="your-notarytool-profile" ./script/package_dmg.sh
```

Write a short HTML fragment in `docs/release-notes-<version>.html`. After
uploading the ZIP to a GitHub release, generate the signed Sparkle feed
with the notes embedded in the update dialog:

```sh
./script/generate_appcast.sh 2.3.5
```

## Privacy

Better Battery reads battery and power-source information supplied locally by
macOS. Its only network activity is checking the public signed update feed and
downloading an update when one is available. It does not collect, transmit, or
sell user data, and it contains no analytics or advertising frameworks.
Health and usage readings stay on this Mac. The health journal uses the existing
check when you open Battery Health. Usage history stores up to seven daily totals,
32 unplugged sessions, 32 charging sessions, 32 sleep intervals and a rolling day of charge levels.
It uses existing battery readings and system and display sleep/wake events.
Neither journal schedules additional polling. Diagnostics do not run in the
background or write results to disk.

## License

Better Battery is available under the [MIT License](LICENSE).

Better Battery is an independent app and is not affiliated with Apple Inc.
