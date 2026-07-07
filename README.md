# Dispatch — E-Hailing Platform

A working rider / driver / admin e-hailing system in plain HTML + JS, backed by Supabase
(auth, database, row-level security, and realtime), with live GPS tracking on free
OpenStreetMap + Leaflet maps. No build step, no framework — open the HTML files directly.

## What's included

| File | Purpose |
|---|---|
| `schema.sql` | Full Supabase schema: tables, triggers, RLS policies, realtime |
| `index.html` | Landing page — sign up / log in, routes you to the right app |
| `rider.html` | Request rides, track your driver live, ride history |
| `driver.html` | Go online, accept nearby requests, run the trip, earnings history |
| `admin.html` | Live fleet map, ride ledger with filters, user directory, network stats |
| `assets/style.css` | Shared "dispatch console" design system |
| `assets/app.js` | Supabase client + shared helpers (distance, fare, geocoding) |

Payments are **not wired up yet** — fare is an estimate paid directly to the driver.
Add a payment step later once you decide on a processor (Stripe Connect is the usual
fit for two-sided marketplaces like this).

## 1. Create a Supabase project

1. Go to [supabase.com](https://supabase.com) → New Project.
2. Wait for it to provision, then open **SQL Editor → New query**.
3. Paste the entire contents of `schema.sql` and run it. This creates all tables,
   security policies, and turns on realtime for `rides`, `driver_locations`,
   `ride_events`, and `profiles`.
4. Go to **Project Settings → API** and copy:
   - **Project URL**
   - **anon public key**

## 2. Connect the frontend

Open `assets/app.js` and fill in the two constants at the top:

```js
const SUPABASE_URL = 'https://YOUR-PROJECT-REF.supabase.co';
const SUPABASE_ANON_KEY = 'YOUR-ANON-PUBLIC-KEY';
```

That's the only configuration step — all four HTML files load this one file.

## 3. Turn off email confirmation (for quick local testing)

By default Supabase requires email confirmation before a new user can log in.
For a demo, go to **Authentication → Providers → Email** and turn off
"Confirm email" so sign-up logs you in immediately. Turn it back on before
you launch for real.

## 4. Run it

These are static files — no server needed:

- Double-click `index.html` to open it in a browser, or
- Serve the folder with any static server (e.g. `npx serve .`) so geolocation
  and Leaflet tiles behave consistently across browsers.

Sign up once as a **rider** and once as a **driver** (use two different emails,
or two browser profiles/incognito windows so both sessions stay logged in at once).

## 5. Create an admin account

Admin accounts aren't self-serve. Sign up normally as a rider or driver, then
in the Supabase SQL editor run:

```sql
update public.profiles set role = 'admin'
where id = (select id from auth.users where email = 'you@example.com');
```

Log out and back in — `index.html` will route you to `admin.html`.

## How matching works

- Riders drop a pin (or drag the auto-detected pickup pin) and tap the map to
  set a drop-off. Fare is estimated from straight-line distance.
- Online drivers see all `requested` rides ranked by distance from their live
  location, and tap **Accept**. The accept is a conditional `UPDATE ... WHERE
  status = 'requested'` so if two drivers tap at once, only the first one wins
  — the second gets "that ride was just taken."
- The rider's screen updates in realtime the moment a driver accepts, and
  subscribes to that driver's live location for the rest of the trip.
- Both sides log a step-by-step dispatch log (`ride_events`) driven by a
  database trigger, so the trail of requested → accepted → arrived →
  in_progress → completed is always accurate even if a client disconnects.

## Extending this

- **Routing**: routes are currently a straight line between two points. Swap in
  a routing engine (OSRM, Mapbox Directions, GraphHopper) inside
  `drawRouteFromSelf()` / `updateDriverMarker()` for real turn-by-turn paths.
- **Payments**: add a `payments` table plus a Stripe Connect flow triggered on
  `status = 'completed'`.
- **Push notifications**: pair with a service worker if you want alerts when
  the tab isn't focused.
- **Surge / zone pricing**: adjust `estimateFare()` in `assets/app.js`.
