# TipTap Manager — build spec

A single app serving three audiences against one backend, with credentials
deciding what opens:

| Role | Sees | Primary job |
|---|---|---|
| **admin** | everything, every store | onboarding stores and drivers, dispatch oversight |
| **store** | one store (or a few) | live order queue, catalogue, POS |
| **driver** | their own offers and jobs | accept, carry, mark delivered |

The customer app (`frontend/`) and the Go backend (`backend/`) already exist and
are deployed. This document is the contract between them and the new app: the
schema, the API, and — most importantly — **what is not built yet**.

> The React UI is being translated, so this deliberately says almost nothing
> about screens. Where a decision affects the wire, it is here; where it only
> affects layout, it is not.

---

## 1. Read this part first: the backend is not ready

Roughly half of what a manager app needs does not exist. Building against the
current API without reading this section will produce an app that appears to
work and cannot be shipped.

### 1a. Every vendor write is unauthenticated, right now, in production

These routes are **open to the internet** with no token of any kind:

```
POST   /api/v1/stores                         create a store
PATCH  /api/v1/stores/{storeID}               edit any store, incl. prices
PATCH  /api/v1/stores/{storeID}/status        open/close any store
DELETE /api/v1/stores/{storeID}               soft-delete any store
POST   /api/v1/stores/{storeID}/categories    …and every category route
POST   /api/v1/stores/{storeID}/products      …and every product route
PATCH  /api/v1/products/{productID}           edit any price in the catalogue
POST   /api/v1/drivers                        create a driver
PATCH  /api/v1/drivers/{driverID}             edit any driver, incl. phone
DELETE /api/v1/drivers/{driverID}
```

This was a deliberate choice while there was no management app — the comment at
the top of `internal/server/drivers.go` says as much and names itself as the
first thing to lock down. **That time is now.** A store-scoped manager app whose
own backend lets anyone edit a competitor's prices is not scoped at all.

**This is task zero.** Everything else in this document assumes it is done.

### 1b. There is no admin role

`store_staff` has `owner | staff`, scoped to one store. `drivers.user_id` links a
driver. There is **no representation of an administrator** — no table, no column,
no middleware. Section 3 specifies one.

### 1c. There is no way to create a store membership over HTTP

`Users.AddStaff` exists in the repository and is reachable from nothing:

```go
// There is no HTTP route for this yet — memberships are seeded directly.
func (r *Users) AddStaff(ctx, storeID, userID uuid.UUID, role models.StaffRole) error
```

So a store cannot currently be given credentials except by hand-writing a row.
Onboarding is an admin feature that has to be built (§6).

### 1d. Orders cannot be created without a customer account

```go
type CreateOrderParams struct {
    StoreID    uuid.UUID
    CustomerID uuid.UUID   // NOT a pointer
    …
}
```

A walk-in POS sale has no customer. `orders.customer_id` is nullable in the
schema, but the create path is not. §7 covers what has to change.

### 1e. Nothing ever writes `payment_status`

The column exists with `unpaid | paid | refunded | failed` and every order is
created `unpaid`. There is no route to settle one. A POS that takes cash and
cannot record that it took cash is not a POS. §7.3.

### 1f. Live updates are per-order only

`GET /orders/{orderID}/events` is an SSE stream for **one** order. A kitchen
display needs every order for a store on one connection. §5.2.

> Note also: this endpoint was returning 500 on every request until commit
> `77c2c56` — the logging middleware's response wrapper swallowed `http.Flusher`.
> It is fixed and verified, but it is the reason to trust the store feed only
> after you have watched it work.

---

## 2. Identity and how a credential resolves

Auth in **this app** is a session the backend issues, in exchange for an email
and a password it stores itself (`POST /api/v1/auth/sign-in`, backend migration
0017). Firebase authenticates **customers**, in the customer app; nothing here
holds a Google credential.

The server still accepts both kinds of bearer token — a customer arriving with
a Firebase ID token is the reason it exists — but staff, drivers and admins sign
in against the server that grants them their roles, so the credential and the
authorisation come from one place.

