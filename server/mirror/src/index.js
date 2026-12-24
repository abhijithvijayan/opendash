// A second place to find OpenDash and companion releases when GitHub's API
// does not answer the app: a 403 rate limit, a scooter on mobile data (GitHub
// never answers there, Cloudflare does), or the repository gone. It speaks the
// part of GitHub's REST API the apps call, so to them it is just another base.
// What makes a moved source safe is in the apps: an APK installs only if it is
// signed with the release key.
//
// "The repository gone" was not true until 2026-12-22: everything here was
// fetched from GitHub as it was asked for, so the mirror went with it. Now
// each good answer is also kept in the STORE bucket (R2), a timer keeps the
// newest releases, the catalogue and the themes there whether or not anybody
// asks (`warm`), and an answer GitHub no longer gives comes from the store.
// With UPSTREAM = "off" GitHub is not asked at all: the store is then filled
// by hand (publish.mjs). Without a STORE binding it behaves as it always did.

export const REPOS = new Set([
  'abhijithvijayan/opendash',
  'abhijithvijayan/opendash-companion',
  // OpenDash Link's signed APKs (binaries only; its source is not public).
  'abhijithvijayan/opendash-link-releases',
]);
const API_TTL = 600;
const ASSET_TTL = 86400;

// The apps of the signed catalogue are listed and fetched here too: GitHub
// lets a client without a token ask 60 times an hour per address, and riders
// on a carrier share addresses, so an install was refused as "GitHub is
// busy" (2026-12-22). Only a repository the catalogue names in an app's
// `releaseUrl`, read from the catalogue this Worker carries, never from the
// caller: this is no open GitHub proxy. Their files are capped.
//
// A catalogue app can be taken down as OpenDash's own could, so its release
// list is kept in the store under `app/<repo>/` as ours are, and of its files
// only those a rider has fetched from here (marked `want/`), of its newest
// such release: the timer copies them in and drops the older release's, so
// the store holds one release's few APKs per app, not their history.
export const APP_ASSET_MAX = 300 * 1024 * 1024;
const APP_LIST_MAX = 100;
const GITHUB_RELEASES = /^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/releases\/?$/;

// Every GitHub repository an app of [doc] names in a `releaseUrl`, at any
// depth under `apps`, as `owner/repo` in lower case.
export function catalogRepos(doc) {
  const out = new Set();
  const walk = (v, depth) => {
    if (depth > 6 || v === null || typeof v !== 'object') return;
    for (const [k, x] of Object.entries(v)) {
      if (k === 'releaseUrl' && typeof x === 'string') {
        const m = x.match(GITHUB_RELEASES);
        if (m && m[1] !== '.' && m[1] !== '..' && m[2] !== '.' && m[2] !== '..') out.add(`${m[1]}/${m[2]}`.toLowerCase());
      } else {
        walk(x, depth + 1);
      }
    }
  };
  walk(doc?.apps, 0);
  return out;
}

async function appRepos(env, ctx) {
  try {
    const res = await catalog(env, ctx, 'catalog.json');
    return res.status === 200 ? catalogRepos(await res.json()) : new Set();
  } catch {
    return new Set();
  }
}

// OpenDash's own Android Auto and CarPlay apps: served as catalogue apps
// even before the published catalogue names them, so an install on mobile
// data has the mirror to fall back on from the day their releases exist.
export const OWN_APP_REPOS = new Set([
  'abhijithvijayan/opendash-auto',
  'abhijithvijayan/opendash-play',
]);

// Whether [repo] is served here: 'own' (OpenDash's, kept in the store),
// 'app' (a catalogue app's, or one of [OWN_APP_REPOS]), or null.
async function served(env, ctx, repo) {
  if (REPOS.has(repo)) return 'own';
  if (OWN_APP_REPOS.has(repo.toLowerCase())) return 'app';
  return (await appRepos(env, ctx)).has(repo.toLowerCase()) ? 'app' : null;
}

import { APPS, DEFAULT_LINKS, homePage, reportPage } from './page.js';

const notFound = () => new Response('not found', { status: 404 });

const live = (env) => env.UPSTREAM !== 'off';

function keep(env, ctx, key, body, type) {
  if (!env.STORE) return;
  ctx.waitUntil(env.STORE.put(key, body, { httpMetadata: { contentType: type } }).catch(() => {}));
}

