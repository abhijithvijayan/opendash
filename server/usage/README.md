# opendash-usage

The Cloudflare Worker behind OpenDash's anonymous usage counts and Companion's
community theme ratings. Usage pings go in `pings`: one row per week with
versions and scooter/head-unit details, and no lasting identifier or IP
address. Ratings go in the separate `theme_ratings` table and contain only a
built-in theme ID, a 1–5 score, and a theme-specific hash of the app's random
rating ID. The raw ID and request IP are not stored.

## Corrections within a week

From OpenDash 0.6 on, each ping carries `wcode`, a random code the app makes
afresh for each ISO week (32 hex characters, never reused for another
week, from nothing about the scooter or the rider). The week's first ping
with a code is a row. A later ping with the same code and `new` false is a
correction: the row's app, build, scooter and head unit fields are updated
in place (never `week`, `new`, `country`, `via` or `at`), and its
`corrections` counter goes up, so a release's adoption shows within the
week it ships without a second row. A correction:

- must name the current week (a day either side), where a first ping may
  be up to three days late (400 otherwise);
- carries its own proof of work, each taken once (`correction_proofs`), so
  a replay cannot put an older version back (409);
- is refused once the row has had 3 (403), and does nothing when nothing
  changed or `new` is true, as when a first ping is sent again after a lost
  answer (409, not a second row).

Pings without a code (apps before 0.6) are rows as before. Weekly users
are still rows per week and installs rows with `new`; `/v1/stats` adds
`corrected`, the rows of a week that took a correction. The one thing the
server learns that it did not before: that one install changed version
within a week.

## Fakes

The app is open source, so nothing it holds can prove a ping came from a
real scooter. Faking many pings is made to cost work instead, and fakes
are made easy to see:

- every ping carries a 22-bit SHA-256 proof of work over its own text (a
  few seconds on the head unit, done once a week), and each proof is
  accepted once;
- a ping must name the current week, so pings cannot be made in advance;
- one address may send about 5 a minute (Cloudflare's rate limiter keys on
  the address in memory and stores nothing; it is approximate);
- `/v1/stats` counts, per week, how many pings name a version that was
  actually released on GitHub (`released`, null while the repo is private),
  and marks `suspect` a week far above the four before it.

## Theme ratings

OpenDash and Companion read public averages from
`GET /v1/ratings?themes=classic,apex`. Either can submit `POST /v1/rating`
with a 1–5 score and a random 256-bit ID stored in that app installation.
The Worker hashes the ID together with the theme, then uses
`(theme, voter_hash)` as the unique key. A repeat vote updates that row, so it
does not add another count; theme-specific hashes prevent votes from being
linked across different themes. Each app creates its ID only when the rider
submits their first vote. The vote sends no VIN, MAC address or scooter
details. The **Count this install** setting does not control ratings.

The themes that may be rated are one list, `RATING_THEMES` in `src/index.js`;
`GET /v1/ratings` answers it as `themes` (and every theme's summary when no
`themes` is asked), and both apps offer a rating only for those ids. A vote
or a merge carries 18 bits of proof of work (`RATING_BITS`), a few seconds on
the head unit.

One vote per scooter and phone: a scooter on its own votes with its own ID.
When a phone pairs, it derives the pair's ID as HMAC-SHA-256 of its own
secret over the scooter's published rating key, so neither secret leaves its
app, and the scooter votes as the pair from then on, keeping its own ID. The
IDs either side voted with before are merged into the pair's by
`POST /v1/rating/pair` (the phone does it while online, the scooter when it
is), and the scooter keeps each until a merge is confirmed.

Companion only offers voting for the theme its connected, verified OpenDash
reports as active. OpenDash offers voting for its currently kept theme.
Since both clients are open source, the Worker cannot prove that a vote came
from a real scooter. It requires the same 22-bit proof of work and applies an
approximate 30-request-per-minute address limit; the
address is handled in memory by Cloudflare's rate limiter and not written to
D1. Public reads return only the average and count.

## Test

```bash
node --test server/usage/test.mjs
```

## Deploy

```bash
cd server/usage
npx wrangler login
npx wrangler d1 create opendash-usage        # put the id in wrangler.toml
npx wrangler d1 execute opendash-usage --remote --file schema.sql
# An existing database made before the Android column:
#   npx wrangler d1 execute opendash-usage --remote --file migrations-0002-android.sql
# Each later migrations-000N-*.sql once, in order, before deploying the
# Worker that writes its columns (0005: the theme in use; 0006: the eMMC;
# 0007: the week code, corrections and correction_proofs; 0008: theme ratings;
# 0009: the protections; 0010: the update source that last answered, upd_src;
# 0011: how far over-the-air updates got in the week, link; 0012: whether
# Ola's drive-mode switch-off of mobile data was found on, lte).
# Existing database: npx wrangler d1 execute opendash-usage --remote --file migrations-0012-lte.sql
npx wrangler secret put STATS_TOKEN --name "$USAGE_WORKER"   # any long random string; keep it, it cannot be read back
npx wrangler deploy --name "$USAGE_WORKER" --var VIA:v2
```

`$USAGE_WORKER` is the Worker's name, kept out of this repository (it is
in the Cloudflare dashboard). `wrangler.toml` names no Worker on purpose:
a deploy without `--name` fails rather than create or update another one.
Every deploy of a change to `src/` goes to it, after the migration that
adds the change's column.

### The old address

The address built into apps before 0.3.4 was in the source, and forks
copied it. Since 0.3.4 the address comes from the release workflow only,
and points at the Worker above; each row's `via` says which deployment
took it (`legacy` for the old one, `v2` for this). The old Worker was
retired on 2026-11-30, when all 825 rows had come in through `v2` and
none through it: `npx wrangler delete --name opendash-usage` removes it
and leaves the database alone (decline if asked to delete bound
resources).

Set the deployed address followed by `/v1/ping` as the repository secret
`USAGE_PING_URL` (Settings → Secrets and variables → Actions; a variable of
that name works too). It still ends up in every APK.
The release workflow builds it in with `--dart-define=USAGE_PING_URL`;
a build without it (a fork, a local or `deploy.sh` build) sends no ping.
For a release built by hand: `USAGE_PING_URL=… scripts/release.sh <version>`.
Companion uses the same setting to reach `/v1/ratings` and `/v1/rating` on
this Worker. Builds without the setting do not fetch or submit ratings.

## Read the numbers

```bash
curl -sS -H "Authorization: Bearer $STATS_TOKEN" https://<worker>/v1/stats | jq
```

`<worker>` is the address in `USAGE_PING_URL`, without `/v1/ping`. Some
DNS filters block `workers.dev` addresses and answer with a block page
whose certificate curl refuses; `--doh-url https://1.1.1.1/dns-query`
gets past one for this request.

Or ask D1 directly:

```bash
npx wrangler d1 execute opendash-usage --remote --command \
  "SELECT week, COUNT(*) users, SUM(new) new FROM pings GROUP BY week ORDER BY week DESC"
```

To drop a burst of fakes after the fact, delete that week's rows whose
`at` falls in the burst.
