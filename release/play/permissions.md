# Permissions in the Play builds

These come from the merged manifest of the Play release build
(`UPSKALE_STORE=play`), version 1.0.2+3. Minimum Android 7.0 (SDK 24),
target SDK 36. All four apps share one manifest, so they ask for the same
permissions. Android shows a prompt only for the ones marked *runtime*, and
only when the app needs them.

| Permission | Why | Runtime prompt |
|---|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | Reaching the business's server, and knowing when the till is offline so sales queue | – |
| `CAMERA` | Scanning the pairing QR code (Manager, Kitchen, Coordinator) or a business's join QR code (Driver). No picture is kept | runtime |
| `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | Driver: the position shared with the business while an order is being carried. Manager: dropping a store's pin on the map | runtime |
| `BLUETOOTH`, `BLUETOOTH_ADMIN`, `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT` | Finding and printing to a Bluetooth receipt printer (print_bluetooth_thermal) | runtime (Android 12+) |
| `POST_NOTIFICATIONS` | New orders, tickets and delivery jobs | runtime (Android 13+) |
| `VIBRATE`, `WAKE_LOCK`, `com.google.android.c2dm.permission.RECEIVE` | Push notifications (Firebase Cloud Messaging and local notifications) | – |

**Not in the Play builds:** `ACCESS_BACKGROUND_LOCATION`,
`REQUEST_INSTALL_PACKAGES`, `UPDATE_PACKAGES_WITHOUT_USER_ACTION`, or the
device-admin receiver. The last three belong to the self-updater, which only
copies installed outside Play carry (`android/app/src/play` removes them).

**Foreground service:** the geolocator plugin declares a location service,
but no `FOREGROUND_SERVICE_LOCATION` permission is requested, so the
service never starts and Play doesn't ask for a foreground service
declaration. If a future plugin version adds the permission, it appears in
the table above when this file is regenerated, and the declaration in
`policy.md` then applies.

**Sensitive permissions in the Play Console:** nothing here needs a
permissions declaration form. Location is foreground only, and it is
declared in Data safety (see `policy.md`).

To check a new build, look at the bundle in Play Console › App bundle
explorer, or read
`build/app/intermediates/merged_manifest/<app>Release/**/AndroidManifest.xml`.
