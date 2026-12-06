# OpenMyGate

Simple iPhone app to call my gate when I'm nearby.

Pick a destination by searching an address or tapping the map, set how close you need to be
(100 m – 2 km), enter the number to call (e.g. a GSM gate opener), and tap **Call me when I arrive**.

- **Arriving with the app on screen** (phone in a car mount): the call starts right away and iOS
  asks you to confirm it.
- **Arriving with the app closed or the phone locked**: a notification appears. One tap starts the call.
- **Hands-free**: say *"Hey Siri, open the gate with OpenMyGate"*, or put **Call the Gate** on the
  Action button or in Shortcuts.
- **Call now** button on the main screen, for when you are already there.
- Optional: only when you **arrive by car**, and **stop watching after one call**.

Built with SwiftUI and the iOS 26 **Liquid Glass** design (`glassEffect`, `GlassEffectContainer`,
`.glass` / `.glassProminent` button styles). iPhone only, **portrait only**.

## Why a tap is still needed

iOS does not let third-party apps place a call by themselves. An app can only *ask* to call, by
opening a `tel:` link. iOS then shows a confirmation, or starts the call straight away when you tapped
a notification or used Siri. This protects users from apps secretly calling premium-rate numbers,
and it's also why the App Store would reject a fully automatic dialer.

Region events with the app closed can lag behind you by tens of seconds. When driving, use a radius
of 300 m or more (the default), or keep the app open on the way in.

## Requirements

- Xcode 26 or later
- iOS 26 or later, iPhone
- A real device to test arrivals and driving detection (the simulator can only simulate locations)

## Getting started

1. Open `OpenMyGate.xcodeproj` in Xcode.
2. Select the **OpenMyGate** target › *Signing & Capabilities* and pick your **Team**.
   Change the bundle ID (`com.jeremycalles.openmygate`) if needed.
3. Run it on your iPhone.
4. In the app: pick a destination, tap the phone row to enter the number, then **Call me when I arrive**.
   Allow location **Always**, notifications, and (for car-only mode) Motion & Fitness.
   To let the arrival prompt through Driving Focus, allow OpenMyGate's Time Sensitive notifications
   (Settings › Notifications › OpenMyGate, or in the Focus settings).

The project uses Xcode's synchronized folders: any file you add under `OpenMyGate/` is
part of the app target automatically.

## How it works

| Piece | File | Notes |
| --- | --- | --- |
| Region monitoring | `Services/ArrivalMonitor.swift` | `CLMonitor` + `CircularGeographicCondition`. iOS keeps monitoring while the app is closed and relaunches it in the background on entry. Fires only on an outside → inside transition, with a 10-minute cooldown. A second, larger approach circle (≥ 5 km) turns on GPS in the background when you enter it from outside (detected by the region monitor or, as a backup, by significant location changes), so the call fires at the radius even with the phone locked; the same live tracking runs whenever the app is open and armed. Both paths share one trigger. |
| Car detection | `Services/DrivingDetector.swift` | On arrival, reads CoreMotion activity history and checks for an `automotive` activity in the last 10 minutes. |
| Calling | `Services/ActionRouter.swift`, `Services/NotificationService.swift` | Opens the `tel://` URL directly when the app is on screen. Otherwise posts a time-sensitive notification whose tap starts the call. |
| Siri / Shortcuts | `Services/CallGateIntent.swift` | App Intent + App Shortcut that opens the `tel://` URL. |
| Contact picker | `Services/UIKitPresenters.swift` | `CNContactPickerViewController` (no Contacts permission needed). |
| Address search | `Services/AddressSearch.swift` | `MKLocalSearchCompleter` for search, `MKReverseGeocodingRequest` for map taps. |
| Storage | `Models/AlertStore.swift` | The single alert is saved as JSON in `UserDefaults`. |
| UI | `Views/` | Full-screen map with a glass search bar, map controls and a glass alert panel. The editor sheet uses the system glass sheet. |

## Limitations

- Region monitoring is reliable from about **100 m**. Smaller radii are not offered. Arrival detection
  can take from a few seconds to a minute, depending on signal and how fast you move.
- Location access must be **Always**, or arrivals are only detected while the app is open.
- Background GPS runs only between entering the approach circle and arriving (at most 45 minutes), shown by the location arrow in the status bar.
- *Time Sensitive* delivery (breaking through Focus) uses the **Time Sensitive Notifications**
  capability, declared in `Config/OpenMyGate.entitlements`. Automatic signing adds it to the App ID.
- If you force-quit the app from the app switcher, iOS still relaunches it for region events.
  Background App Refresh being off does not affect region monitoring.

## License

GPL-3.0. See [LICENSE](LICENSE).