Every authenticated request carries:

```http
Authorization: Bearer <session-token>
```

`requireAuth` verifies it and resolves it to a **local `users` row**. Handlers
receive `*models.User` from the request context.

```
session token (this app)          Firebase ID token (customer app)
   └─ verified by the server         └─ verified (RS256, public certs)
       └─ users.id (UUID)  ←─────────────┘  via users.firebase_uid
           ├─ store_staff.user_id   → which stores, and owner|staff
           ├─ drivers.user_id       → which driver they are
           └─ admins                → support | superuser
```

**An account must have a password to sign in here.** One that has only ever
been seen through Firebase has no password row and cannot be given one over
HTTP — an operator creates it with one (Admin → Staff → new staff, where the
password is required), and `cmd/grant` in the backend hands out admin.

**The manager app does not choose its role.** It signs in, calls
`GET /me/roles` (§3.3, new), and renders whatever comes back. A client that lets
the user pick "I am an admin" is choosing a UI, not a permission, and the server
must behave identically either way.

### 2.1 Anonymous users exist

The customer app signs in anonymously on launch and upgrades at checkout, so
`users.is_anonymous` is true for many rows. **The manager app must reject
anonymous sign-in** — an anonymous account can never be staff, a driver, or an
admin, and letting one through produces a signed-in user with no roles and a
blank screen.

---

## 3. Roles: schema to build

### 3.1 Admins

```sql
-- migration 0013_admins.up.sql
CREATE TABLE admins (
    user_id    UUID PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
    -- 'support' can read everything and move orders; 'superuser' can also
    -- create stores, drivers and other admins. Two levels because the
    -- day-to-day job is dispatch oversight, and that should not carry the
    -- ability to delete a store.
    level      TEXT NOT NULL DEFAULT 'support'
                   CHECK (level IN ('support', 'superuser')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
```

Deliberately a table, not a column on `users`: `users` rows are created
automatically on first token sight, and a boolean there would be one careless
`UPDATE` away from granting the world. A separate table makes the grant explicit
and auditable.

**Bootstrapping:** the first admin cannot be created through an admin-only
route. Seed it with a one-off command (`cmd/seed`, or a `go run` against the
DB), and say so in the runbook rather than leaving a public escape hatch.

### 3.2 Store staff — already exists

```sql
CREATE TABLE store_staff (
    store_id   UUID NOT NULL REFERENCES stores (id) ON DELETE CASCADE,
    user_id    UUID NOT NULL REFERENCES users (id)  ON DELETE CASCADE,
    role       TEXT NOT NULL CHECK (role IN ('owner', 'staff')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (store_id, user_id)
);
```

A user may staff **several** stores — the primary key is the pair. The manager
app must handle a store picker rather than assuming one.

`owner` vs `staff` is currently checked nowhere; `requireStoreStaff` accepts
both. If the app is going to hide anything behind ownership (editing prices,
say), the server has to enforce it too, or it is decoration.

### 3.3 `GET /me/roles` — new, and the app's first call

```http
GET /api/v1/me/roles
Authorization: Bearer <token>
```

```json
{
  "user":   { "id": "…", "display_name": "Reggie", "email": "…", "is_anonymous": false },
  "admin":  { "level": "superuser" },
  "stores": [
    { "store_id": "…", "name": "Chicking",       "slug": "chicking",       "role": "owner" },
    { "store_id": "…", "name": "Galitos Caltex", "slug": "galitos-caltex", "role": "staff" }
  ],
  "driver": { "id": "…", "name": "Thabo Nemudzivhadi", "status": "available" }
}
```

`admin` and `driver` are null when they do not apply; `stores` is `[]`. One call,
so the shell can decide what to render without three round trips and three
loading states.

---

## 4. Data model reference

Money is **`int` cents everywhere** — never a float, never a string. The customer
app has one formatter at the display edge and the manager app should do the same.
Currency is per-store (`stores.currency`, `ZAR` throughout).

### 4.1 Store

`GET /api/v1/stores/{storeID}` — accepts a **UUID or a slug**.

