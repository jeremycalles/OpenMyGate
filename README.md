# OpenMyGate

Simple iPhone app to call my gate (or message someone) when I'm nearby.

Pick a destination by searching an address or tapping the map, choose a trigger distance,
and choose what happens when you get there:

- **Call** a number (e.g. a GSM gate opener), or
- **Send a predefined message** to a contact.

Optionally, the alert fires **only when you arrive by car**.

Built with SwiftUI and the iOS 26 **Liquid Glass** design (`glassEffect`, `GlassEffectContainer`,
`.glass` / `.glassProminent` button styles). iPhone only, **portrait only**.

## How the arrival action works

iOS does not let third-party apps place a call or send an SMS without a tap from the user.
So OpenMyGate gets you to that tap as fast as possible:

- **App open** (e.g. phone on a dashboard mount): it follows live GPS while armed and, the moment you
  cross the radius, shows the system call prompt (or Messages with the text filled in) directly, with
  no notification in between. The screen stays on within 3 km of the destination.
- **App closed or in the background**: iOS region monitoring wakes the app and it posts a
  **Time Sensitive notification**, which can break through Focus modes such as Driving if you allow it.
  - **Call**: tapping it opens the call prompt right away.
  - **Message**: tapping it opens Messages with the recipient and text already filled in. You tap Send.

The notification also appears on CarPlay, and Siri can announce it.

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
4. In the app: pick a destination, tap the action row to choose a contact or number, then **Arm alert**.
   Allow location **Always**, notifications, and (for car-only mode) Motion & Fitness.
   To let the arrival prompt through Driving Focus, allow OpenMyGate's Time Sensitive notifications
   (Settings › Notifications › OpenMyGate, or in the Focus settings).

The project uses Xcode's synchronized folders: any file you add under `OpenMyGate/` is
part of the app target automatically.

## How it works

| Piece | File | Notes |
| --- | --- | --- |
| Region monitoring | `Services/ArrivalMonitor.swift` | `CLMonitor` + `CircularGeographicCondition`. iOS keeps monitoring while the app is closed and relaunches it in the background on entry. Fires only on an outside → inside transition, with a 10-minute cooldown. While the app is open and armed, live GPS fixes fire at the radius too; both paths share one trigger. |
| Car detection | `Services/DrivingDetector.swift` | On arrival, reads CoreMotion activity history and checks for an `automotive` activity in the last 10 minutes. |
| Notification + tap | `Services/NotificationService.swift`, `Services/ActionRouter.swift` | Posts a time-sensitive notification. A tap brings the app forward and runs the action. |
| Call / message UI | `Services/UIKitPresenters.swift` | `tel://` URL, `MFMessageComposeViewController`, `CNContactPickerViewController` (no Contacts permission needed). |
| Address search | `Services/AddressSearch.swift` | `MKLocalSearchCompleter` for search, `MKReverseGeocodingRequest` for map taps. |
| Storage | `Models/AlertStore.swift` | The single alert is saved as JSON in `UserDefaults`. |
| UI | `Views/` | Full-screen map with a glass search bar, map controls and a glass alert panel. The editor sheet uses the system glass sheet. |

## Limitations

- Region monitoring is reliable from about **100 m**. Smaller radii are not offered. Arrival detection
  can take from a few seconds to a minute, depending on signal and how fast you move.
- Location access must be **Always**, or arrivals are only detected while the app is open.
- Live GPS tracking runs only while the app is on screen; it stops when you lock the phone or switch apps.
- *Time Sensitive* delivery (breaking through Focus) uses the **Time Sensitive Notifications**
  capability, declared in `Config/OpenMyGate.entitlements`. Automatic signing adds it to the App ID.
- If you force-quit the app from the app switcher, iOS still relaunches it for region events.
  Background App Refresh being off does not affect region monitoring.

## License

GPL-3.0. See [LICENSE](LICENSE).
