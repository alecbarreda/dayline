# Dayline

Dayline is an iPhone app that takes what an Apple Watch records (movement, heart rate, sound exposure and sleep) and puts it on one 24-hour timeline, the Day Ribbon. It compares each day against your own usual and points out anything that stands out, with the data behind every observation one tap away. All analysis happens on the phone. Nothing is uploaded and the app never uses location.

## Features

- **Day Ribbon.** Four lanes (activity, heart rate, sound, sleep) on one time axis. Tap anywhere to see what was happening at that moment, or tap a lane name to open that lane's full day with a chart and numbers.
- **Insights.** Each of the last 14 days is checked against your personal baseline. Observations include shorter or longer nights, bedtime and wake-up shifts, restless nights, resting heart rate or HRV out of range, unusually active or inactive days, workout recaps, long stretches without moving, and higher heart rate while asleep.
- **Patterns.** Longer-term links such as late workouts and sleep, active days and sleep, and streaks.
- **"See why."** Every observation opens an evidence sheet showing the last 14 days, the measured values and the rule that triggered it.
- **Trends.** 14, 30 and 90-day views of resting heart rate, HRV, steps, walking pace, sleep and more, each against your usual range.
- **Weekly summary.** Highlights, daily steps and sleep charts, and a comparison with the week before.
- **Notifications.** Optional local notifications for new observations. Tapping one opens its evidence.
- **Permissions.** A Sources screen explains what each permission is for, shows its status, and links to where it can be changed or revoked.
- **Accessibility.** Dynamic Type up to Accessibility Large, VoiceOver labels on tiles and charts (including stepping through the timeline in 15-minute increments), and Reduce Motion support.

## How it works

Health data comes in through HealthKit (heart rate, resting heart rate, HRV, sleep stages, steps, walking pace, environmental sound in dBA). Core Motion adds context, such as whether you were still or moving, so a reading is judged against what you were doing. If the phone sat on a desk all day, movement is estimated from the Watch's steps instead.

Baselines are personal: rolling medians and percentile ranges from your own history, not population thresholds. Every observation is worded as an association, not a diagnosis.

## Tech

- Swift, SwiftUI
- HealthKit, Core Motion, UserNotifications
- Swift Testing

```
Dayline App/
  Data/      HealthKit source, sample data source, notifications
  Engine/    insight engine, daily rules, patterns, stats, weekly summary
  Models/    data and insight models
  Views/     Today, Insights, Trends, Sources, Day Ribbon, evidence sheets
  Theme/     design tokens
Dayline AppTests/
```

## Running it

Requires Xcode 27.1 and iOS 18 or later. Open `Dayline App.xcodeproj`, pick the Dayline App scheme, and press Run. There are no API keys, accounts or network calls.

**Simulator:** tap "Explore with sample data" on the welcome screen. The sample data covers 90 days of generated Watch data, and insights are still calculated live from it.

**Device:** set your own team under Signing & Capabilities. You'll need a paired Apple Watch with about a week of data. The app asks for Health (read only), Motion & Fitness, and optionally notifications.

Optional launch arguments: `-sampleClock earlyMorning` starts sample mode at 7:15 AM, and `-startTab insights` (or `trends`, `sources`) opens on that tab.

## Tests

Press Command-U to run the 66 unit tests covering the insight engine, the daily rules and the pattern detection.

## Known limitations

- iOS doesn't tell apps when Health read access is turned off, so a revoked source shows "No data" rather than "Declined".
- Background notifications and real Watch data only work on a device.
- HealthKit doesn't offer walking cadence as a daily value, so it's left out.