```jsonc
{
  "id": "9bfd2482-…", "name": "Galitos Caltex", "slug": "galitos-caltex",
  "description": null, "phone": null, "email": "galitos@tiptap.com",
  "logo_url": "…", "banner_url": "…",
  "display_image_url": "…",        // photo of food; card art, falls back to logo
  "address_line1": null, "city": "Thohoyandou", "region": null,
  "country": "ZA", "postal_code": null,
  "latitude": -22.977764, "longitude": 30.456729,   // null on 4 of 26 live stores
  "currency": "ZAR",
  "markup_rate": 0.13, "markup_type": "percentage", // NOT editable via PATCH
  "cuisines": ["Grilled Chicken", "Burgers"],       // NOT editable via PATCH
  "status": "active",                                // active|inactive|suspended
  "is_open": true,
  "opens_at": "07:00", "closes_at": "21:00",        // "HH:MM", not timestamps

  "delivery_fee_cents": 3000,        // FALLBACK, used when distance is unknown
  "min_order_cents": 0,
  "delivery_base_fee_cents": 3000,
  "delivery_per_km_cents": 1200,
  "delivery_min_fee_cents": 3000,
  "delivery_max_fee_cents": 12000,   // omitted when uncapped
  "delivery_radius_km": 15,          // omitted when unlimited
  "prep_time_minutes": 0,            // 0 on every live store; see below

  "rating": 5, "rating_count": 1,    // written by reviews since migration 0012
  "created_at": "…", "updated_at": "…"
}
```

**Delivery pricing is a formula, not a number.** It has a twin implementation in
Go and Dart that must agree:

```
adjusted_km = haversine(store, customer) × 1.3     // urban road correction
billable_km = ceil(adjusted_km)
fee         = clamp(base + billable_km × per_km, min, max)
```

Null distance — the store has no coordinates, or the order carries none — falls
back to `delivery_fee_cents`. **If the manager app ever displays or edits a fee,
it must use this formula, not a third copy of the arithmetic.** Two copies have
already drifted once and quoted a customer R0,00 on an order that cost R102.

`prep_time_minutes` is 0 on every live store because the seeder never filled it.
The customer app now hides it rather than printing "0 min". A manager app that
lets a store set it truthfully is the fix — and is what would eventually feed
a real ETA.

### 4.2 Order

`GET /api/v1/orders/{orderID}` — accepts a **UUID or an order number**
(`TT260829-00071`). Order numbers are sequential and therefore guessable, which
is why an order you may not see returns **404, not 403**.

```jsonc
{
  "id": "4c870a32-…", "order_number": "TT260829-00071",
  "store_id": "…", "store_name": "Chicking",       // joined on read, not stored
  "customer_id": "…",                               // null on guest/POS orders
  "customer_name": "Thabo Mukwevho",                // free text; may be a recipient
  "customer_phone": "0821234567", "customer_email": null,

  "status": "delivered",
  "payment_status": "unpaid",                       // nothing writes this yet
  "payment_method": "cash",                         // cash|card|mobile_money|wallet
  "fulfilment_type": "delivery",                    // delivery|pickup

  "delivery_address_line1": "Alpheus Malivha Avenue, …",
  "delivery_address_line2": "Unit 12",
  "delivery_city": "Thohoyandou", "delivery_region": null, "delivery_postal_code": null,
  "delivery_latitude": -22.951288, "delivery_longitude": 30.485550,
  "delivery_instructions": "Call when you arrive, Do not knock",

  "driver_id": "…", "driver_name": "Thabo Nemudzivhadi",  // joined on read
  "driver_phone": "+27821119876",
  "assigned_at": "…", "picked_up_at": null,

  "currency": "ZAR",
  "subtotal_cents": 24990, "delivery_fee_cents": 10200,
  "tax_cents": 0, "discount_cents": 0, "tip_cents": 0,
  "total_cents": 35190,
  "markup_cents": 1999,        // TipTap's share, already inside subtotal_cents

  "notes": null,
  "placed_at": "…", "confirmed_at": "…", "delivered_at": "…",
  "cancelled_at": null, "cancellation_reason": null,
  "items": [ /* only on single-order reads, never on list */ ],
  "created_at": "…", "updated_at": "…"
}
```

