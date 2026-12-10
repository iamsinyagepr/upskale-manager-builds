# Play Console: App content answers

These are the answers for **App content** (Policy › App content) and the
**Data safety** form, for all four apps. Where an app differs, it says so.
Check each answer against the app as it is when you submit.

## App access (reviewers)

Choose **"All or some functionality is restricted"**, then add these
instructions:

```
The app is for businesses on the Upskale Labs platform, and a device is
normally paired with a code from the business's console. Reviewers can use
every screen without an account through demo mode:

1. Open the app.
2. On the first screen, tap "Try it on demo data instead".
3. Every screen now runs on sample data, with no sign-in and no server.
```

Upskale Driver uses the same instructions: its first screen asks for a
business's code and has the same "Try it on demo data instead" link.

## Ads

No, the apps contain no ads.

## Content rating (IARC questionnaire)

- Category: **Utility, Productivity, Communication, or Other**
- Violence, sexuality, language, controlled substances, gambling: all **No**
- Users interact or share content with each other: **No** (orders and
  messages go between a business and its staff and drivers; nobody posts
  user content to other users)
- Shares the user's location with other users: **Driver: Yes** (the
  business and the customer see a driver's position while an order is out),
  others **No**
- Digital purchases: **No**

The expected rating is Everyone / PEGI 3.

## Target audience

**18 and over** only. These are workplace apps, and the apps don't appeal
to children.

## News app

No.

## Government app

No.

## Financial features

**Manager:** Choose "My app doesn't provide any financial features". Its
till records shop sales and takes card payments through the shop's own card
terminal (Yoco, iKhokha). The app is not a payment service, wallet or lender.
If Play disagrees, the closest answer is "Payments – point of sale".
Kitchen, Coordinator, Driver: none.

## Health apps

None.

## Foreground service permissions

Not needed: the Play builds request no `FOREGROUND_SERVICE_*` permission (see
`permissions.md`). If a later build adds `FOREGROUND_SERVICE_LOCATION`, give
Driver's use case as "User-initiated location sharing": the driver's position
is shared with the business while they carry an order they accepted, and the
sharing stops when it is delivered. Play also asks for a video of this.

## Data safety

Data goes to **the business's own Upskale Labs server** (its tenant API), and
crash reports go to Firebase Crashlytics. Nothing is sold, nothing is used
for ads, and **all data is encrypted in transit (HTTPS)**.

**Is collecting this data required?** Yes, unless the row says optional.

**Can people ask for their data to be deleted?** Yes. Drivers delete their
account in the app (Account › Delete my account); anyone can ask by email.

**Account deletion URL** (Data safety › Data deletion):
https://upskalelabs.dev/delete-account

| Data type | Manager | Kitchen | Coordinator | Driver | Purpose |
|---|---|---|---|---|---|
| Personal info › Name | ✓ | ✓ | ✓ | ✓ | Account management, app functionality |
| Personal info › Email address | ✓ | ✓ | ✓ | ✓ | Account management |
| Personal info › Phone number | ✓ (customers' on orders) | | ✓ (customers') | ✓ (driver's own) | App functionality |
| Personal info › Address | ✓ (delivery addresses on orders) | | ✓ | ✓ (drop-offs) | App functionality |
| Location › Precise location | | | | ✓ (only while carrying an order) | App functionality |
| Location › Approximate location | | | | ✓ | App functionality |
| Financial info › Purchase history | ✓ (shop sales) | ✓ (tickets) | ✓ | ✓ (job earnings) | App functionality |
| App activity › Other actions (orders accepted, shifts) | ✓ | ✓ | ✓ | ✓ | App functionality |
| App info and performance › Crash logs | ✓ | ✓ | ✓ | ✓ | Analytics (Crashlytics) |
| App info and performance › Diagnostics | ✓ | ✓ | ✓ | ✓ | Analytics (Crashlytics) |
| Device or other IDs | ✓ | ✓ | ✓ | ✓ | App functionality (push notification token) |

**Not collected:** photos and videos (the camera only reads a pairing or
join QR code and keeps nothing), audio, contacts, calendar, files,
messages, health, and web browsing.

**Data shared with third parties:** none in Play's sense. The business is the
customer the data is processed for, and Firebase (Google) processes crash
logs and push tokens on our behalf, which counts as a service provider and
not as sharing.

Upskale Driver also needs **driver details** (vehicle make, model, colour
and registration), declared as Personal info › Other info.
