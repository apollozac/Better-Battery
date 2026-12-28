# Changelog

## 2.3.5

- Better Battery can now clear new alerts from Notification Center after 10 seconds. Turn it on in **Settings → Notifications → Sound & Delivery**. This includes the updating 5% warning. Alerts at selected levels and repeat reminders still work as before.

## 2.3.4

- Moved Battery Buddy out of the menu bar menu. Choose **Settings → Experimental → Show Battery Buddy** to meet B.B. If you’ve already enabled the Dock icon, it still works as before.

## 2.3.3

- B.B. has a space suit! Choose **Show Battery Buddy** from the menu bar. The helmet ring shows your charge, the tether lights up while charging, and B.B. gets sleepy when your battery is low.
- B.B.’s brief gestures use existing battery updates and interactions. There’s no extra polling or continuous animation. Low Power Mode and Reduce Motion keep B.B. still.
- The 20% low battery notification now clears automatically once your Mac is plugged in and charged above 20%.

## 2.3.2

- In Settings → General, scroll below Presets or Customize to replay setup, hide Apple’s battery, change Open at Login, check for updates, or leave a tip. There’s no separate App tab anymore.

## 2.3.1

- Meet B.B. in Settings → Experimental. Battery Buddy is an optional companion that compares recent battery use, helps you plan your next charge, and checks power and apps on request. Give B.B. a Dock icon if you like.
- Battery Buddy is still in development and may change. Send Feedback opens an email draft without attaching any readings or diagnostics.
- The menu bar menu is simpler. Find looks in Settings → General, battery history in Settings → History, and One-Time Alert in Settings → Notifications → More alerts.

## 2.3

- Compare four indicator styles during setup. Hiding Apple’s battery is optional. Replay setup from Settings → General → App.
- General now separates Presets, Customize, and App. The preview stays visible as you scroll, and controls that don’t apply to your layout stay out of the way.
- Preview Adaptive configurations before turning them on. When Adaptive is on, General shows the look you’re editing and tells you what controls the menu bar.
- See and cancel a one-time alert in Notifications without changing recurring alerts. The custom level stepper skips preset and duplicate levels.
- Open Better Battery again from Finder or Spotlight to bring setup or Settings forward if the menu bar icon is hard to find.

## 2.2

- Set a one-time alert from the menu bar or choose the High Visibility preset for larger, steadier digits.
- Compare two points in Battery History, review recent charging sessions, and see how today’s hourly drain compares with recent days.

## 2.1.1

- All four battery alerts are louder, with the same pitches and timing.
- Adjust Alert volume in 1% steps and choose Prominent or Subtle directly in Settings → Notifications. Use Test Notification to hear the result. At 0%, alerts are silent.
- Charging and draining examples now sit beside their headings to keep the sound controls in view.

## 2.1

- See the last 24 hours of charge levels alongside seven days of battery use. The graph starts with readings from 2.1 and leaves gaps for sleep and missing readings.
- See how much battery your Mac uses while the display is off but the Mac is still awake. Sleep drain stays separate.
- In Battery History, choose Check Power for a snapshot of system power draw in watts, when available, and see what’s keeping your Mac or its display awake.
- Choose Measure Apps for a 2.5-second estimate of CPU power by app. It excludes display and GPU power. Neither diagnostic runs automatically.
- Export battery history as CSV or JSON. Diagnostic results and app names are never saved or exported. History uses existing battery readings without additional polling.
- Choose the new Tahoe preset for a compact percentage to the left of a Classic battery with a translucent outline.

## 2.0.1

- Adds an optional translucent outline and tip for Classic, Legacy, Vertical, and Segmented. The charge level, bolt, and plug stay solid. High-contrast fill takes priority.
- To try it, open Settings → General → Configure manually → Battery Icon, choose an outlined design, and turn on Translucent outline. Existing looks are unchanged.

## 2.0