**`markup_cents` matters for the store's view of money.** `subtotal_cents`
already includes TipTap's 8–13.5% markup; the restaurant is owed
`subtotal_cents − markup_cents`. A payout or takings screen that shows
`subtotal_cents` as the store's earnings is overstating them. See §7.4 for what
this means for POS.

**Line items** appear only on single-order reads — deliberately, so a 50-row
kitchen feed is not 50 orders' worth of items:

```jsonc
"items": [{
  "id": "…", "product_id": "…",       // null once the product is deleted
  "product_name": "Chicken And Strips", // snapshot, never re-read
  "unit_price_cents": 24990, "quantity": 1,
  "addons_total_cents": 0, "line_total_cents": 24990, "markup_cents": 1999,
  "notes": null,
  "addons": [{
    "addon_group_name": "Choose your size", "addon_name": "Large",
    "price_delta_cents": 800, "quantity": 1,
    "children": [ /* nested follow-ups, e.g. "Add a drink" → "Coke" */ ]
  }]
}]
```

Names and prices on an order are **snapshots**. Editing the catalogue must never
rewrite order history, and the manager app must not "helpfully" re-resolve them.

### 4.3 Order status machine

```
pending ──> confirmed ──> preparing ──> ready ──┬─> out_for_delivery ──> delivered
   │            │             │                 └─> delivered            (pickup)
   └─ cancelled/failed at any of the first four; out_for_delivery → delivered|failed only
```

Terminal: `delivered`, `cancelled`, `failed`. Enforced server-side in
`models.OrderStatus.CanTransitionTo`; an illegal move returns **409**, not 422.
The manager app should grey out impossible transitions rather than discover them.

Note `ready → delivered` is legal without `out_for_delivery` — that is a pickup
order being collected, and also a vendor who forgot to mark dispatch.

`out_for_delivery → cancelled` is **not** legal. Cancelling a dispatched order is
a refund conversation, not a status change.

### 4.4 Driver and dispatch

```jsonc
// GET /api/v1/drivers/{driverID}
{
  "id": "…", "user_id": "…",            // null until they sign in
  "name": "Thabo Nemudzivhadi", "phone": "+27821119876",
  "vehicle_type": "motorcycle",          // bicycle|motorcycle|car|van|on_foot
  "vehicle_registration": "LMP 421 L",
  "status": "available",                 // offline|available|busy|suspended
  "latitude": -22.95, "longitude": 30.48, "location_updated_at": "…",
  "rating": 4, "rating_count": 1
}
```

`busy` follows from accepting an order and `suspended` is an operator decision —
**a driver may only set themselves `offline` or `available`** (`CanSelfSet`).

Dispatch is an **offer/accept queue**, not assignment:

```jsonc
// order_assignments
{ "id": "…", "order_id": "…", "driver_id": "…",
  "status": "offered",          // offered|accepted|declined|expired|cancelled
  "offered_at": "…", "responded_at": null, "expires_at": "…",
  "order": { /* embedded on the driver's own offer list */ } }
```

Only `offered` has exits; every other state is terminal. At most one `accepted`
row per order, enforced by a partial unique index — so two drivers tapping accept
at once is safe at the storage layer, and the loser gets **409 `already_assigned`**.
**That 409 is a normal outcome, not an error to log loudly.**

Defaults: sweep every 20s, offers expire after 60s, fan-out 3.

---

## 5. Store surface

### 5.1 The order feed — exists

```http
GET /api/v1/stores/{storeID}/orders?status=&active_only=true&limit=20&cursor=
Authorization: Bearer <token>          # requireAuth + requireStoreStaff
```

`active_only=true` excludes `delivered|cancelled|failed` — the default kitchen
view. Pagination is **keyset, not offset**: pass back `next_cursor` verbatim and
never construct one. Offset paging silently skips and repeats rows on a feed
where orders are arriving, which is exactly this feed.

Every collection uses the same envelope:

