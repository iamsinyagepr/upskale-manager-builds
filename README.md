# Upskale Manager

A universal POS and order-management app for merchants, in Flutter.

One codebase builds **four apps**, each with its own name and icon:
**Upskale Manager** for the till and administrators, **Upskale Kitchen** for
the kitchen board, **Upskale Coordinator** for working several shops' order
queues, and **Upskale Driver** for delivery drivers (Android product flavors
`manager`, `kitchen`, `coordinator` and `driver`, see `lib/core/edition.dart`).
Which screens appear is decided by one call to `GET /me/roles` at sign-in; the
edition only narrows that to its own half. The app never offers a role picker: a client that
lets somebody choose "I am an admin" is choosing a UI, not a permission.

It talks to TipTap's Go/Postgres backend today, behind an interface that is
written as the app's needs rather than as a mirror of one API's routes. A second
merchant running something else means a second adapter and no changes above that
line.

## What it does

| | |
|---|---|
| **Orders** | The store's live queue over SSE, a status rail, detail, and the transition machine — illegal moves are greyed out rather than discovered as a 409 |
| **Till** | Categories → items → options → basket → checkout, split payments, cash drawer, Bluetooth thermal receipts |
| **Menu** | One-tap sold out per item. The menu itself (items, prices, categories, options, import) is edited in the web console |
| **Cashback / Flash** | Both, composed as POS orders with a single synthetic line |
| **Dispatch** | Offer an order to drivers, see who was asked and what they said, release |
| **Jobs** | A driver's own shift switch, offers, and the job they are carrying |
| **Stock** | Counts, receiving, wastage and adjustments, ingredients and what uses them |
| **Console** | For owners: the web console inside the app (the numbers, stores, staff, drivers, franchises, charges), signed in with this device's sign-in for its shop. See `lib/features/console/console_screen.dart` |

## The things worth knowing before changing anything

**Money is `int` cents, end to end.** One formatter at the display edge
([`lib/core/money.dart`](lib/core/money.dart)). No screen does arithmetic on a
decimal.

**`display_price_cents` is what is rendered and summed; `price_cents` is what
the merchant is paid.** The difference is the platform's markup, and it is
already inside `subtotal_cents` — a takings screen that shows the subtotal as
the store's earnings overstates them on every order.

**A counter sale is zero-rated.** `markup_rate` is forced to 0 when
`channel = 'pos'`, in the server's `computeTotal` and in
[`lib/core/pricing.dart`](lib/core/pricing.dart), which is the Dart twin of that
rule. A sale over the counter was brokered by nobody.

**Order line names and prices are snapshots.** Editing the catalogue must not
rewrite history, and nothing re-resolves them.

**PATCH bodies are three-state.** An absent key leaves the column alone, a null
clears it, a value sets it. Send only what changed; unknown keys are refused
422.

**A required option group with no default stays unanswered** and gates the
basket. Never auto-select the first option — options carry price deltas, so it
quietly changes what is charged.

**Every till sale is written to a durable queue before any network call.** Each
carries a client-generated UUID the server dedupes on, because a till cannot
tell "never arrived" from "arrived, reply lost". Replay is in order and stops on
the first hard failure — a 409 or 422 will never succeed on a retry.

## Running it

```bash
flutter pub get
flutter run                 # Upskale Manager (the default flavor)
flutter run --flavor kitchen       # Upskale Kitchen: the board only, za.co.onln.kitchen
flutter run --flavor coordinator   # Upskale Coordinator: order queues, za.co.onln.coordinator
flutter run --flavor driver        # Upskale Driver: jobs only, za.co.onln.driver
flutter analyze && flutter test
```

Release builds take the flavor too: `flutter build apk --flavor kitchen`, all
signed with the one upload key (`android/key.properties`).

### Updates

The apps don't come from a store: each one updates itself from Upskale.

**Publishing a release.** Raise the `+code` in `pubspec.yaml`'s version, then:

```bash
UPSKALE_COMPANY_API_KEY=... scripts/release_apps.sh            # all four apps
UPSKALE_COMPANY_API_KEY=... scripts/release_apps.sh driver     # or some of them
```

This builds each APK and uploads it to the control plane
(`POST /company/apps/<app>/releases`, using the company key). The control plane
stores it in the release bucket and makes it current. Every installed copy
asks `GET /v1/apps/<app>/latest` at launch, on coming back to the front, and
every 4 hours. It then downloads the APK, checks its SHA-256 and installs it
through Android's PackageInstaller (`lib/core/updates`, `AppInstaller.kt`).

**First install.** `<control plane>/v1/apps/<app>/download` always serves the
newest APK. Put it behind a QR code or send it to a driver. Android asks once
to allow installs from the browser, and that is the only time anybody
installs an APK by hand.

**How quiet an update is depends on the device:**

| Device | What happens |
|---|---|
| Set up as **device owner** (below) | Installs with no prompt. Manager, Kitchen and Coordinator install a downloaded update by themselves after 10 minutes with nobody touching the screen, then reopen. |
| Android 12+, after the app has installed one update itself | No system prompt, but the update waits until somebody taps **Update**. |
| Anything else | A card offers **Update**, then Android's own "Update this app?" screen asks for one tap. |

A driver's phone never updates by itself: restarting in the middle of a
delivery would be worse than running an old version.

**Setting up a shop's till or kitchen tablet for silent updates (device
owner).** This only works on a device with **no accounts on it**, so do it
straight after a factory reset and before signing in to Google:

