# Google Play submission

There are four apps, and each is its own Play Console listing.

| App | Package | Bundle | Listing |
|---|---|---|---|
| Upskale Manager | `za.co.onln.core` | `<version>/manager.aab` | [listings/manager.md](listings/manager.md) |
| Upskale Kitchen | `za.co.onln.kitchen` | `<version>/kitchen.aab` | [listings/kitchen.md](listings/kitchen.md) |
| Upskale Coordinator | `za.co.onln.coordinator` | `<version>/coordinator.aab` | [listings/coordinator.md](listings/coordinator.md) |
| Upskale Driver | `za.co.onln.driver` | `<version>/driver.aab` | [listings/driver.md](listings/driver.md) |

The App content and Data safety answers are in [policy.md](policy.md), and
the permissions each app asks for are in [permissions.md](permissions.md).

## Building

```bash
scripts/build_play.sh               # all four, into release/play/<version>/
scripts/build_play.sh driver        # or some of them
```

Each bundle is signed with the upload key (`android/key.properties`). The
build leaves out the self-updater, because Play updates the apps and forbids
them updating themselves; see `android/app/src/play` and
`lib/core/updates`. The bundles and mapping files are build output and are
not committed.

**Version code:** Play refuses a version code it has already seen. Before
each upload, raise the `+code` in `pubspec.yaml`'s `version`. All four apps
can share it.

## Per app, in the Play Console

1. **Create app**: the name from the listing, App, Free. Accept the
   declarations.
2. **Production** (or **Internal / Closed testing** first): create a
   release, upload `<app>.aab`, and paste the release notes below.
   - On the first upload, accept **Play App Signing**. The key in
     `key.properties` becomes the upload key, and Google holds the signing
     key.
   - Under **App bundle explorer › Downloads**, upload
     `<app>-mapping.txt` as the ReTrace mapping file, so crash stacks are
     readable.
3. **Main store listing**: the name, short and full descriptions, the icon
   (512×512 PNG) and the feature graphic (1024×500 PNG; both paths are in
   the listing), and **screenshots** (at least 2 phone screenshots;
   7-inch and 10-inch tablet ones for Manager and Kitchen, which mostly run
   on tablets). Take them in demo mode.
4. **Store settings**: category Business, contact email, website.
5. **App content**: every item, using the answers in `policy.md`, including
   the privacy policy URL and (for Driver) the account deletion URL.
6. Send for review.

## Firebase and Google sign-in

The apps are registered in the Firebase project `tiptapdelivery-599ac`.
Manager (`za.co.onln.core`) is there already. Add the other three as
Android apps, with the same certificates:

| App | Android package name |
|---|---|
| Upskale Manager | `za.co.onln.core` (done) |
| Upskale Kitchen | `za.co.onln.kitchen` |
| Upskale Coordinator | `za.co.onln.coordinator` |
| Upskale Driver | `za.co.onln.driver` |

Certificate fingerprints to add to each app (Project settings › Your apps ›
Add fingerprint):

| Key | SHA-1 | SHA-256 |
|---|---|---|
| Upload key (`upskale-manager-release.jks`, alias `upload`): local release builds and sideloaded APKs | `C9:2D:F9:B6:5E:DB:CF:F9:41:26:73:D4:07:72:78:88:66:6B:62:76` | `D8:1C:BE:E0:FA:1B:D6:54:B2:C6:A1:33:B5:89:5C:85:C7:2A:F4:51:88:E0:1F:22:AA:5F:19:9B:30:59:47:FF` |
| Debug key (this computer's `~/.android/debug.keystore`): `flutter run` | `BE:86:5B:6D:CB:98:50:0C:EA:C4:08:AC:6C:B4:A8:B6:B6:3A:C8:12` | `E2:D7:14:B3:92:A5:FD:8E:F0:18:74:F1:C5:31:1E:15:B0:03:8A:5A:ED:02:E1:71:71:43:CD:61:C2:80:41:31` |
| Play app signing key: what people install from Play | after the first upload: Play Console › Test and release › App integrity › App signing | same place |

The Play app signing key is a different key for each app, and Google
creates it on the first upload. Without its SHA-1, Google sign-in fails
for everyone who installed from Play.

**Google sign-in (Upskale Driver)**:

1. Firebase › Authentication › Sign-in method: switch on **Google**, with
   `iam.sinyagepr@gmail.com` as the support email.
2. Add the fingerprints above to `za.co.onln.driver` (and the Play one once
   it exists).
3. Download `google-services.json` again and replace
   `android/app/google-services.json`. It now carries the web client ID,
   which the app reads (`default_web_client_id`).
4. The web client ID (Google Cloud › Credentials › "Web client (auto
   created by Google Service)", ending `.apps.googleusercontent.com`) goes
   in live-upskale-labs' `config.DriverAppGoogleClientID`, so every
   business's server accepts the driver app's tokens. A server can also
   set `GOOGLE_CLIENT_IDS` itself. Until one of them is set, the button
   says the business hasn't switched Google sign-in on.

## Release notes (first release)

```
<en-ZA>
First release on Google Play.
</en-ZA>
```

## Links

- Privacy policy: https://upskalelabs.dev/privacy
- Account deletion: https://upskalelabs.dev/delete-account
- Website: https://upskalelabs.dev

These pages are in upskaleapp (`src/site/routes/privacy.tsx`,
`delete-account.tsx`). Deploy the site before you submit, because Play opens
both links during review.

## A business publishing its own apps

When a business builds branded apps (see "Custom builds" in the top-level
README), it publishes them itself. The same steps as above, with its own things:

1. **Its own Play developer account**, and a listing per app it switched on,
   under the packages in its kit. A package can't change once published.
2. **Play App Signing** on (the default). The key Tillset made or took in is
   the *upload* key; Play keeps the signing key, so a lost upload key can be
   reset through Play. Sideloaded APKs have no such rescue: back the key up
   from Tillset's Your apps page.
3. **Its own Firebase project** for push, with an Android app for each package,
   given the upload key's SHA-1 and SHA-256 (shown on the Your apps page) and,
   after the first upload, Play's app-signing SHAs. Its `google-services.json`
   goes to the build (Tillset sets it as a GitHub secret, or
   `GOOGLE_SERVICES_JSON_PATH` locally), never into the kit.
4. **A Maps key** restricted to its packages and those SHA-1s, as `MAPS_API_KEY`.
5. **Google sign-in for drivers**: its Firebase project's Web client ID set as
   `GOOGLE_CLIENT_IDS` on its instance, so the tenant API accepts its app's tokens.
6. **Listing art**: `release/brand/<version>/<app>-playstore-icon.png` is the
   512px icon; screenshots and the feature graphic are its own.

## Still to do before submitting

- [ ] **Deploy** the site (privacy and delete-account pages), the tenant
      API (`live-upskale-labs`: drivers may now delete their own account),
      and the control plane.
- [ ] **Screenshots** for each app.
- [ ] **Firebase**: register Kitchen, Coordinator and Driver, switch on
      Google sign-in, download `google-services.json` again and rebuild
      (see "Firebase and Google sign-in" above). Until then those three
      have no push notifications or crash reports, and Driver has no
      Google sign-in.
- [ ] **Maps key**: allow the Play app signing certificate's SHA-1 (App
      integrity page) for each package on the Android Maps key, or the
      driver map shows blank tiles in the Play build.
- [ ] **New personal developer account?** Google requires a closed test
      with at least 12 testers for 14 days before production access.
      Organisation accounts are exempt.