```json
{ "data": [ … ], "next_cursor": "eyJjIjoi…" }
```

### 5.2 Live store feed — **to build**

The single most important missing endpoint for this app.

```http
GET /api/v1/stores/{storeID}/events        # SSE, requireAuth + requireStoreStaff
```

The plumbing is already there and does not need inventing:

- Postgres `LISTEN/NOTIFY` on channel `order_status`, raised by a trigger on
  every status change — including one made by hand in psql.
- `events.Broker.SubscribeAll()` already exists and is what the push notifier
  rides; a store stream filters it on `StoreID`, which is already in the payload.

Frames should carry `order_id`, `order_number`, `status`, `at` — thin, like the
customer stream. The client re-reads the order for anything more.

**Do not poll this.** A kitchen display polling every 5s across 26 stores is
strictly worse than one connection each, and the broker was built for this.

**A new order does not currently notify.** The trigger fires on
`INSERT OR UPDATE OF status`, so an insert does raise it — verify that a brand
new `pending` order reaches the stream, because a kitchen display that only
learns about status *changes* will miss the order arriving, which is the one
event that matters most.

### 5.3 Moving an order

```http
PATCH /api/v1/orders/{orderID}/status
{ "status": "preparing", "reason": null }
```

Authorised for **store staff or the order's assigned driver**. `reason` is
recorded on `cancelled`/`failed`.

Errors worth handling distinctly: **409** illegal transition, **422**
`order_rejected` (message is written for a human — show it verbatim), **404**
not yours.

### 5.4 Dispatch from the store

```http
POST   /api/v1/orders/{orderID}/offer          # push it to drivers now
GET    /api/v1/orders/{orderID}/assignments    # who was asked, what they said
DELETE /api/v1/orders/{orderID}/assignment     # take it back off its driver
```

All three are store-staff gated. `POST …/offer` returns **200 with an empty
list** when nobody is on shift — that is a fact about the moment, not an error,
and the sweeper keeps trying.

### 5.5 Catalogue — what the brief calls "services"

> **Assumption, flag it if wrong:** "services" is read here as *what the store
> sells* — its categories, products, option groups and availability. If it means
> the Restaurants / Groceries / Rides verticals instead, this section changes
> shape and the schema does not currently model it at all.

The whole catalogue arrives in **one call**, already shaped for a menu screen:

```http
GET /api/v1/stores/{storeID}/menu       # public; UUID or slug
```

It returns the store, its categories with products nested, an `uncategorised`
bucket (**omitted when empty — walk both or items vanish**), and every product's
`addon_groups` with options and nested follow-up groups resolved. That single
payload is also what makes offline POS practical (§7.1).

Writes are per-resource and currently unauthenticated (§1a):

```
POST/PATCH/DELETE  /stores/{storeID}/categories, /categories/{categoryID}
PUT                /stores/{storeID}/categories/reorder
POST/PATCH/DELETE  /stores/{storeID}/products, /products/{productID}
PATCH              /products/{productID}/availability     # the hot one
GET/PUT            /products/{productID}/addon-groups
POST/PATCH/DELETE  /stores/{storeID}/addon-groups, /addon-groups/{groupID}
POST/PATCH/DELETE  /addon-groups/{groupID}/addons, /addons/{addonID}
```

`PATCH /products/{id}/availability` is separate from the general PATCH because
marking something sold out is the action a kitchen takes twenty times a service.
Give it a one-tap affordance.

**Two catalogue rules the customer app depends on:**

1. **`display_price_cents` is what is rendered and summed — never `price_cents`.**
   The two differ by the store's markup. A manager app editing prices is editing
   `price_cents` (what the restaurant charges); the difference is TipTap's.
   Showing a store `display_price_cents` as "your price" is wrong.
2. A **required option group with no default is left unanswered**, which gates
   "add to cart". Do not auto-select a first option — options carry price deltas,
   so it would quietly change what the customer pays.

PATCH bodies use three-state fields: **absent** leaves a column alone, **null**
clears it, a value sets it. Send only what changed.