- Adds Legacy, Minimal, Vertical and Segmented battery designs and independent rounded or monospaced digits.
- Adjust the volume of Better Battery alerts or switch from Prominent to Subtle tones.
- Optionally get alerts for power disconnects, slow charging, estimated time left and repeated critical battery reminders.
- Adds local Battery History with seven days of awake usage, today’s average drain per hour, recent unplugged sessions and overnight sleep loss. Battery Health shows observed cycles this month.
- Redesigns the battery menu with a charge bar, usage since unplugging, the next applicable alert, quick appearance switching and a direct History shortcut.
- Choose a percentage, remaining time, compact clock duration, percentage with time, or an estimated empty or full time in the menu bar.
- Optionally switch layouts and time formats by battery level, Low Power Mode, and charging state, using existing power events.
- Adds a skippable first-run setup with a live preview, menu bar guidance and optional alerts. Replay it from General.
- Introduces a graphite app icon with a silver charging connector and a glowing green light in both light and dark appearances.

## 1.9

- Makes all four notification tones louder and more sustained without changing system volume.
- Compacts all three Settings panes for smaller displays while keeping the live preview and all seven built-in presets visible together.
- Adds contextual battery, adapter, alert, and Low Power Mode details to the menu.
- Offers automatic percentage visibility by level or power state.
- Adds optional charging and plug symbols to Number Only.
- Saves named configurations locally, including readability settings.

## 1.8.3

- Waits for actual charge completion before sending the 100% notification.
- Shows when notification permission is needed and provides a direct action.
- Keeps custom levels unique and excludes 100% draining and 1% charging.
- Distinguishes 1% from empty and 99% from full in the Modern indicator.
- Clarifies idle adapter status and avoids repeated tooltip text.
- Treats incomplete battery data as unavailable instead of a 0% reading.

## 1.8.2

- Makes the Classic battery icon more consistent across power states, with
  slightly squarer corners, a thinner outline, and a visible fill at low charge.
- Makes the Modern terminal easier to see without widening the menu-bar item
  or changing the system-matching full-battery charging icon.
- Puts Better Battery’s Settings first, followed by Battery System Settings,
  with the new label localized in all 19 languages.

## 1.8.1

- Adds Traditional Chinese, Dutch, Polish, Turkish, Ukrainian, Indonesian,
  Vietnamese, Hindi, and Thai, bringing the interface to 19 languages.
- Refines translations for charging and draining alerts, battery appearance,
  and macOS settings.
- Uses localized percentage placement and spacing throughout the indicator
  and settings, while preserving steady-width alignment.
- Localizes battery-health dates and numbers while retaining regional
  preferences.
- Expands localization checks for formatting, paragraph breaks, and settings
  layouts. No additional battery polling or background work.

## 1.7.3

- Fixes notification sounds falling back to the macOS default tone.
- Installs the distinct L1 low-battery, charge-target, and full-charge tones
  before notification delivery while respecting macOS notification and Focus
  settings.

## 1.7.0

- Adds configurable battery notifications with independent presets and custom
  levels for charging and draining.
- Defaults to an alert when battery power drops to 20% and when charging
  reaches 80%, without firing either alert in the opposite direction.
- Adds guidance for hiding Apple’s battery indicator when using Better Battery
  as its replacement.

## 1.6.4

- Centers the percentage precisely against the battery icon across left,
  right, percent-symbol, and percentage-only display modes.

## 1.6.3

- Refines the Modern charging bolt to match the macOS 27 system battery
  indicator more closely while preserving the current battery-level fill.

## 1.6.2

- Shows macOS's reported time-to-full estimate while the battery is finishing
  its charge instead of hiding the estimate behind a generic status.

## 1.6.1

- Adds a Modern battery design that matches the macOS 27 menu bar style while
  keeping the percentage outside the icon for legibility.
- Keeps the Classic outlined battery available as an option.
- Shows the current battery level continuously in the Modern icon, including
  while charging with Battery Level + Bolt selected.

## 1.5.0

- Added secure automatic updates and a manual Check for Updates command using
  Sparkle.
- Prevented the menu from changing size after its glass surface is displayed.

## 1.4.0

- Adds percentage-matched battery fill levels.
- Distinguishes battery, charging, finishing-charge, fully charged, and
  external-power states.
- Adds a percentage-only display mode for use beside Apple's battery icon.
- Adds selectable charging-icon styles and percentage placement.
- Adds General and Battery Health settings.
- Adds Open at Login.
- Reduces background work with notification-driven updates and low-frequency
  safety refreshes.
