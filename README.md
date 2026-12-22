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
signed and notarized by Apple.

## What it does

- Shows the percentage beside the battery by default. In General → Configure
  manually, show it only below 50% or 20%, on battery, or while charging.
- Click the indicator for charge, estimates, Low Power Mode, the next enabled
  charging alert, and the adapter rating when reported (not live power draw).
  Time since unplugging appears after the app observes a switch to battery.
- Shows a lightning bolt while charging and an upright plug when connected to
  power without charging, including when the battery is full.
- Lets you compare seven suggested configurations or fine-tune the indicator
  manually. The reversed battery is available with the number on either side,
  with a live menu bar preview and optional examples at other levels.
- Offers three digit weights independently of size, optional fixed-width numbers,
  and high-contrast fill that can follow macOS accessibility settings. An
  actual-size preview compares 1%, 11%, and 100% on light and dark backgrounds.
  Choosing a different suggested layout keeps these reading preferences.
- Number Only always shows the digits. Optionally add a bolt when charging
  or a plug when connected but not charging.
- Save a named appearance in General to restore it alongside the built-in
  configurations. Saved appearances include visibility and legibility,
  not notification levels or Open at Login. Deleting one leaves the current
  appearance in place.
- Shows maximum capacity relative to when the battery was new, battery condition,
  cycle count, and Apple's design cycle limit when the Mac model is recognized.
- Shows when battery health was last checked. After readings on two different
  days, a local journal compares capacity and cycles with the first reading.
- Offers independent charging and draining alerts at preset or custom battery
  levels.
- Uses distinct original tones for low battery, 1%, charge targets, and full charge,
  with previews in Notifications settings.
- Can open automatically when you log in.
- Checks for signed updates and can install them automatically.
- Uses native macOS power notifications with a low-frequency safety refresh.
- Includes no accounts, analytics, or advertising.

That is intentionally the whole app: no charge limits, automation, or
background dashboards.

## Energy use

Better Battery is designed to use effectively negligible resources. In a
three-hour measurement covering charging, full charge, unplugging, and battery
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
./script/generate_appcast.sh 1.9
```

## Privacy

Better Battery reads battery and power-source information supplied locally by
macOS. Its only network activity is checking the public signed update feed and
downloading an update when one is available. It does not collect, transmit, or
sell user data, and it contains no analytics or advertising frameworks.
Health readings stay on this Mac. The journal uses the existing health check
when you open Battery Health; it does not schedule background sampling.

## License

Better Battery is available under the [MIT License](LICENSE).

Better Battery is an independent app and is not affiliated with Apple Inc.