Not editable through PATCH today: `markup_rate`, `markup_type`, `cuisines`,
`rating`, `rating_count`, `external_code`. If the manager app needs any of them,
that is a backend change.

---

## 6. Admin surface — to build

| Route | Purpose |
|---|---|
| `GET /api/v1/admin/stores` | every store, including inactive and soft-deleted |
| `POST /api/v1/admin/stores` | onboard (currently the open `POST /stores`) |
| `GET/POST/DELETE /api/v1/admin/stores/{id}/staff` | **grant credentials** — wraps `Users.AddStaff`, which exists and is unreachable |
| `GET /api/v1/admin/orders` | cross-store feed, filterable by store and status |
| `GET/POST/PATCH /api/v1/admin/drivers` | the driver CRUD that is currently open |
| `GET /api/v1/admin/events` | the unfiltered `SubscribeAll` firehose |

Staff granting needs a way to name a user who **has not signed in yet**, since
`users` rows only exist after a first token. Either invite by email and reconcile
on first sign-in, or have the person sign in once and have the admin search
`users` by email. The second is less work and worth doing first.

---

## 7. POS and offline

The hardest part, and the part most likely to be got wrong. An offline POS is not
"the manager app with a cache" — it is a local-first application that happens to
sync.

### 7.1 What can be cached

`GET /stores/{storeID}/menu` returns the entire catalogue in one payload, which
is exactly the shape an offline POS needs. Cache it wholesale, keyed by store,
with the fetch time.

**To build:** an `ETag` / `updated_at` on that response so a reconnecting till can
ask "changed?" instead of re-downloading. Until then, refetch on reconnect and on
a timer.

### 7.2 Offline order creation — schema changes required

```sql
-- migration 0014_pos_orders.up.sql
ALTER TABLE orders
    -- Where the order came from. 'app' is the customer app; 'pos' is a till.
    -- Reporting, refunds and payouts all need to tell them apart, and so does
    -- dispatch: a POS walk-in has nothing to deliver.
    ADD COLUMN channel TEXT NOT NULL DEFAULT 'app'
        CHECK (channel IN ('app', 'pos')),

    -- Client-generated UUID, so replaying a queued sale cannot create it twice.
    -- A till that loses its network mid-POST does not know whether the order
    -- landed; without this the only safe options are "risk a double" or
    -- "risk losing the sale".
    ADD COLUMN client_order_id UUID,

    -- When the till recorded it, which is not when the server heard about it.
    -- A day's takings must be bucketed by the former.
    ADD COLUMN placed_offline_at TIMESTAMPTZ;

CREATE UNIQUE INDEX orders_client_order_id_key
    ON orders (client_order_id) WHERE client_order_id IS NOT NULL;
```

And the create path must change:

- `CreateOrderParams.CustomerID` becomes `*uuid.UUID`. The column is already
  nullable; only Go insists.
- A POS order must skip the **store-open** check (a till taking cash in a closed
  shop is normal) and the **minimum-order** check (that is a delivery minimum).
- `fulfilment_type` for a walk-in: neither `delivery` nor `pickup` describes it.
  Either add `dine_in`/`counter` to the CHECK, or settle on `pickup` and rely on
  `channel`. **Decide before building** — it changes the constraint
  `orders_delivery_address_check`.

### 7.3 Payment — to build

```http
POST /api/v1/orders/{orderID}/payment
{ "payment_status": "paid", "payment_method": "cash", "client_payment_id": "uuid" }
```

Nothing writes `payment_status` today. A POS needs it, and so does any future
gateway. Idempotent on `client_payment_id` for the same reason as §7.2.

### 7.4 The markup question — decide before writing code

Every order computes `markup_cents` from `store.markup_rate` (8–13.5%) because
TipTap brokered it. **A walk-in POS sale was not brokered by anyone.**

Charging platform markup on a customer who walked in off the street is either a
business decision or a bug, and the code cannot tell. Options:

- `markup_rate = 0` for `channel = 'pos'` — the store keeps everything, and POS
  prices differ from app prices for the same item.
- Keep the markup — POS and app prices match, and TipTap earns on counter sales.

