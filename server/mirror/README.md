# opendash-releases

A second place for OpenDash and the companion to find their releases when
GitHub's API does not answer them: a 403 rate limit, a scooter on mobile data
(where GitHub never answers and Cloudflare does), or the repository gone. It
speaks the part of GitHub's REST API the apps call, so it is one more base in
their ordered list of update sources (`updateSources` in the signed catalogue
can reorder or replace that list without an app update).

- `GET /gh/repos/{owner}/{repo}/releases/latest` and `…/releases?per_page=N`
  (N 1-10): GitHub's answer, cached 10 minutes, with every asset's
  `browser_download_url` pointing back here. GitHub refusing is a 502, so the
  apps try their next source.
- `GET /gh/asset/{owner}/{repo}/{tag}/{name}`: the release asset, streamed from
  GitHub and cached at Cloudflare's edge for a day. `.apk` and `.json` only.
- `GET /catalog/v1/catalog.json` and `…/catalog.json.sig`: the signed app
  catalogue, from GitHub Pages, cached 10 minutes.
- `GET /themes/v1/index.json`, `…/index.json.sig`, `…/packs/<id>-<n>.odtheme`
  and `…/previews/<id>-<n>.png`: the theme gallery (`opendash-themes`) as its
  GitHub Pages publishes it. The index and its signature are cached 10
  minutes; a pack or preview, whose name changes with every version, a day.
  Any other name is a 404, a file over its size (index 1 MB, signature 1 KB,
  pack 3 MB, preview 512 KB) a 502. The apps take the index only if its
  Ed25519 signature verifies, and each file only if it hashes to what the
  index says.
