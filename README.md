Dayline
Alec Barreda

Dayline is my iPhone app that takes what an Apple Watch records (movement, heart rate, sound and sleep) and puts it on one 24-hour timeline I call the Day Ribbon. It compares each day against my own usual and points out anything that stands out. All the analysis happens on the phone and nothing is uploaded.

HOW TO RUN

I built the app in Xcode 27.1. It runs on any iPhone or iPhone simulator with iOS 18 or later (I used the iPhone 17 Pro simulator). Open "Dayline App.xcodeproj", pick the Dayline App scheme, and press Run. There are no API keys, accounts or network calls.

In the simulator, tap "Explore with sample data" on the welcome screen. The simulator has no Watch history, so the sample data, which has 90 days of generated Watch data, is the easiest way to see everything, and the insights are still calculated live from it.

On a real iPhone, set your own team under Signing & Capabilities. You need a paired Apple Watch with about a week of data. The app asks for Health (read only), Motion & Fitness, and optionally notifications. It never uses location.

Optional launch arguments: "-sampleClock earlyMorning" starts sample mode at 7:15 AM, and "-startTab insights" (or trends, sources) opens on that tab. Sources > "Show welcome again" resets the app. Press Command-U to run the 66 unit tests.

FUNCTIONALITY TESTS

Unless I say otherwise, start in sample data mode.

1. Today screen and observation count. Read the line under the title, then open Insights. The "today" and "this week" numbers match the Today and This week sections in Insights. The same observations are listed under the ribbon, and tapping the line opens Insights. (This fixes my Beta feedback where Today said 0 but Insights showed one.)

2. Early-day state. Go to Sources > Sample time of day and pick 7:15 AM. Today shows a "Not enough data yet" card with a progress bar, Steps and Loud time show a dash instead of 0, and the Day in Context card is hidden. Sleep and resting heart rate still show because they are complete. Switch back to Now and the normal view returns. (This fixes my other Beta feedback.)

3. Changing days and the Today button. Press the left arrow a few times. A Today button appears next to the arrows and takes you back. The right arrow is disabled on today, and the left arrow stops at 90 days back.

4. Tappable Day Ribbon. Tap anywhere on the timeline. A dashed line marks that time and a card shows the activity, heart rate, sound level and sleep stage at that moment. Tap the same spot or the X to clear it. Tap a lane name (ACT, HR, dB, SLP) to open a sheet with that lane's whole day, a chart and the numbers. With VoiceOver, swiping up or down on the timeline moves through the day in 15-minute steps.

5. Weekly summary. Scroll to the Week card on Today and tap it. The sheet shows highlights, daily steps and sleep charts, a comparison with the week before, and that week's observations. The week ends on whichever day you're viewing. With less than 3 days of data, the card says a summary isn't ready yet.

6. Notifications. On first launch Today asks if you want notifications. In Sources, "Send a preview" sends the newest observation about 5 seconds later, and tapping it opens that observation's evidence. In sample mode after 2:50 PM, switching Sample time to 7:15 AM and then back to Now sends a real "Heart rate rose while you were still" notification. If notifications are denied in Settings, the switch is disabled and a button links there. On a real device they also arrive while the app is closed.

7. Revoking permissions. Sources > "Manage or revoke access" explains where the Health, Motion & Fitness and notification permissions live, and has buttons that open them. When you come back the app reloads, so if you turned off Motion on a real device the movement lane shows Off. In sample mode, tapping "On" next to any source pretends it was declined, and that lane and its insights disappear.

8. Daily observations and patterns. Insights now has Today, This week and Earlier sections, because every one of the last 14 days is checked against my usual. New observations include shorter or longer nights, bedtime or wake-up shifts, restless nights, resting heart rate or HRV out of range, most or least active day, workout recaps, long stretches without moving, and higher heart rate while asleep. There are also patterns for late workouts and sleep, active days and sleep, and streaks. "See why" shows the last 14 days with that day highlighted. In sample mode, a day with a run shows a workout marker and recap. Patterns that need specific habits are covered by unit tests. If your iPhone was left on a desk, movement is estimated from the Watch's steps instead.

9. Existing features. Insights filters by type, "See why" opens the evidence, Trends switches between 14, 30 and 90 days, and pulling down reloads. If Health can't be read, an error card with "Try again" appears.

10. Accessibility. Larger text sizes scale the app up to Accessibility Large, VoiceOver reads tiles and charts, and Reduce Motion turns off the welcome screen animation.

KNOWN LIMITATIONS

iOS doesn't tell apps when Health read access is turned off, so a revoked source shows "No data" rather than "Declined". Background notifications and real Watch data only work on a device. Walking cadence isn't available from HealthKit as a daily value, so I left it out.