Whichever, it must be **explicit in the pricing code with a comment**, because
the next person to read `computeTotal` will otherwise assume it is a bug.

### 7.5 Sync design

A durable, ordered local queue of mutations. Each entry: a client-generated
UUID, the endpoint, the body, an attempt count, and a status.

Rules that matter:

- **Every queued mutation carries a client id, and the server dedupes on it.**
  Retry-on-timeout without this creates duplicate orders; the till cannot
  distinguish "never arrived" from "arrived, reply lost".
- **Replay in order, stop on the first hard failure.** A 409 or 422 will not
  succeed on retry — surface it to the operator, do not spin.
  Retry only 5xx, timeouts and offline.
- **The server is authoritative on money.** It recomputes every total from
  catalogue rows; a client-supplied price is ignored by design. So a POS total
  computed offline against a stale catalogue **can come back different**. Do not
  silently overwrite the printed receipt — surface the difference, the way
  customer checkout now does after its reconcile.
- **Never queue a status change past a terminal state.** Replaying
  `delivered → preparing` fails 409 forever and blocks the queue behind it.

### 7.6 What offline cannot do

Be honest in the UI rather than failing mysteriously:

- No dispatch — offers need the server.
- No live feed — SSE needs a connection.
- No new-customer lookup, no address geocoding, no distance-based fee.
- Catalogue edits should be **blocked**, not queued: two tills editing the same
  price offline is a conflict nobody has specified a resolution for.

---

## 8. Conventions that will bite

- **Money is `int` cents.** The reference mockups render `R159.39000000000001`
  on three screens; that is a float in the money path and it is the bug the
  whole codebase is shaped to avoid.
- **ZAR formats as `R1 234,56`** — comma decimal, space thousands. Distances too:
  `3,4 km`.
- **Errors share one envelope:**
  ```json
  { "error": "validation_failed", "message": "…", "fields": { "phone": "is required" } }
  ```
  `order_rejected` and `not_reviewable` messages are written for a human to read
  — show them verbatim rather than paraphrasing.
- **Unknown JSON fields are rejected** (422). A misspelled key fails loudly
  instead of being silently ignored.
- **Bodies are capped at 1MB.**
- **`{storeID}` and `{orderID}` accept a UUID or a slug / order number.**
- **404 rather than 403** on an order you may not see.
- Base URL: `https://tiptap-backend-production-48ea.up.railway.app/api/v1`.
  Deploys from GitHub `sinyagepr/tiptap-backend` on push to `main`.

---

## 9. Build order

1. **Lock down the open vendor and driver routes** (§1a). Nothing else ships
   until this does.
2. `admins` table + `requireAdmin` (§3.1).
3. `GET /me/roles` (§3.3) — the app's first call, and what makes one binary
   serve three audiences.
4. Admin staff-granting (§6), so a store can be given credentials at all.
5. Store order feed + `GET /stores/{id}/events` (§5.1, §5.2). At this point the
   store app is genuinely useful and can be shipped alone.
6. Catalogue management (§5.5).
7. Driver screens — the routes already exist (`/drivers/me/*`, `/assignments/*`)
   and have **never been exercised end to end**, because doing so needs exactly
   this app.
8. POS: schema (§7.2), payments (§7.3), the markup decision (§7.4), then offline
   sync (§7.5).

Steps 1–5 are a working store manager. 8 is a second product; do not let it hold
up the first.

---

## 10. Open questions

1. **"Services"** — catalogue, or the Restaurants/Groceries/Rides verticals? This
   document assumes the former (§5.5).
2. **POS fulfilment type** — add `dine_in`, or reuse `pickup` with `channel`?
3. **POS markup** — zero-rate counter sales or not (§7.4)?
4. **Does `owner` mean anything?** Currently `owner` and `staff` are treated
   identically by the server.
5. **Multi-store staff** — one user can staff several stores. Store picker, or
   is one-store-per-login enough for now?
6. **Driver onboarding** — who creates the `drivers` row, and how is it linked to
   a `user_id` when the driver first signs in? Nothing does this today.