async function kept(env, key) {
  if (!env.STORE) return null;
  try {
    return await env.STORE.get(key);
  } catch {
    return null;
  }
}

async function upstream(url, init) {
  try {
    return await fetch(url, init);
  } catch {
    return new Response(null, { status: 599 });
  }
}

async function sha1(text) {
  const d = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function rewriteAssets(release, origin, repo) {
  for (const a of release.assets ?? []) {
    a.browser_download_url = `${origin}/gh/asset/${repo}/${encodeURIComponent(release.tag_name)}/${encodeURIComponent(a.name)}`;
  }
  return release;
}

// GitHub's answer for [url], kept under [key]; the kept one when GitHub
// gives none (gone, refusing, or not asked).
async function upstreamJson(url, env, ctx, key) {
  const cache = caches.default;
  const at = new Request(url);
  let res = live(env) ? await cache.match(at) : null;
  if (!res && live(env)) {
    const headers = { 'User-Agent': 'opendash-releases', Accept: 'application/vnd.github+json' };
    if (env.GITHUB_TOKEN) headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    const up = await upstream(url, { headers });
    if (up.status === 200 || up.status === 404) {
      const text = await up.text();
      res = new Response(text, {
        status: up.status,
        headers: { 'Content-Type': 'application/json', 'Cache-Control': `public, max-age=${API_TTL}` },
      });
      ctx.waitUntil(cache.put(at, res.clone()));
      if (up.status === 200 && key) keep(env, ctx, key, text, 'application/json');
    }
  }
  if (res?.status === 200) return { status: 200, text: await res.text() };
  const stored = key ? await kept(env, key) : null;
  if (stored) return { status: 200, text: await stored.text(), stored: true };
  return { status: res ? res.status : 502 };
}

// A front door on a bare IP (vps/) forwards here and names itself, so the
// asset links it hands out lead back through it, not to workers.dev. It only
// changes the caller's own answer.
export function originFor(request, url) {
  const front = request.headers.get('X-Mirror-Origin');
  if (front && /^https:\/\/(\d{1,3}(\.\d{1,3}){3}|\[[0-9a-fA-F:]+\])(:\d{1,5})?$/.test(front)) return front;
  return url.origin;
}

const LIST = 10;
const apiKey = (repo, path) => `api/${repo}/${path === 'releases' ? 'releases' : 'latest'}`;
const assetKey = (repo, tag, name) => `asset/${repo}/${tag}/${name}`;

const appKey = (repo) => `app/${repo.toLowerCase()}`;
const appListKey = (repo, path, n) => `${appKey(repo)}/${path === 'releases' ? `releases-${n <= LIST ? LIST : APP_LIST_MAX}` : 'latest'}`;
const appPart = (tag, name) => `${encodeURIComponent(tag)}/${encodeURIComponent(name)}`;
const appFileKey = (repo, tag, name) => `${appKey(repo)}/file/${appPart(tag, name)}`;
const appWantKey = (repo, tag, name) => `${appKey(repo)}/want/${appPart(tag, name)}`;

async function api(request, env, ctx, repo, path, url, kind) {
  let from;
  let n = LIST;
  if (path === 'releases/latest') {
    from = `https://api.github.com/repos/${repo}/releases/latest`;
  } else if (path === 'releases') {
    // An app's newest APK can be far down its list (Brave's nightlies), so
    // an app may ask for up to 100, in two sizes of answer to cache.
    const max = kind === 'own' ? LIST : APP_LIST_MAX;
    n = Number(url.searchParams.get('per_page') ?? '30');
    if (!Number.isInteger(n) || n < 1 || n > max) return new Response(`per_page 1-${max}`, { status: 400 });
    // Always the whole list, cut to what was asked: one answer to keep.
    from = `https://api.github.com/repos/${repo}/releases?per_page=${n <= LIST ? LIST : APP_LIST_MAX}`;
  } else {
    return notFound();
  }
  const up = await upstreamJson(from, env, ctx, kind === 'own' ? apiKey(repo, path) : appListKey(repo, path, n));
  if (up.status === 404) return notFound();
  if (up.status !== 200) return new Response('upstream unavailable', { status: 502 });
  let parsed = JSON.parse(up.text);
  if (Array.isArray(parsed)) parsed = parsed.slice(0, n);
  const origin = originFor(request, url);
  const body = JSON.stringify(
    Array.isArray(parsed) ? parsed.map((r) => rewriteAssets(r, origin, repo)) : rewriteAssets(parsed, origin, repo),
  );
  const etag = `"${await sha1(body)}"`;
  if (request.headers.get('If-None-Match') === etag) return new Response(null, { status: 304, headers: { ETag: etag } });
  return new Response(body, { headers: { 'Content-Type': 'application/json', ETag: etag, 'Cache-Control': 'no-store' } });
}

const assetType = (name) => (name.endsWith('.apk') ? 'application/vnd.android.package-archive' : 'application/json');
const assetUrl = (repo, tag, name) => `https://github.com/${repo}/releases/download/${encodeURIComponent(tag)}/${encodeURIComponent(name)}`;

// [body] cut off with an error past [max] bytes: an upstream that gave no
// length, or a wrong one, is held to the cap all the same.
function capped(body, max) {
  let n = 0;
  return body.pipeThrough(
    new TransformStream({
      transform(chunk, c) {
        n += chunk.byteLength;
        if (n > max) c.error(new Error('too large'));
        else c.enqueue(chunk);
      },
    }),
  );
}

async function asset(env, repo, tag, name, kind = 'own', ctx = null) {
  if (!name.endsWith('.apk') && !name.endsWith('.json')) return notFound();
  const headers = new Headers({ 'Content-Type': assetType(name), 'Cache-Control': `public, max-age=${ASSET_TTL}` });
  let status = 502;
  if (live(env)) {
    const up = await upstream(assetUrl(repo, tag, name), {
      headers: { 'User-Agent': 'opendash-releases' },
      redirect: 'follow',
      cf: { cacheEverything: true, cacheTtl: ASSET_TTL },
    });
    if (up.status === 200) {
      const len = up.headers.get('Content-Length');
      if (kind === 'app') {
        if (len && !(Number(len) <= APP_ASSET_MAX)) return new Response('upstream file too large', { status: 502 });
        if (len) headers.set('Content-Length', len);
        // A mark, no bytes and nothing of who asked: the timer keeps the file.
        if (env.STORE && ctx && name.endsWith('.apk')) ctx.waitUntil(env.STORE.put(appWantKey(repo, tag, name), '').catch(() => {}));
        return new Response(up.body ? capped(up.body, APP_ASSET_MAX) : null, { headers });
      }
      if (len) headers.set('Content-Length', len);
      return new Response(up.body, { headers });
    }
    if (up.status === 404) status = 404;
  }
  const stored = await kept(env, kind === 'app' ? appFileKey(repo, tag, name) : assetKey(repo, tag, name));
  if (stored) {
    headers.set('Content-Length', String(stored.size));
    return new Response(stored.body, { headers });
  }
  return status === 404 ? notFound() : new Response('upstream unavailable', { status: 502 });
}

// The newest release in as few bytes as say it: its version and build, and
// nothing else. On a scooter's own mobile data the first part of an answer
// arrives and the rest never does (measured: about 1.3 KB of a download, then
// nothing), so the full release answer above, at 30 KB, is lost there while
// this one fits. It lets a scooter know an update exists and ask its rider
// for Wi-Fi; the update itself still needs Wi-Fi or the companion.
export async function newest(env, ctx, repo, beta) {
  // Stable is GitHub's own "latest" (the newest ten can all be betas); with
  // beta, the newest of the list, which is whichever kind came last.
  const path = beta ? 'releases' : 'releases/latest';
  const up = await upstreamJson(`https://api.github.com/repos/${repo}/${beta ? `releases?per_page=${LIST}` : 'releases/latest'}`, env, ctx, apiKey(repo, path));
  if (up.status === 404) return notFound();
  if (up.status !== 200) return new Response('upstream unavailable', { status: 502 });
  const parsed = JSON.parse(up.text);
  const release = Array.isArray(parsed) ? parsed.find((r) => !r.draft) : parsed;
  const file = (release?.assets ?? []).find((a) => /-release\.json$/.test(a.name));
  if (!file) return notFound();
  const res = await asset(env, repo, release.tag_name, file.name);
  if (res.status !== 200) return new Response('upstream unavailable', { status: 502 });
  let facts;
  try {
    facts = JSON.parse(await res.text());
  } catch {
    return new Response('upstream unavailable', { status: 502 });
  }
  const build = Number(facts.build);
  if (!Number.isInteger(build) || build < 1 || typeof facts.version !== 'string' || !/^[0-9A-Za-z.+-]{1,40}$/.test(facts.version)) {
    return new Response('upstream unavailable', { status: 502 });
  }
  return new Response(JSON.stringify({ version: facts.version, build }), {
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

// The signed catalogue, from GitHub Pages: on the scooter's mobile data Pages
// is as unreachable as the API, and the catalogue is what names a new source.
// Its Ed25519 signature is checked by the apps, so any host may carry it.
export const CATALOG_FILES = new Set(['catalog.json', 'catalog.json.sig']);
const CATALOG_UPSTREAM = 'https://abhijithvijayan.github.io/opendash/catalog/v1/';

// A file of a GitHub Pages site, kept under [key]; the kept one when Pages
// gives none.
async function page(env, ctx, from, key, { type, ttl, max }) {
  const cache = caches.default;
  const at = new Request(from);
  let res = live(env) ? await cache.match(at) : null;
  let status = 502;
  if (!res && live(env)) {
    const up = await upstream(from, { headers: { 'User-Agent': 'opendash-releases' } });
    if (up.status === 200) {
      const body = await up.arrayBuffer();
      if (body.byteLength > max) return new Response('upstream file too large', { status: 502 });
      res = new Response(body, { headers: { 'Content-Type': type, 'Cache-Control': `public, max-age=${ttl}` } });
      ctx.waitUntil(cache.put(at, res.clone()));
      keep(env, ctx, key, body, type);
    } else if (up.status === 404) {
      status = 404;
    }
  }
  if (res) return res;
  const stored = await kept(env, key);
  if (stored) return new Response(stored.body, { headers: { 'Content-Type': type, 'Cache-Control': `public, max-age=${ttl}` } });
  return status === 404 ? notFound() : new Response('upstream unavailable', { status: 502 });
}

async function catalog(env, ctx, name) {
  if (!CATALOG_FILES.has(name)) return notFound();
  return page(env, ctx, CATALOG_UPSTREAM + name, `catalog/${name}`, {
    type: name.endsWith('.json') ? 'application/json' : 'application/octet-stream',
    ttl: API_TTL,
    max: 4 * 1024 * 1024,
  });
}

// The theme gallery's published tree, from its GitHub Pages: the signed
// index, its signature, and the packs and previews it names. The apps check
// the index's Ed25519 signature and each file's SHA-256 from it, so any host
// may carry them. A pack or preview never changes under its name (a new
// version is a new name), so those are kept longer than the index.
const THEMES_UPSTREAM = 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/';
const THEMES_FILE_TTL = 86400;
export const THEMES_MAX_BYTES = 3 * 1024 * 1024;

export function themesFile(path) {
  if (path === 'index.json') return { type: 'application/json', ttl: API_TTL, max: 1024 * 1024 };
  if (path === 'index.json.sig') return { type: 'application/octet-stream', ttl: API_TTL, max: 1024 };
  if (/^packs\/[a-z][a-z0-9-]{2,23}-[0-9]{1,9}\.odtheme$/.test(path)) return { type: 'application/json', ttl: THEMES_FILE_TTL, max: THEMES_MAX_BYTES };
  if (/^previews\/[a-z][a-z0-9-]{2,23}-[0-9]{1,9}\.png$/.test(path)) return { type: 'image/png', ttl: THEMES_FILE_TTL, max: 512 * 1024 };
  return null;
}

async function themes(env, ctx, path) {
  const file = themesFile(path);
  if (!file) return notFound();
  return page(env, ctx, THEMES_UPSTREAM + path, `themes/${path}`, file);
}

// What the timer keeps, whether or not anybody asks: each repo's release
// answers, the files of its newest release of each kind (a file is fetched
// again only when the store has none of that size), the catalogue, and the
// theme index with a few of its files not yet kept. Bounded, so one run
// stays inside a free Worker's subrequests; the next run goes on.
const WARM_THEME_FILES = 12;

export async function warm(env, ctx) {
  if (!env.STORE || !live(env)) return { kept: 0 };
  let count = 0;
  for (const repo of REPOS) {
    await upstreamJson(`https://api.github.com/repos/${repo}/releases/latest`, env, ctx, apiKey(repo, 'releases/latest'));
    const list = await upstreamJson(`https://api.github.com/repos/${repo}/releases?per_page=${LIST}`, env, ctx, apiKey(repo, 'releases'));
    if (list.status !== 200 || list.stored) continue;
    let all;
    try {
      all = JSON.parse(list.text).filter((r) => !r.draft);
    } catch {
      continue;
    }
    const wanted = [all[0], all.find((r) => !r.prerelease)].filter((r, i, a) => r && a.indexOf(r) === i);
    for (const release of wanted) {
      for (const a of release.assets ?? []) {
        if (!a.name.endsWith('.apk') && !a.name.endsWith('.json')) continue;
        const key = assetKey(repo, release.tag_name, a.name);
        const have = await env.STORE.head(key);
        if (have && have.size === a.size) continue;
        const up = await upstream(assetUrl(repo, release.tag_name, a.name), { headers: { 'User-Agent': 'opendash-releases' }, redirect: 'follow' });
        if (up.status !== 200) continue;
        await env.STORE.put(key, up.body, { httpMetadata: { contentType: assetType(a.name) } });
        count++;
      }
    }
  }
  for (const name of CATALOG_FILES) await catalog(env, ctx, name);
  count += await warmApps(env, ctx);
  const index = await themes(env, ctx, 'index.json');
  await themes(env, ctx, 'index.json.sig');
  if (index.status === 200) {
    let packs = [];
    try {
      packs = (await index.clone().json()).packs ?? [];
    } catch {}
    let left = WARM_THEME_FILES;
    for (const p of packs) {
      for (const path of [p.url, p.preview]) {
        if (left === 0 || typeof path !== 'string' || !themesFile(path)) continue;
        if (await env.STORE.head(`themes/${path}`)) continue;
        await themes(env, ctx, path);
        left--;
        count++;
      }
    }
  }
  return { kept: count };
}

// For each catalogue app: the files riders fetched of its newest release
// they fetched, copied into the store (a few per run), and once that
// release is whole there, the older releases' files and marks dropped.
const WARM_APP_FILES = 4;

async function listAll(env, prefix) {
  const out = [];
  let cursor;
  do {
    const page = await env.STORE.list({ prefix, cursor });
    out.push(...page.objects);
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return out;
}

export async function warmApps(env, ctx) {
  if (!env.STORE?.list || !live(env)) return 0;
  let left = WARM_APP_FILES;
  let count = 0;
  for (const repo of await appRepos(env, ctx)) {
    try {
      const want = `${appKey(repo)}/want/`;
      const marks = (await listAll(env, want)).map((o) => {
        const [tag, name] = o.key.slice(want.length).split('/').map(decodeURIComponent);
        return { tag, name, at: new Date(o.uploaded ?? 0).getTime() };
      });
      if (!marks.length) continue;
      let order = [];
      for (const n of [LIST, APP_LIST_MAX]) {
        const listed = await kept(env, appListKey(repo, 'releases', n));
        if (!listed) continue;
        try {
          order = JSON.parse(await listed.text()).filter((r) => !r.draft).map((r) => r.tag_name);
          break;
        } catch {}
      }
      const rank = (t) => (order.includes(t) ? order.indexOf(t) : Infinity);
      const tag = marks.slice().sort((a, b) => rank(a.tag) - rank(b.tag) || b.at - a.at)[0].tag;
      let whole = true;
      for (const m of marks.filter((x) => x.tag === tag)) {
        const key = appFileKey(repo, m.tag, m.name);
        if (await env.STORE.head(key)) continue;
        if (left === 0) {
          whole = false;
          continue;
        }
        left--;
        const up = await upstream(assetUrl(repo, m.tag, m.name), { headers: { 'User-Agent': 'opendash-releases' }, redirect: 'follow' });
        const len = Number(up.headers.get('Content-Length'));
        if (up.status !== 200 || !(len > 0 && len <= APP_ASSET_MAX)) {
          whole = false;
          continue;
        }
        await env.STORE.put(key, up.body, { httpMetadata: { contentType: assetType(m.name) } });
        count++;
      }
      if (!whole) continue;
      const files = `${appKey(repo)}/file/`;
      const stale = [...(await listAll(env, files)).map((o) => [o.key, o.key.slice(files.length)]), ...marks.map((m) => [appWantKey(repo, m.tag, m.name), appPart(m.tag, m.name)])]
        .filter(([, part]) => decodeURIComponent(part.split('/')[0]) !== tag)
        .map(([key]) => key);
      if (stale.length) await env.STORE.delete(stale);
    } catch {
      // One app's trouble does not stop the others.
    }
  }
  return count;
}

// --- The page riders are sent to (page.js): the apps, each from
// GitHub or from here, on an address the project owns.

const PAGE_TTL = 600;
// Raised when the page's own markup changes, so a deploy shows at once
// and not when the kept copy runs out.
const PAGE_REV = 6;
const HTML = {
  'Content-Type': 'text/html; charset=utf-8',
  'Cache-Control': `public, max-age=${PAGE_TTL}`,
  'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
};

// One release as the page shows it; null when it has no APK ([apkName]: the
// one that is the app, when a release can carry more).
async function shown(env, repo, release, origin, apkName = /\.apk$/) {
  if (!release || release.draft) return null;
  const apk = (release.assets ?? []).find((a) => typeof a.name === 'string' && a.name.endsWith('.apk') && apkName.test(a.name));
  const facts = (release.assets ?? []).find((a) => typeof a.name === 'string' && /-release\.json$/.test(a.name));
  if (!apk || typeof release.tag_name !== 'string') return null;
  let version = release.tag_name.replace(/^v/, '');
  let sha256 = '';
  if (facts) {
    try {
      const res = await asset(env, repo, release.tag_name, facts.name);
      const j = res.status === 200 ? JSON.parse(await res.text()) : null;
      if (j && typeof j.version === 'string' && /^[0-9A-Za-z.+-]{1,40}$/.test(j.version)) version = j.version;
      if (j && typeof j.sha256 === 'string' && /^[0-9a-fA-F]{64}$/.test(j.sha256)) sha256 = j.sha256.toLowerCase();
    } catch {
      // The page says less; the download is still offered.
    }
  }
  // A release without a facts file (OpenAuto's, OpenPlay's): GitHub's own
  // digest of the file.
  if (!sha256 && typeof apk.digest === 'string' && /^sha256:[0-9a-fA-F]{64}$/.test(apk.digest)) sha256 = apk.digest.slice(7).toLowerCase();
  const d = new Date(release.published_at ?? '');
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return {
    version,
    tag: release.tag_name,
    date: Number.isNaN(d.getTime()) ? '' : `${d.getUTCDate()} ${months[d.getUTCMonth()]} ${d.getUTCFullYear()}`,
    size: Number(apk.size) || 0,
    direct: `${origin}/gh/asset/${repo}/${encodeURIComponent(release.tag_name)}/${encodeURIComponent(apk.name)}`,
    sha256,
  };
}

// The newest full release of [repo], and the newest release of any kind when
// that is a later beta. A catalogue app's (OpenAuto, OpenPlay) is read and
// kept as the dashboard's own asking keeps it.
export async function newestOf(env, ctx, repo, origin, apkName) {
  const key = (path) => (REPOS.has(repo) ? apiKey(repo, path) : appListKey(repo, path, LIST));
  const parse = (up) => {
    try {
      return up.status === 200 ? JSON.parse(up.text) : null;
    } catch {
      return null;
    }
  };
  const [latest, list] = await Promise.all([
    upstreamJson(`https://api.github.com/repos/${repo}/releases/latest`, env, ctx, key('releases/latest')),
    upstreamJson(`https://api.github.com/repos/${repo}/releases?per_page=${LIST}`, env, ctx, key('releases')),
  ]);
  const all = parse(list);
  const first = Array.isArray(all) ? all.find((r) => !r.draft) : null;
  const full = parse(latest) ?? (Array.isArray(all) ? all.find((r) => !r.draft && !r.prerelease) : null);
  const stable = await shown(env, repo, full, origin, apkName);
  const beta = first && first.prerelease && first.tag_name !== full?.tag_name ? await shown(env, repo, first, origin, apkName) : null;
  return { stable, beta };
}

// The project's own links, as the signed catalogue lists them.
async function followLinks(env, ctx) {
  try {
    const res = await catalog(env, ctx, 'catalog.json');
    const links = res.status === 200 ? (await res.json()).links : null;
    const out = {};
    for (const name of Object.keys(DEFAULT_LINKS)) {
      if (typeof links?.[name] === 'string' && /^https:\/\/[^\s"<>]+$/.test(links[name])) out[name] = links[name];
    }
    return Object.keys(out).length ? out : DEFAULT_LINKS;
  } catch {
    return DEFAULT_LINKS;
  }
}

async function home(request, env, ctx, url) {
  const origin = originFor(request, url);
  const at = new Request(`${url.origin}/__page?rev=${PAGE_REV}&origin=${encodeURIComponent(origin)}&up=${live(env) ? 1 : 0}`);
  const hit = await caches.default.match(at);
  if (hit) return hit;
  const [links, ...found] = await Promise.all([followLinks(env, ctx), ...APPS.map((a) => newestOf(env, ctx, a.repo, origin, a.asset))]);
  const apps = APPS.map((a, i) => ({ ...a, ...found[i] }));
  const res = new Response(homePage({ apps, origin, links, githubUp: live(env) }), { headers: HTML });
  // Only a page that found something is kept: a bad minute is not shown for ten.
  if (apps.some((a) => a.stable || a.beta)) ctx.waitUntil(caches.default.put(at, res.clone()));
  return res;
}

// /get/<app>: the newest file itself, for a link or a code that should just download.
async function get(request, env, ctx, url, slug) {
  const app = APPS.find((a) => a.slug === slug);
  if (!app) return notFound();
  const { stable, beta } = await newestOf(env, ctx, app.repo, originFor(request, url), app.asset);
  const pick = url.searchParams.get('beta') === '1' ? (beta ?? stable) : (stable ?? beta);
  if (!pick) return new Response('upstream unavailable', { status: 502 });
  return new Response(null, { status: 302, headers: { Location: pick.direct, 'Cache-Control': 'no-store' } });
}

const REPORT_MAX = 4000;
// Where a report about each app is filed: ?app=companion from the phone app.
const ISSUES = {
  opendash: 'https://github.com/abhijithvijayan/opendash/issues/new',
  companion: 'https://github.com/abhijithvijayan/opendash-companion/issues/new',
};

// /report: GitHub's new-issue form while there is one, with what the
// dashboard filled in; without it, the same details to take to the community.
async function report(env, ctx, url) {
  const body = (url.searchParams.get('body') ?? '').slice(0, REPORT_MAX);
  if (live(env)) {
    const app = url.searchParams.get('app') ?? '';
    const issues = Object.hasOwn(ISSUES, app) ? ISSUES[app] : ISSUES.opendash;
    const to = body ? `${issues}?body=${encodeURIComponent(body)}` : issues;
    return new Response(null, { status: 302, headers: { Location: to, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' } });
  }
  return new Response(reportPage({ body, links: await followLinks(env, ctx) }), { headers: { ...HTML, 'Cache-Control': 'no-store' } });
}

export default {
  async fetch(request, env, ctx) {
    // HEAD too: a browser or a download manager asks a file's size first.
    if (request.method !== 'GET' && request.method !== 'HEAD') return new Response('GET only', { status: 405 });
    const url = new URL(request.url);
    if (url.pathname === '/' || url.pathname === '/companion') return home(request, env, ctx, url);
    if (url.pathname === '/report') return report(env, ctx, url);
    const g = url.pathname.match(/^\/get\/([a-z]+)$/);
    if (g) return get(request, env, ctx, url, g[1]);
    let m = url.pathname.match(/^\/gh\/repos\/([^/]+\/[^/]+)\/(releases(?:\/latest)?)$/);
    if (m) {
      const kind = await served(env, ctx, m[1]);
      return kind ? api(request, env, ctx, m[1], m[2], url, kind) : notFound();
    }
    m = url.pathname.match(/^\/gh\/newest\/([^/]+\/[^/]+)$/);
    if (m) return REPOS.has(m[1]) ? newest(env, ctx, m[1], url.searchParams.get('beta') === '1') : notFound();
    m = url.pathname.match(/^\/gh\/asset\/([^/]+\/[^/]+)\/([^/]+)\/([^/]+)$/);
    if (m) {
      const kind = await served(env, ctx, m[1]);
      return kind ? asset(env, m[1], decodeURIComponent(m[2]), decodeURIComponent(m[3]), kind, ctx) : notFound();
    }
    m = url.pathname.match(/^\/catalog\/v1\/([^/]+)$/);
    if (m) return catalog(env, ctx, m[1]);
    m = url.pathname.match(/^\/themes\/v1\/(.+)$/);
    if (m) return themes(env, ctx, m[1]);
    return notFound();
  },
  async scheduled(event, env, ctx) {
    ctx.waitUntil(warm(env, ctx));
  },
};
