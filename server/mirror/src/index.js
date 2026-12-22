// A second place to find OpenDash and companion releases when GitHub's API
// does not answer the app: a 403 rate limit, a scooter on mobile data (GitHub
// never answers there, Cloudflare does), or the repository gone. It speaks the
// part of GitHub's REST API the apps call, so to them it is just another base.
// What makes a moved source safe is in the apps: an APK installs only if it is
// signed with the release key.

export const REPOS = new Set([
  'abhijithvijayan/opendash',
  'abhijithvijayan/opendash-companion',
  // OpenDash Link's signed APKs (binaries only; its source is not public).
  'abhijithvijayan/opendash-link-releases',
]);
const API_TTL = 600;
const ASSET_TTL = 86400;

const notFound = () => new Response('not found', { status: 404 });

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

async function upstreamJson(url, env, ctx) {
  const cache = caches.default;
  const key = new Request(url);
  let res = await cache.match(key);
  if (!res) {
    const headers = { 'User-Agent': 'opendash-releases', Accept: 'application/vnd.github+json' };
    if (env.GITHUB_TOKEN) headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    const up = await fetch(url, { headers });
    if (up.status !== 200 && up.status !== 404) return { status: 502 };
    res = new Response(await up.text(), {
      status: up.status,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': `public, max-age=${API_TTL}` },
    });
    ctx.waitUntil(cache.put(key, res.clone()));
  }
  return { status: res.status, text: await res.text() };
}

// A front door on a bare IP (vps/) forwards here and names itself, so the
// asset links it hands out lead back through it, not to workers.dev. It only
// changes the caller's own answer.
export function originFor(request, url) {
  const front = request.headers.get('X-Mirror-Origin');
  if (front && /^https:\/\/(\d{1,3}(\.\d{1,3}){3}|\[[0-9a-fA-F:]+\])(:\d{1,5})?$/.test(front)) return front;
  return url.origin;
}

async function api(request, env, ctx, repo, path, url) {
  let upstream;
  if (path === 'releases/latest') {
    upstream = `https://api.github.com/repos/${repo}/releases/latest`;
  } else if (path === 'releases') {
    const n = Number(url.searchParams.get('per_page') ?? '30');
    if (!Number.isInteger(n) || n < 1 || n > 10) return new Response('per_page 1-10', { status: 400 });
    upstream = `https://api.github.com/repos/${repo}/releases?per_page=${n}`;
  } else {
    return notFound();
  }
  const up = await upstreamJson(upstream, env, ctx);
  if (up.status === 502) return new Response('upstream unavailable', { status: 502 });
  if (up.status === 404) return notFound();
  const parsed = JSON.parse(up.text);
  const origin = originFor(request, url);
  const body = JSON.stringify(
    Array.isArray(parsed) ? parsed.map((r) => rewriteAssets(r, origin, repo)) : rewriteAssets(parsed, origin, repo),
  );
  const etag = `"${await sha1(body)}"`;
  if (request.headers.get('If-None-Match') === etag) return new Response(null, { status: 304, headers: { ETag: etag } });
  return new Response(body, { headers: { 'Content-Type': 'application/json', ETag: etag, 'Cache-Control': 'no-store' } });
}

async function asset(repo, tag, name) {
  if (!name.endsWith('.apk') && !name.endsWith('.json')) return notFound();
  const up = await fetch(`https://github.com/${repo}/releases/download/${encodeURIComponent(tag)}/${encodeURIComponent(name)}`, {
    headers: { 'User-Agent': 'opendash-releases' },
    redirect: 'follow',
    cf: { cacheEverything: true, cacheTtl: ASSET_TTL },
  });
  if (up.status === 404) return notFound();
  if (up.status !== 200) return new Response('upstream unavailable', { status: 502 });
  const headers = new Headers({
    'Content-Type': name.endsWith('.apk') ? 'application/vnd.android.package-archive' : 'application/json',
    'Cache-Control': `public, max-age=${ASSET_TTL}`,
  });
  const len = up.headers.get('Content-Length');
  if (len) headers.set('Content-Length', len);
  return new Response(up.body, { headers });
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
  const up = await upstreamJson(`https://api.github.com/repos/${repo}/${beta ? 'releases?per_page=10' : 'releases/latest'}`, env, ctx);
  if (up.status === 502) return new Response('upstream unavailable', { status: 502 });
  if (up.status === 404) return notFound();
  const parsed = JSON.parse(up.text);
  const release = Array.isArray(parsed) ? parsed.find((r) => !r.draft) : parsed;
  const file = (release?.assets ?? []).find((a) => /-release\.json$/.test(a.name));
  if (!file) return notFound();
  const res = await asset(repo, release.tag_name, file.name);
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

async function catalog(name, ctx) {
  if (!CATALOG_FILES.has(name)) return notFound();
  const cache = caches.default;
  const key = new Request(CATALOG_UPSTREAM + name);
  let res = await cache.match(key);
  if (!res) {
    const up = await fetch(CATALOG_UPSTREAM + name, { headers: { 'User-Agent': 'opendash-releases' } });
    if (up.status === 404) return notFound();
    if (up.status !== 200) return new Response('upstream unavailable', { status: 502 });
    res = new Response(await up.arrayBuffer(), {
      headers: {
        'Content-Type': name.endsWith('.json') ? 'application/json' : 'application/octet-stream',
        'Cache-Control': `public, max-age=${API_TTL}`,
      },
    });
    ctx.waitUntil(cache.put(key, res.clone()));
  }
  return res;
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

async function themes(path, ctx) {
  const file = themesFile(path);
  if (!file) return notFound();
  const cache = caches.default;
  const key = new Request(THEMES_UPSTREAM + path);
  let res = await cache.match(key);
  if (!res) {
    const up = await fetch(THEMES_UPSTREAM + path, { headers: { 'User-Agent': 'opendash-releases' } });
    if (up.status === 404) return notFound();
    if (up.status !== 200) return new Response('upstream unavailable', { status: 502 });
    const body = await up.arrayBuffer();
    if (body.byteLength > file.max) return new Response('upstream file too large', { status: 502 });
    res = new Response(body, {
      headers: { 'Content-Type': file.type, 'Cache-Control': `public, max-age=${file.ttl}` },
    });
    ctx.waitUntil(cache.put(key, res.clone()));
  }
  return res;
}

export default {
  async fetch(request, env, ctx) {
    if (request.method !== 'GET') return new Response('GET only', { status: 405 });
    const url = new URL(request.url);
    let m = url.pathname.match(/^\/gh\/repos\/([^/]+\/[^/]+)\/(releases(?:\/latest)?)$/);
    if (m) return REPOS.has(m[1]) ? api(request, env, ctx, m[1], m[2], url) : notFound();
    m = url.pathname.match(/^\/gh\/newest\/([^/]+\/[^/]+)$/);
    if (m) return REPOS.has(m[1]) ? newest(env, ctx, m[1], url.searchParams.get('beta') === '1') : notFound();
    m = url.pathname.match(/^\/gh\/asset\/([^/]+\/[^/]+)\/([^/]+)\/([^/]+)$/);
    if (m) return REPOS.has(m[1]) ? asset(m[1], decodeURIComponent(m[2]), decodeURIComponent(m[3])) : notFound();
    m = url.pathname.match(/^\/catalog\/v1\/([^/]+)$/);
    if (m) return catalog(m[1], ctx);
    m = url.pathname.match(/^\/themes\/v1\/(.+)$/);
    if (m) return themes(m[1], ctx);
    return notFound();
  },
};