```bash
adb install app-manager-release.apk      # or kitchen / coordinator
adb shell dpm set-device-owner za.co.onln.core/za.co.onln.onln_core.UpdateAdminReceiver
#   Kitchen:     za.co.onln.kitchen/za.co.onln.onln_core.UpdateAdminReceiver
#   Coordinator: za.co.onln.coordinator/za.co.onln.onln_core.UpdateAdminReceiver
```

Only one app can be device owner on a device, so give the role to the app
that device actually runs. A device owner app can't be uninstalled. To take
the role away, have an admin open Account › App › **Stop silent updates**, or
factory-reset the device.

Each app's launcher icons are its own: the mark, plus a badge in its colour
with its symbol for every app but Manager, in `android/app/src/<flavor>/res`
and `assets/app icon/<flavor>/playstore-icon.png`. Regenerate them with
`node scripts/generate-manager-icons.mjs <flavor>` in `upskaleapp`.

Kitchen screens and coordinators pair with the same code a till does
(`upskalemanager://pair/<code>`); with several of the apps on one device,
Android asks which one opens the link. A Manager install that was set up as a
kitchen screen or a coordinator before the split goes back to its setup
question.

**The newer apps need two console steps before they are complete.** Until
each package (`za.co.onln.kitchen`, `za.co.onln.coordinator`,
`za.co.onln.driver`) is added as an Android app in the Firebase project (and
`android/app/google-services.json` is downloaded again), its flavor builds
without Firebase's Gradle step and runs without push. Until the package
is added to the Maps API key's restrictions, its map shows blank tiles. Both
degrade; neither stops a build.

**Upskale Driver does not pair.** Its first screen asks for the business's
public join code (the console's Drivers page shows it, with a QR and an
`upskaledriver://join/<code>` link), resolved by the control plane's
`POST /v1/driver-join/resolve`. The driver then makes their own account,
applies with their details, and waits until the business approves them in the
console (or this app's Admin › Drivers). See `lib/features/driver/onboarding/`.

The manager app's first screen asks which backend to talk to and remembers the
answer. It
offers **demo mode**, which runs every screen off fixtures in `assets/fixtures/`
with no server at all — including the screens whose endpoints the deployed
backend does not have yet.

On a physical Android device:

```bash
adb devices -l              # get the serial
flutter run -d <serial>
```

## Custom builds: a business's own apps

A business can ship these apps under its own name, icon, colour and Android
packages, from its own Play account or installed directly with self-update.
The source doesn't change: a **brand kit** (plain data, `brand/brand.schema.json`)
and a 1024×1024 PNG icon are applied over it at build time.

```bash
node tool/brand/apply.mjs brand/example/brand.json brand/example/icon.png   # check + write build/brand/ only
KEYSTORE_PATH=… KEYSTORE_PASSWORD=… KEY_ALIAS=… KEY_PASSWORD=…   node tool/brand/build.mjs brand/example/brand.json brand/example/icon.png apk driver
```

- `tool/brand/kit.mjs` checks the kit and icon (unknown keys, package names,
  `za.co.onln*`, colours, PNG size): the same rules as the control plane
  (`upskale-backend/internal/brandkit`) and Tillset (`src/lib/brandKit.ts`).
- `apply.mjs` writes only under `build/brand/`: `brand.json` (Gradle reads it
  through `BRAND_FILE` for each app's package and label, and drops apps that are
  off), `defines.json` (`--dart-define-from-file`: `lib/core/brand.dart`), the
  launcher icons as a resource overlay per flavor, and the Play listing icons.
- `build.mjs` signs with the key in `KEYSTORE_*` (never the kit), and takes
  the brand's Firebase file from `GOOGLE_SERVICES_JSON_PATH` and its Maps key
  from `MAPS_API_KEY`. Output: `release/brand/<version>/` with each APK's
  `<app>.json` (sha256 and so on) that the self-updater reads.
- An APK build with `"updates": {"github": "owner/repo"}` updates itself from
  that repository's latest GitHub release (`<app>.apk` + `<app>.json`).
- `scripts/build_brand.sh` is the same for bash.

Businesses don't run this by hand: Tillset's **Your apps** page edits the kit
(saved on the control plane) and builds either on the person's computer
(`src-tauri/src/app_build.rs`, the key kept in their keychain) or in a private
repository on their own GitHub, made from the public builds template with
`.github/workflows/brand.yml` (`src-tauri/src/github.rs`, the key in that
repository's Actions secrets). Without `BRAND_FILE` every build is Upskale's,
unchanged.

## Layout

```
lib/
  core/
    backend/          the seam: backend.dart, tiptap/, demo/
    sync/             the offline mutation queue
    theme/            palette and the four type sizes
  features/           one directory per surface, each with its controller
  models/             the wire format, parsed once
  widgets/            the shared components
assets/fixtures/      the demo backend's data
UI/                   the React Native app this replaces, kept as the visual
                      reference. Not compiled.
```

`MANAGER_APP.md` is the API contract and the backend work it depends on.

## State of it

The store surface, the till, cashback, printing, jobs and admin are built. The
admin screens call `/api/v1/admin/*`, which is **not deployed yet** — they run
on demo data and a 404 arrives as "not built yet" rather than as an empty list.
POS orders and payments need migration `0014` and the payment route, which are
also not deployed; until then the till is honest only against demo data.