- Only `abhijithvijayan/opendash`, `abhijithvijayan/opendash-companion` and
  `abhijithvijayan/opendash-link-releases`, plus the GitHub repositories the
  signed catalogue names in an app's `releaseUrl` (read from the catalogue
  this Worker carries, never from the caller), so the dashboard can list and
  fetch a catalogue app when GitHub refuses it without a token (60 an hour
  per address, shared behind a carrier's NAT). For those: `per_page` up to
  100, nothing kept in the store, a file over 300 MB refused. Any other
  repository is a 404. Nothing is logged or stored about who asks.

A moved source cannot make the apps install something else: an APK installs
only if it is signed with the release key.

Optional secret `GITHUB_TOKEN` (`npx wrangler secret put GITHUB_TOKEN`) lifts
GitHub's limit for the Worker's own requests.

```bash
node --test server/mirror/test.mjs
cd server/mirror && npx wrangler deploy
```

## The page riders are sent to

`https://apps.opendash.abhijithvijayan.in` is this Worker under a name the
project owns (`routes` in `wrangler.toml`; the zone is on the same Cloudflare
account). The catalogue's `links.companion`, `links.project` and
`links.issues` name it, so the dashboard's codes lead here, and it can be
pointed at another host without an app release.

- `/`, `/companion`: the newest Companion, OpenDash and OpenDash Link, each
  from here or (while GitHub is asked) from GitHub, with its SHA-256, the
  signing certificates and the community. Read from the same release answers
  the apps get, so a new release appears by itself within about 20 minutes.
  Under them, OpenAuto (`opendash-auto`) and OpenPlay (`opendash-play`),
  OpenDash's own Android Auto and CarPlay: how to install them from
  OpenDash's Apps, their source, licence and upstream, and their file when a
  release is readable (until then, "not available just now"). They are
  catalogue apps here, not one of the three repos above: their release
  answers are kept under `app/<repo>/` as the dashboard's are, their files
  come through `/gh/asset/` only while the signed catalogue names them, and
  their releases carry no facts file, so the SHA-256 shown is GitHub's own
  `digest` of the APK (`opendash-auto-*.apk` / `opendash-play-*.apk`, picked
  by name: a release may carry more than one).
- `/get/<companion|opendash|link|openauto|openplay>`: the newest file itself;
  `?beta=1` the newest of any kind.
- A "Share this page" line: the address in plain text, and a button (shown
  only when its inline script runs) that opens the phone's share sheet or
  copies the address.
- `/report?body=…[&app=companion]`: GitHub's new issue while there is one;
  with `UPSTREAM = "off"`, the same details for the rider to take to the
  community.
- `/shots/*.webp` (`public/shots`): the page's pictures of the dashboard.
  `riding`, `apps` and `diagnostics` are the README's screenshots; `horizons`,
  `cockpit` and `pulse` are the gallery's themes as its check draws them
  (`opendash-themes/build/render/<id>/1280x768-<palette>-riding.png`).
  Replace one with
  `cwebp -q 80 -resize 800 480 <png> -o server/mirror/public/shots/<name>.webp`,
  raise `PAGE_REV` in `src/index.js` and deploy.

The page's code is drawn by `src/qr.js`: the Worker has no dependencies.

## Its own copy, for when GitHub gives nothing

Until 2026-12-22 everything here was fetched from GitHub as it was asked
for, so the mirror would have gone with the repository. Now:

- Each good answer (release lists, the catalogue, theme files) is also kept
  in the `opendash-mirror` R2 bucket, bound as `STORE`.
- A timer every 30 minutes (`warm`) keeps, for each of the three repos, the
  release lists and the files of the newest release and the newest full
  release, plus the catalogue and the theme index with its packs. A file is
  fetched again only when the store has none of that size.
- When GitHub answers 404, fails or is not asked, the kept copy answers.
  GitHub answering always wins.

Set up once: enable R2 on the account (free tier: 10 GB, no charge for
downloads; it asks for a card), then

    npx wrangler r2 bucket create opendash-mirror
    npx wrangler deploy

Without the bucket the deploy fails; without the binding the Worker behaves
as it did before.

### If the repository is taken down

1. In `wrangler.toml`, uncomment `UPSTREAM = "off"` and deploy: GitHub is no
   longer asked, so nothing at that address can answer for OpenDash.
2. Build a release where the keys are (`scripts/release.sh <version>` in
   each repo, with the keystore from its offline copy), then put it in:

       node server/mirror/publish.mjs abhijithvijayan/opendash v0.6.1 \
         dist/opendash-0.6.1.apk dist/opendash-release.json

   Add `--prerelease` for a beta. The companion and OpenDash Link the same
   way, under their own repo names.
3. A new catalogue (a new source, a flagged app) goes in signed, as CI signs
   it today:

       node server/mirror/publish.mjs --catalog catalog.json catalog.json.sig

   Its `updateSources` is how every installed app is told of a new address.

The apps need nothing new for any of this: they already ask this mirror
after GitHub, and install only what is signed with the release key.

## A front door on a bare IP (`front/`)

On the scooter's mobile data, HTTPS stalled after connecting for every named
host tried (GitHub, Google) while 1.1.1.1 by address answered at once
(connection checks, 2026-11-16 and 2026-11-30). workers.dev got through there
too, so this is a spare, not the plan: if names stop passing, any server with a
fixed IP and Node 18+ becomes a source without an app update.

```bash
sh front/make-cert.sh 203.0.113.5     # prints the updateSources entry
ORIGIN=https://203.0.113.5 CERT=cert.pem KEY=key.pem node front/front.mjs
```

The certificate is self-signed for ten years; the apps trust it only by the
SHA-256 in the catalogue entry (`{"url": "https://203.0.113.5/gh",
"certSha256": "…"}`), so no CA is involved and replacing it means a catalogue
update. It forwards `/gh/*` to the Worker (which then hands out asset links
through the front door, `X-Mirror-Origin`), passes on nothing of the caller but
`If-None-Match`, and logs nothing.

### Carrying the IP in the build, not the catalogue

The signed catalogue is public, so putting a bare IP in its `updateSources`
publishes the address. Instead a build can carry the pinned source(s) baked in,
from the `UPDATE_IP_SOURCE` build define — injected at release time from a
GitHub **secret** of that name (both apps' `scripts/release.sh` and
`.github/workflows/release.yml`, like `USAGE_PING_URL`), guarded to the
canonical repo so forks build without it. The value is one entry
`{"url": "https://<ip>/gh", "certSha256": "<64 hex>"}` or a JSON array of them
for several mirrors; only entries with a pin are kept. It ends up only in the
built APK, not the source or the public catalogue. Set it with
`gh secret set UPDATE_IP_SOURCE` (never commit a real address or pin).

Which source actually answered a check is reported, anonymously, by the weekly
usage ping's `upd_src`: `gh`, `mirror1`.., `ip1`.. (by build-list position),
`cat` or `none` — a kind with a number, never an address (`server/usage`).
