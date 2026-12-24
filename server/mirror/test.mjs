// node --test server/mirror/test.mjs
import { test, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import worker, { warm } from './src/index.js';
import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { qrMatrix, qrSvg } from './src/qr.js';
import { CERTS } from './src/page.js';

const ORIGIN = 'https://opendash-releases.example.workers.dev';
const release = (tag) => ({
  tag_name: tag,
  prerelease: false,
  assets: [
    { name: 'opendash-release.json', browser_download_url: `https://github.com/x/releases/download/${tag}/opendash-release.json` },
    { name: `opendash-${tag}.apk`, browser_download_url: `https://github.com/x/releases/download/${tag}/opendash-${tag}.apk` },
  ],
});

let calls;
let upstream;
const store = new Map();
globalThis.caches = {
  default: {
    match: async (r) => store.get(r.url)?.clone(),
    put: async (r, res) => void store.set(r.url, res),
  },
};
globalThis.fetch = async (url, init) => {
  calls.push({ url: String(url), init });
  return upstream(String(url), init);
};
const ctx = { waitUntil: (p) => p };
const get = (path, headers = {}, env = {}) => worker.fetch(new Request(ORIGIN + path, { headers }), env, ctx);

beforeEach(() => {
  calls = [];
  store.clear();
  upstream = () => new Response(JSON.stringify(release('v0.6.0')), { status: 200 });
});

test('latest is GitHub with asset urls pointing back here', async () => {
  const r = await get('/gh/repos/abhijithvijayan/opendash/releases/latest');
  assert.equal(r.status, 200);
  assert.equal(calls[0].url, 'https://api.github.com/repos/abhijithvijayan/opendash/releases/latest');
  const body = await r.json();
  assert.equal(body.tag_name, 'v0.6.0');
  assert.equal(body.assets[1].browser_download_url, `${ORIGIN}/gh/asset/abhijithvijayan/opendash/v0.6.0/opendash-v0.6.0.apk`);
  assert.ok(r.headers.get('ETag'));
});

test('the list is rewritten too and per_page is bounded', async () => {
  upstream = () => new Response(JSON.stringify([release('v0.6.0-beta.9'), release('v0.5.0')]), { status: 200 });
  const r = await get('/gh/repos/abhijithvijayan/opendash-companion/releases?per_page=5');
  // Always the whole list, cut to what was asked: one answer to keep.
  assert.equal(calls[0].url, 'https://api.github.com/repos/abhijithvijayan/opendash-companion/releases?per_page=10');
  const body = await r.json();
  assert.match(body[0].assets[0].browser_download_url, /^https:\/\/opendash-releases.example.workers.dev\/gh\/asset\/abhijithvijayan\/opendash-companion\/v0.6.0-beta.9\//);
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases?per_page=50')).status, 400);
});

test('a matching ETag is a 304 and the upstream answer is cached', async () => {
  const first = await get('/gh/repos/abhijithvijayan/opendash/releases/latest');
  const again = await get('/gh/repos/abhijithvijayan/opendash/releases/latest', { 'If-None-Match': first.headers.get('ETag') });
  assert.equal(again.status, 304);
  assert.equal(calls.length, 1);
});

test('GitHub refusing becomes 502 so apps try the next source; 404 stays 404', async () => {
  upstream = () => new Response('rate limited', { status: 403 });
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases/latest')).status, 502);
  store.clear();
  upstream = () => new Response('{}', { status: 404 });
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases/latest')).status, 404);
});

test('only our repositories, the catalogue\'s apps and only apk/json assets', async () => {
  assert.equal((await get('/gh/repos/someone/else/releases/latest')).status, 404);
  assert.equal((await get('/gh/asset/someone/else/v1/x.apk')).status, 404);
  assert.equal((await get('/gh/asset/abhijithvijayan/opendash/v0.6.0/run.sh')).status, 404);
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/contents')).status, 404);
  assert.equal((await get('/nothing')).status, 404);
  assert.equal((await get('/get/other')).status, 404);
  // Only the catalogue was asked (which repositories it names), never GitHub.
  assert.ok(calls.every((c) => c.url.startsWith('https://abhijithvijayan.github.io/opendash/catalog/v1/')), calls.map((c) => c.url).join());
});

const CATALOG = {
  schema: 1,
  apps: [
    { id: 'square', releaseUrl: 'https://github.com/Lelonio/Square/releases' },
    { id: 'browser', releaseUrl: 'https://github.com/brave/brave-browser/releases', beforeOpenDash: { releaseUrl: 'https://github.com/old/browser/releases' } },
    { id: 'focus', releaseUrl: 'https://archive.mozilla.org/pub/focus/releases' },
    { id: 'shield', releaseUrl: 'https://codeberg.org/pitzel/ota-shield/releases' },
    { id: 'bad', releaseUrl: 'https://github.com/../x/releases' },
  ],
  links: { elsewhere: 'https://github.com/not/an-app/releases' },
};
const appsUpstream = (url) => {
  if (url.endsWith('/catalog/v1/catalog.json')) return new Response(JSON.stringify(CATALOG), { status: 200 });
  if (url.startsWith('https://api.github.com/')) return new Response(JSON.stringify([release('v1.2.0'), release('v1.1.0')]), { status: 200 });
  return new Response('APK', { status: 200, headers: { 'Content-Length': '3' } });
};

test('catalogRepos: GitHub release pages under apps only, in lower case', async () => {
  const { catalogRepos } = await import('./src/index.js');
  assert.deepEqual([...catalogRepos(CATALOG)].sort(), ['brave/brave-browser', 'lelonio/square', 'old/browser']);
  assert.equal(catalogRepos(null).size, 0);
  assert.equal(catalogRepos({ apps: 'x' }).size, 0);
});

test('a catalogue app\'s releases come through here with files pointing back here, the list kept apart from ours', async () => {
  upstream = appsUpstream;
  const puts = [];
  const env = { GITHUB_TOKEN: 't', STORE: { put: async (k) => void puts.push(k), get: async () => null } };
  const r = await get('/gh/repos/Lelonio/Square/releases?per_page=15&limit=15', {}, env);
  assert.equal(r.status, 200);
  const gh = calls.find((c) => c.url.startsWith('https://api.github.com/'));
  assert.equal(gh.url, 'https://api.github.com/repos/Lelonio/Square/releases?per_page=100');
  assert.equal(gh.init.headers.Authorization, 'Bearer t');
  const body = await r.json();
  assert.equal(body[0].assets[1].browser_download_url, `${ORIGIN}/gh/asset/Lelonio/Square/v1.2.0/opendash-v1.2.0.apk`);
  assert.ok(!puts.some((k) => k.startsWith('api/')), 'kept apart from our own');
  assert.ok(puts.includes('app/lelonio/square/releases-100'), puts.join());
  assert.equal((await get('/gh/repos/lelonio/square/releases?per_page=5', {}, env)).status, 200, 'GitHub names are not case sensitive');
  assert.equal((await get('/gh/repos/Lelonio/Square/releases?per_page=101', {}, env)).status, 400);
  const a = await get('/gh/asset/Lelonio/Square/v1.2.0/square.apk', {}, env);
  assert.equal(a.status, 200);
  assert.equal(await a.text(), 'APK');
  assert.equal(calls.at(-1).url, 'https://github.com/Lelonio/Square/releases/download/v1.2.0/square.apk');
  assert.ok(puts.includes('app/lelonio/square/want/v1.2.0/square.apk'), 'a fetched APK is marked for the timer to keep');
});

test('a catalogue app taken down: its list and the files the timer kept still come from the store', async () => {
  const env = { STORE: bucket() };
  upstream = appsUpstream;
  await get('/gh/repos/Lelonio/Square/releases?per_page=10', {}, env);
  await get('/gh/asset/Lelonio/Square/v1.2.0/square.apk', {}, env);
  await get('/gh/asset/Lelonio/Square/v1.1.0/square.apk', {}, env);
  await get('/gh/asset/Lelonio/Square/v1.2.0/square-x86.apk', {}, env);
  // An older release's file kept by an earlier run, to be dropped.
  await env.STORE.put('app/lelonio/square/file/v1.0.0/square.apk', 'OLD');
  const kept = await warm(env, ctx);
  assert.ok(kept.kept >= 2);
  assert.deepEqual(
    [...env.STORE.m.keys()].filter((k) => k.startsWith('app/lelonio/square/')).sort(),
    [
      'app/lelonio/square/file/v1.2.0/square-x86.apk',
      'app/lelonio/square/file/v1.2.0/square.apk',
      'app/lelonio/square/releases-10',
      'app/lelonio/square/want/v1.2.0/square-x86.apk',
      'app/lelonio/square/want/v1.2.0/square.apk',
    ],
    'only the newest release a rider fetched is kept',
  );
  store.clear();
  calls = [];
  upstream = (url) => (url.endsWith('/catalog/v1/catalog.json') ? new Response(JSON.stringify(CATALOG), { status: 200 }) : new Response('blocked', { status: 451 }));
  const list = await get('/gh/repos/Lelonio/Square/releases?per_page=5', {}, env);
  assert.equal(list.status, 200);
  assert.equal((await list.json())[0].tag_name, 'v1.2.0');
  const a = await get('/gh/asset/Lelonio/Square/v1.2.0/square.apk', {}, env);
  assert.equal(a.status, 200);
  assert.equal(await a.text(), 'APK');
  assert.equal((await get('/gh/asset/Lelonio/Square/v1.1.0/square.apk', {}, env)).status, 502, 'an older release is not kept');
});

test('a repository the catalogue does not name as an app is 404, and GitHub is not asked', async () => {
  upstream = appsUpstream;
  for (const path of [
    '/gh/repos/not/an-app/releases?per_page=5',
    '/gh/repos/someone/else/releases/latest',
    '/gh/asset/not/an-app/v1/x.apk',
    '/gh/repos/pitzel/ota-shield/releases?per_page=5',
    '/gh/newest/Lelonio/Square',
  ]) {
    assert.equal((await get(path)).status, 404, path);
  }
  assert.ok(!calls.some((c) => c.url.includes('github.com/') && !c.url.includes('github.io')), 'GitHub was asked');
  assert.equal((await get('/gh/asset/Lelonio/Square/v1.2.0/run.sh')).status, 404);
});

test('an app\'s file over the cap is refused; with no catalogue nothing of an app is served', async () => {
  upstream = (url) =>
    url.endsWith('/catalog/v1/catalog.json')
      ? new Response(JSON.stringify(CATALOG), { status: 200 })
      : new Response('x', { status: 200, headers: { 'Content-Length': String(400 * 1024 * 1024) } });
  assert.equal((await get('/gh/asset/brave/brave-browser/v1/brave.apk')).status, 502);
  store.clear();
  upstream = () => new Response('gone', { status: 503 });
  assert.equal((await get('/gh/repos/Lelonio/Square/releases?per_page=5')).status, 404);
});

test('an asset streams from the release download, cached at the edge', async () => {
  upstream = () => new Response('APKBYTES', { status: 200, headers: { 'Content-Length': '8' } });
  const r = await get('/gh/asset/abhijithvijayan/opendash/v0.6.0/opendash-v0.6.0.apk');
  assert.equal(r.status, 200);
  assert.equal(await r.text(), 'APKBYTES');
  assert.equal(r.headers.get('Content-Length'), '8');
  assert.equal(calls[0].url, 'https://github.com/abhijithvijayan/opendash/releases/download/v0.6.0/opendash-v0.6.0.apk');
  assert.equal(calls[0].init.cf.cacheEverything, true);
});

test('a token, when set, goes upstream; nothing from the client does', async () => {
  await get('/gh/repos/abhijithvijayan/opendash/releases/latest', { 'User-Agent': 'OpenDash', 'X-Anything': 'scooter' }, { GITHUB_TOKEN: 't' });
  const h = calls[0].init.headers;
  assert.equal(h.Authorization, 'Bearer t');
  assert.deepEqual(Object.keys(h).sort(), ['Accept', 'Authorization', 'User-Agent']);
});

test('only GET', async () => {
  const r = await worker.fetch(new Request(ORIGIN + '/gh/repos/abhijithvijayan/opendash/releases/latest', { method: 'POST' }), {}, ctx);
  assert.equal(r.status, 405);
});

test('HEAD is answered as GET is', async () => {
  const r = await worker.fetch(new Request(ORIGIN + '/gh/repos/abhijithvijayan/opendash/releases/latest', { method: 'HEAD' }), {}, ctx);
  assert.equal(r.status, 200);
});


test('an IP front door gets links through itself; anything else is ignored', async () => {
  const path = '/gh/repos/abhijithvijayan/opendash/releases/latest';
  let body = await (await get(path, { 'X-Mirror-Origin': 'https://203.0.113.5' })).json();
  assert.match(body.assets[0].browser_download_url, /^https:\/\/203\.0\.113\.5\/gh\/asset\//);
  body = await (await get(path, { 'X-Mirror-Origin': 'https://[2001:db8::5]:8443' })).json();
  assert.match(body.assets[0].browser_download_url, /^https:\/\/\[2001:db8::5\]:8443\/gh\/asset\//);
  for (const bad of ['http://203.0.113.5', 'https://evil.example', 'https://203.0.113.5/x']) {
    body = await (await get(path, { 'X-Mirror-Origin': bad })).json();
    assert.ok(body.assets[0].browser_download_url.startsWith(ORIGIN), bad);
  }
});

test('the IP front door forwards only /gh/ GETs and nothing of the caller but If-None-Match', async () => {
  const { handler } = await import('./front/front.mjs');
  const seen = [];
  const h = handler('https://203.0.113.5', 'https://up.example', async (url, init) => {
    seen.push({ url, init });
    return new Response(null, { status: 304, headers: { ETag: '"x"', 'Set-Cookie': 'no' } });
  });
  const res = () => {
    const r = { status: 0, headers: null, writeHead(s, hd) { r.status = s; r.headers = hd; return r; }, end() { return r; } };
    return r;
  };
  let r = res();
  await h({ method: 'GET', url: '/gh/repos/abhijithvijayan/opendash/releases/latest', headers: { 'if-none-match': '"x"', 'x-forwarded-for': '10.0.0.9', cookie: 'c' } }, r);
  assert.equal(r.status, 304);
  assert.deepEqual(r.headers, { etag: '"x"' });
  assert.equal(seen[0].url, 'https://up.example/gh/repos/abhijithvijayan/opendash/releases/latest');
  assert.deepEqual(seen[0].init.headers, { 'X-Mirror-Origin': 'https://203.0.113.5', 'User-Agent': 'opendash-releases-front', 'If-None-Match': '"x"' });
  for (const [method, url] of [['GET', '/'], ['POST', '/gh/repos/x'], ['GET', '/admin'], ['GET', '/catalog/v2/x']]) {
    r = res();
    await h({ method, url, headers: {} }, r);
    assert.equal(r.status, 404);
  }
  assert.equal(seen.length, 1);
});

test('the signed catalogue and its signature come from Pages, cached; nothing else there', async () => {
  upstream = (url) => new Response(url.endsWith('.sig') ? 'SIG' : '{"schema":1}', { status: 200 });
  const r = await get('/catalog/v1/catalog.json');
  assert.equal(r.status, 200);
  assert.equal(await r.text(), '{"schema":1}');
  assert.equal(calls[0].url, 'https://abhijithvijayan.github.io/opendash/catalog/v1/catalog.json');
  assert.equal(await (await get('/catalog/v1/catalog.json.sig')).text(), 'SIG');
  await get('/catalog/v1/catalog.json');
  assert.equal(calls.length, 2);
  assert.equal((await get('/catalog/v1/index.html')).status, 404);
  assert.equal((await get('/catalog/v2/catalog.json')).status, 404);
  store.clear();
  upstream = () => new Response('', { status: 503 });
  assert.equal((await get('/catalog/v1/catalog.json')).status, 502);
});

test('the theme gallery: index, signature, packs and previews from its Pages, cached; nothing else', async () => {
  upstream = (url) => new Response(url.endsWith('.sig') ? 'SIG' : url.endsWith('.png') ? 'PNG' : '{"format":1}', { status: 200 });
  const r = await get('/themes/v1/index.json');
  assert.equal(r.status, 200);
  assert.equal(r.headers.get('Content-Type'), 'application/json');
  assert.equal(await r.text(), '{"format":1}');
  assert.equal(calls[0].url, 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/index.json');
  assert.equal(await (await get('/themes/v1/index.json.sig')).text(), 'SIG');
  const pack = await get('/themes/v1/packs/cockpit-1.odtheme');
  assert.equal(pack.status, 200);
  assert.equal(calls[2].url, 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/packs/cockpit-1.odtheme');
  assert.match(pack.headers.get('Cache-Control'), /max-age=86400/);
  const preview = await get('/themes/v1/previews/wild-mood-12.png');
  assert.equal(preview.headers.get('Content-Type'), 'image/png');
  assert.equal(await preview.text(), 'PNG');
  await get('/themes/v1/index.json');
  assert.equal(calls.length, 4);
  for (const bad of [
    '/themes/v1/',
    '/themes/v1/index.html',
    '/themes/v1/packs/Cockpit-1.odtheme',
    '/themes/v1/packs/ab-1.odtheme',
    '/themes/v1/packs/cockpit.odtheme',
    '/themes/v1/packs/cockpit-1.zip',
    '/themes/v1/packs/x/../../../etc-1.odtheme',
    '/themes/v1/packs/cockpit-1.odtheme%2F..',
    '/themes/v1/previews/cockpit-1.jpg',
    '/themes/v2/index.json',
  ]) {
    assert.equal((await get(bad)).status, 404, bad);
  }
  assert.equal(calls.length, 4);
});

test('the theme gallery: upstream trouble is 502, a missing file 404, an oversized one refused', async () => {
  upstream = () => new Response('', { status: 503 });
  assert.equal((await get('/themes/v1/index.json')).status, 502);
  upstream = () => new Response('gone', { status: 404 });
  assert.equal((await get('/themes/v1/packs/dusk-3.odtheme')).status, 404);
  upstream = () => new Response(new Uint8Array(2048), { status: 200 });
  assert.equal((await get('/themes/v1/index.json.sig')).status, 502);
  assert.equal(store.size, 0);
});

test('the IP front door forwards the theme gallery too', async () => {
  const { handler } = await import('./front/front.mjs');
  const seen = [];
  const h = handler('https://203.0.113.5', 'https://up.example', async (url) => {
    seen.push(url);
    return new Response(null, { status: 304 });
  });
  const r = { status: 0, writeHead(s) { r.status = s; return r; }, end() { return r; } };
  await h({ method: 'GET', url: '/themes/v1/index.json', headers: {} }, r);
  assert.equal(seen[0], 'https://up.example/themes/v1/index.json');
});

test('the newest release in a few bytes: version and build, stable unless beta is asked for', async () => {
  const list = [
    { ...release('v0.6.0-beta.36'), prerelease: true },
    { ...release('v0.6.0-beta.35'), prerelease: true, draft: true },
    release('v0.5.0'),
  ];
  upstream = (url) => {
    if (url.endsWith('/releases/latest')) return new Response(JSON.stringify(release('v0.5.0')), { status: 200 });
    if (url.startsWith('https://api.github.com/')) return new Response(JSON.stringify(list), { status: 200 });
    const tag = decodeURIComponent(url.split('/download/')[1].split('/')[0]);
    const facts = { 'v0.6.0-beta.36': { version: '0.6.0-beta.36', build: 59986 }, 'v0.5.0': { version: '0.5.0', build: 50000 } }[tag];
    return facts ? new Response(JSON.stringify({ ...facts, apk: 'x.apk', sha256: 'ab'.repeat(32) }), { status: 200 }) : new Response('', { status: 404 });
  };
  const stable = await get('/gh/newest/abhijithvijayan/opendash');
  assert.equal(stable.status, 200);
  const text = await stable.text();
  assert.deepEqual(JSON.parse(text), { version: '0.5.0', build: 50000 });
  // What it is for: it fits in the first packet of an answer.
  assert.ok(text.length < 100, text);
  assert.equal(calls[0].url, 'https://api.github.com/repos/abhijithvijayan/opendash/releases/latest');
  assert.equal(calls[1].url, 'https://github.com/abhijithvijayan/opendash/releases/download/v0.5.0/opendash-release.json');
  const beta = await get('/gh/newest/abhijithvijayan/opendash?beta=1');
  assert.deepEqual(await beta.json(), { version: '0.6.0-beta.36', build: 59986 });
  assert.equal((await get('/gh/newest/someone/else')).status, 404);
});

test('the newest release: a release file that is not what it should be is refused, GitHub refusing is 502', async () => {
  upstream = (url) =>
    url.startsWith('https://api.github.com/')
      ? new Response(JSON.stringify(release('v0.6.0')), { status: 200 })
      : new Response(JSON.stringify({ version: '<script>', build: 'many' }), { status: 200 });
  assert.equal((await get('/gh/newest/abhijithvijayan/opendash')).status, 502);
  store.clear();
  upstream = () => new Response('rate limited', { status: 403 });
  assert.equal((await get('/gh/newest/abhijithvijayan/opendash')).status, 502);
  store.clear();
  upstream = () => new Response(JSON.stringify([]), { status: 200 });
  assert.equal((await get('/gh/newest/abhijithvijayan/opendash?beta=1')).status, 404);
});

// ---- the store: what is left when GitHub gives nothing --------------------

// R2 as the Worker uses it: put, get, head.
function bucket() {
  const m = new Map();
  return {
    m,
    async put(key, body) {
      const bytes = typeof body === 'string' ? new TextEncoder().encode(body) : new Uint8Array(await new Response(body).arrayBuffer());
      m.set(key, bytes);
    },
    async get(key) {
      const b = m.get(key);
      return b ? { size: b.byteLength, body: new Response(b).body, text: async () => new TextDecoder().decode(b) } : null;
    },
    async head(key) {
      const b = m.get(key);
      return b ? { size: b.byteLength } : null;
    },
    async list({ prefix }) {
      return { objects: [...m.keys()].filter((k) => k.startsWith(prefix)).map((key) => ({ key, uploaded: new Date() })), truncated: false };
    },
    async delete(keys) {
      for (const k of [keys].flat()) m.delete(k);
    },
  };
}

const gone = () => new Response('Not Found', { status: 404 });
const full = (tag, pre, size = 3) => ({
  tag_name: tag,
  prerelease: pre,
  draft: false,
  assets: [
    { name: 'opendash-release.json', size: JSON.stringify({ version: tag.slice(1), build: 60000 }).length },
    { name: `opendash-${tag.slice(1)}.apk`, size },
  ],
});
const github = (url) => {
  if (url.includes('/releases/latest')) return new Response(JSON.stringify(full('v0.6.0', false)));
  if (url.includes('/releases?per_page=10')) return new Response(JSON.stringify([full('v0.6.1-beta.1', true), full('v0.6.0', false)]));
  if (url.endsWith('-release.json')) return new Response(JSON.stringify({ version: url.includes('beta') ? '0.6.1-beta.1' : '0.6.0', build: 60000 }));
  if (url.endsWith('.apk')) return new Response('apk');
  if (url.endsWith('catalog.json')) return new Response('{"catalog":1}');
  if (url.endsWith('catalog.json.sig')) return new Response('sig');
  if (url.endsWith('themes/v1/index.json')) return new Response(JSON.stringify({ packs: [{ url: 'packs/paper-3.odtheme', preview: 'previews/paper-3.png' }] }));
  if (url.endsWith('index.json.sig')) return new Response('sig');
  if (url.endsWith('.odtheme')) return new Response('{"pack":1}');
  if (url.endsWith('.png')) return new Response('png');
  return gone();
};

test('the repository gone: releases, their files, the catalogue and the themes still come, from the store', async () => {
  const env = { STORE: bucket() };
  upstream = github;
  assert.ok((await warm(env, ctx)).kept > 0);
  // Every source of it gone, and nothing left in the edge cache.
  store.clear();
  upstream = gone;
  const repo = 'abhijithvijayan/opendash';

  const latest = await get(`/gh/repos/${repo}/releases/latest`, {}, env);
  assert.equal(latest.status, 200);
  const body = await latest.json();
  assert.equal(body.tag_name, 'v0.6.0');
  assert.equal(body.assets[1].browser_download_url, `${ORIGIN}/gh/asset/${repo}/v0.6.0/opendash-0.6.0.apk`);

  store.clear();
  const list = await (await get(`/gh/repos/${repo}/releases?per_page=5`, {}, env)).json();
  assert.deepEqual(list.map((r) => r.tag_name), ['v0.6.1-beta.1', 'v0.6.0']);

  const apk = await get(`/gh/asset/${repo}/v0.6.0/opendash-0.6.0.apk`, {}, env);
  assert.equal(apk.status, 200);
  assert.equal(await apk.text(), 'apk');
  assert.equal(apk.headers.get('Content-Length'), '3');
  assert.equal((await get(`/gh/asset/${repo}/v0.6.1-beta.1/opendash-0.6.1-beta.1.apk`, {}, env)).status, 200, 'the newest beta too');

  store.clear();
  assert.deepEqual(await (await get(`/gh/newest/${repo}`, {}, env)).json(), { version: '0.6.0', build: 60000 });
  store.clear();
  assert.equal(await (await get('/catalog/v1/catalog.json', {}, env)).text(), '{"catalog":1}');
  assert.equal(await (await get('/catalog/v1/catalog.json.sig', {}, env)).text(), 'sig');
  assert.equal((await get('/themes/v1/index.json', {}, env)).status, 200);
  assert.equal(await (await get('/themes/v1/packs/paper-3.odtheme', {}, env)).text(), '{"pack":1}');
  assert.equal(await (await get('/themes/v1/previews/paper-3.png', {}, env)).text(), 'png');
  // The other repos were kept as well.
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash-companion/releases/latest', {}, env)).status, 200);
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash-link-releases/releases/latest', {}, env)).status, 200);
});

test('GitHub answering wins over the store, and a file is kept again only when its size changed', async () => {
  const env = { STORE: bucket() };
  upstream = github;
  await warm(env, ctx);
  store.clear();
  calls = [];
  assert.equal((await warm(env, ctx)).kept, 0, 'nothing new: no file fetched again');
  assert.equal(calls.filter((c) => c.url.endsWith('.apk')).length, 0);
  env.STORE.m.set('asset/abhijithvijayan/opendash/v0.6.0/opendash-0.6.0.apk', new TextEncoder().encode('older build under the same tag'));
  store.clear();
  assert.ok((await warm(env, ctx)).kept > 0);
  assert.equal(new TextDecoder().decode(env.STORE.m.get('asset/abhijithvijayan/opendash/v0.6.0/opendash-0.6.0.apk')), 'apk');
  assert.equal(await (await get('/gh/asset/abhijithvijayan/opendash/v0.6.0/opendash-0.6.0.apk', {}, env)).text(), 'apk');
});

test('UPSTREAM off: GitHub is not asked at all, only the store answers', async () => {
  const env = { STORE: bucket() };
  upstream = github;
  await warm(env, ctx);
  store.clear();
  calls = [];
  const off = { ...env, UPSTREAM: 'off' };
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases/latest', {}, off)).status, 200);
  assert.equal((await get('/gh/asset/abhijithvijayan/opendash/v0.6.0/opendash-0.6.0.apk', {}, off)).status, 200);
  assert.equal((await get('/catalog/v1/catalog.json', {}, off)).status, 200);
  assert.equal(calls.length, 0);
  assert.equal((await get('/gh/asset/abhijithvijayan/opendash/v9/opendash-9.apk', {}, off)).status, 502, 'not kept: not here');
});

test('with nothing kept, GitHub gone is still "not found" and GitHub failing is still 502', async () => {
  const env = { STORE: bucket() };
  upstream = gone;
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases/latest', {}, env)).status, 404);
  assert.equal((await get('/gh/asset/abhijithvijayan/opendash/v1/opendash-1.apk', {}, env)).status, 404);
  store.clear();
  upstream = () => new Response('', { status: 500 });
  assert.equal((await get('/gh/repos/abhijithvijayan/opendash/releases/latest', {}, env)).status, 502);
  upstream = () => {
    throw new Error('network');
  };
  store.clear();
  assert.equal((await get('/catalog/v1/catalog.json', {}, env)).status, 502);
});

test('a release put in by hand is found as one from GitHub is', async () => {
  const { entry, withRelease } = await import('./publish.mjs');
  const env = { STORE: bucket(), UPSTREAM: 'off' };
  const repo = 'abhijithvijayan/opendash';
  const made = entry('v0.6.1', [{ name: 'opendash-release.json', size: 40 }, { name: 'opendash-0.6.1.apk', size: 3 }]);
  await env.STORE.put(`api/${repo}/latest`, JSON.stringify(made));
  await env.STORE.put(`api/${repo}/releases`, JSON.stringify(withRelease([full('v0.6.0', false), full('v0.6.1', false)], made)));
  await env.STORE.put(`asset/${repo}/v0.6.1/opendash-0.6.1.apk`, 'apk');
  await env.STORE.put(`asset/${repo}/v0.6.1/opendash-release.json`, JSON.stringify({ version: '0.6.1', build: 60100 }));
  const latest = await (await get(`/gh/repos/${repo}/releases/latest`, {}, env)).json();
  assert.equal(latest.assets[1].browser_download_url, `${ORIGIN}/gh/asset/${repo}/v0.6.1/opendash-0.6.1.apk`);
  assert.equal(latest.draft, false);
  const list = await (await get(`/gh/repos/${repo}/releases?per_page=10`, {}, env)).json();
  assert.deepEqual(list.map((r) => r.tag_name), ['v0.6.1', 'v0.6.0'], 'in front, and once');
  assert.deepEqual(await (await get(`/gh/newest/${repo}`, {}, env)).json(), { version: '0.6.1', build: 60100 });
});

// --- The page riders are sent to.

// GitHub as the page asks it: a full release, a later beta, and each
// release's facts file.
function pageGithub({ tag = 'v0.5.5', beta = 'v0.5.6-beta.1', sha = 'ab'.repeat(32) } = {}) {
  const one = (t, prerelease) => ({
    tag_name: t,
    prerelease,
    draft: false,
    published_at: '2026-12-22T10:26:28Z',
    assets: [
      { name: 'companion-release.json', size: 180 },
      { name: `opendash-companion-${t.slice(1)}.apk`, size: 28 * 1048576 },
    ],
  });
  return (url) => {
    if (url.endsWith('/releases/latest')) return new Response(JSON.stringify(one(tag, false)), { status: 200 });
    if (url.includes('/releases?per_page=')) return new Response(JSON.stringify([one(beta, true), one(tag, false)]), { status: 200 });
    if (url.endsWith('-release.json')) {
      const t = decodeURIComponent(url.split('/download/')[1].split('/')[0]);
      return new Response(JSON.stringify({ version: t.slice(1), build: 407, sha256: sha }), { status: 200 });
    }
    if (url.endsWith('catalog.json')) return new Response(JSON.stringify({ links: { telegram: 'https://t.me/somewhere_new', youtube: 'javascript:alert(1)' } }), { status: 200 });
    return new Response('', { status: 404 });
  };
}

test('the page: each app from here and from GitHub, its checksum, the signing certificates and the community', async () => {
  upstream = pageGithub();
  for (const path of ['/', '/companion']) {
    const r = await get(path);
    assert.equal(r.status, 200);
    assert.match(r.headers.get('Content-Type'), /^text\/html/);
    assert.match(r.headers.get('Content-Security-Policy'), /default-src 'none'/);
    const html = await r.text();
    // The Companion first, at its full release, downloaded from this mirror.
    assert.match(html, /class="readout">0\.5\.5</);
    assert.ok(html.includes(`href="${ORIGIN}/gh/asset/abhijithvijayan/opendash-companion/v0.5.5/opendash-companion-0.5.5.apk"`));
    assert.ok(html.includes('Download the Companion (28 MB)'));
    assert.ok(html.includes('https://github.com/abhijithvijayan/opendash-companion/releases/tag/v0.5.5'));
    assert.ok(html.includes('22 Dec 2026'));
    // A later beta is offered under it, not in its place.
    assert.ok(html.includes('Beta 0.5.6-beta.1'));
    // What a download is checked against.
    assert.ok(html.includes('SHA-256 abab abab'));
    assert.ok(html.includes(CERTS.opendash.slice(0, 4)) && html.includes(CERTS.companion.slice(0, 4)));
    // The catalogue's links, and only its https ones.
    assert.ok(html.includes('https://t.me/somewhere_new'));
    assert.ok(!html.includes('javascript:'));
    assert.ok(html.includes('<svg'), 'a code for the page');
    // The dashboard itself, pictured: every file the page names is one it ships.
    const shots = [...html.matchAll(/src="\/shots\/([a-z-]+\.webp)"/g)].map((m) => m[1]);
    assert.equal(shots.length, 6);
    for (const f of shots) assert.ok(existsSync(new URL(`./public/shots/${f}`, import.meta.url)), f);
    assert.ok(!/<img(?![^>]*alt="[^"]+")/.test(html), 'every picture says what it shows');
    assert.ok(html.indexOf('Join the community') < html.indexOf('What it looks like') && html.indexOf('What it looks like') < html.indexOf('All the apps'));
    assert.ok(html.includes('not made by or affiliated with Ola Electric'));
    // A rider on a phone installed the dashboard (2026-12-22): the scooter's
    // files are said to be the scooter's, and kept behind a fold.
    assert.ok(html.includes('not an app for your phone'));
    // A link to the page shows a preview in chat apps: by absolute address,
    // and every file named ships with the page.
    for (const tag of ['og:title', 'og:description', 'og:image', 'og:url', 'twitter:card']) assert.ok(html.includes(`"${tag}"`), tag);
    assert.ok(html.includes(`content="${ORIGIN}/og.jpg"`));
    for (const f of ['og.jpg', 'icon.svg', 'apple-touch-icon.png']) assert.ok(existsSync(new URL(`./public/${f}`, import.meta.url)), f);
    const fold = html.indexOf('<details class="scooter">');
    assert.ok(fold > html.indexOf('On the scooter, not on a phone'));
    assert.ok(html.indexOf('/opendash/v') > fold, "the dashboard's file is inside the fold");
    assert.ok(html.indexOf('opendash-companion-0.5.5.apk') < fold, "the Companion's is not");
  }
});

test('the page: what GitHub says is text, never markup; with nothing to show it says so and is not kept', async () => {
  upstream = pageGithub({ tag: 'v1<script>x</script>' });
  let html = await (await get('/')).text();
  assert.ok(!html.includes('<script>x'));
  assert.ok(html.includes('&lt;script&gt;'));

  store.clear();
  upstream = () => new Response('rate limited', { status: 403 });
  const none = await get('/');
  assert.equal(none.status, 200);
  html = await none.text();
  assert.ok(html.includes('could not be read just now'));
  assert.ok(html.includes('https://t.me/opendash_official'), 'the built-in links when the catalogue does not come');
  upstream = pageGithub();
  assert.match(await (await get('/')).text(), /class="readout">0\.5\.5</);
});

test('the page from the store: with GitHub off it links only here', async () => {
  upstream = pageGithub();
  const bucket = new Map();
  const env = {
    STORE: {
      put: async (k, v) => void bucket.set(k, typeof v === 'string' ? v : await new Response(v).text()),
      get: async (k) => (bucket.has(k) ? { text: async () => bucket.get(k), body: bucket.get(k), size: bucket.get(k).length } : null),
      head: async (k) => (bucket.has(k) ? { size: bucket.get(k).length } : null),
    },
  };
  await get('/', {}, env);
  await get('/gh/asset/abhijithvijayan/opendash-companion/v0.5.5/companion-release.json', {}, env);
  bucket.set('asset/abhijithvijayan/opendash-companion/v0.5.5/companion-release.json', JSON.stringify({ version: '0.5.5', sha256: 'cd'.repeat(32) }));
  store.clear();
  calls = [];
  const html = await (await get('/', {}, { ...env, UPSTREAM: 'off' })).text();
  assert.equal(calls.length, 0, 'GitHub is not asked');
  assert.match(html, /class="readout">0\.5\.5</);
  assert.ok(html.includes('SHA-256 cdcd'));
  assert.ok(!html.includes('github.com'));
});

test('/get/<app> sends the newest file itself; ?beta=1 the newest of any kind', async () => {
  upstream = pageGithub();
  const r = await get('/get/companion');
  assert.equal(r.status, 302);
  assert.equal(r.headers.get('Location'), `${ORIGIN}/gh/asset/abhijithvijayan/opendash-companion/v0.5.5/opendash-companion-0.5.5.apk`);
  assert.match((await get('/get/companion?beta=1')).headers.get('Location'), /v0\.5\.6-beta\.1/);
  store.clear();
  upstream = () => new Response('rate limited', { status: 403 });
  assert.equal((await get('/get/opendash')).status, 502);
});

// OpenAuto's and OpenPlay's releases: no facts file, the APK beside a
// checksum list, GitHub's digest of each file; [play] none readable.
function projectionGithub({ play = false } = {}) {
  const companion = pageGithub();
  const one = (repo, prefix, tag) => ({
    tag_name: tag,
    prerelease: false,
    draft: false,
    published_at: '2026-12-24T09:00:00Z',
    assets: [
      { name: 'unrelated.apk', size: 1, digest: `sha256:${'00'.repeat(32)}` },
      { name: `${prefix}-${tag.slice(1)}.apk`, size: 40 * 1048576, digest: `sha256:${'EF'.repeat(32)}` },
      { name: 'SHA256SUMS.txt', size: 90 },
    ],
  });
  return (url) => {
    for (const [repo, prefix] of [['opendash-auto', 'opendash-auto'], ...(play ? [['opendash-play', 'opendash-play']] : [])]) {
      if (!url.startsWith(`https://api.github.com/repos/abhijithvijayan/${repo}/`)) continue;
      const r = one(repo, prefix, 'v1.0.0');
      return new Response(JSON.stringify(url.endsWith('/releases/latest') ? r : [r]), { status: 200 });
    }
    if (/\/repos\/abhijithvijayan\/opendash-(auto|play)\//.test(url)) return new Response('{"message":"Not Found"}', { status: 404 });
    return companion(url);
  };
}

test('the page: OpenAuto and OpenPlay, how to install them, their file when a release is readable, their source and upstream', async () => {
  upstream = projectionGithub();
  const puts = [];
  const env = { STORE: { put: async (k) => void puts.push(k), get: async () => null, head: async () => null } };
  const html = await (await get('/', {}, env)).text();
  const auto = html.slice(html.indexOf('id="openauto"'), html.indexOf('id="openplay"'));
  const play = html.slice(html.indexOf('id="openplay"'), html.indexOf('Check what you downloaded'));
  assert.ok(html.indexOf('Android Auto and CarPlay, on the scooter') > html.indexOf('<details class="scooter">'));
  assert.ok(html.indexOf('id="openauto"') > html.lastIndexOf('</details>', html.indexOf('id="openauto"')), 'outside the adb fold');
  assert.ok(auto.includes('Install it from OpenDash: Apps → Android Auto.'));
  assert.ok(auto.includes('It needs an Android phone'));
  // The app's own APK, not another of the release's, from here; GitHub's digest as its checksum.
  assert.ok(auto.includes(`href="${ORIGIN}/gh/asset/abhijithvijayan/opendash-auto/v1.0.0/opendash-auto-1.0.0.apk"`));
  assert.ok(!auto.includes('unrelated.apk'));
  assert.ok(auto.includes('Download for the scooter 1.0.0 (40 MB)'));
  assert.ok(auto.includes('SHA-256 efef efef'));
  assert.ok(auto.includes('https://github.com/abhijithvijayan/opendash-auto/releases/tag/v1.0.0'));
  assert.ok(auto.includes('href="https://github.com/abhijithvijayan/opendash-auto">Source</a>, AGPL-3.0'));
  assert.ok(auto.includes('href="https://github.com/andreknieriem/open-headunit">Open Headunit</a> by andreknieriem'));
  // Not readable (a private repository): said so, and the rest still there.
  assert.ok(play.includes('OpenPlay <span>not available just now</span>'));
  assert.ok(play.includes('Install it from OpenDash: Apps → CarPlay.'));
  assert.ok(play.includes('It needs an iPhone'));
  assert.ok(!play.includes('/gh/asset/'));
  assert.ok(play.includes('GPL-3.0') && play.includes('>DiPlay</a> by shihabal3amri'));
  assert.ok(html.includes('OpenDash, OpenDash Link, OpenAuto and OpenPlay</dt>'));
  // Kept where the dashboard's own asking for a catalogue app keeps it.
  assert.ok(puts.includes('app/abhijithvijayan/opendash-auto/latest') && puts.includes('app/abhijithvijayan/opendash-auto/releases-10'), puts.join());
  assert.ok(!puts.some((k) => k.startsWith('api/abhijithvijayan/opendash-auto')));

  store.clear();
  upstream = projectionGithub({ play: true });
  const both = await (await get('/')).text();
  assert.ok(both.includes(`${ORIGIN}/gh/asset/abhijithvijayan/opendash-play/v1.0.0/opendash-play-1.0.0.apk`));

  store.clear();
  upstream = pageGithub();
  const none = await (await get('/', {}, { UPSTREAM: 'off' })).text();
  assert.ok(none.includes('OpenAuto <span>not available just now</span>'));
  assert.ok(!none.includes('github.com'), 'no source link while GitHub is not asked');
  assert.ok(none.includes('AGPL-3.0. Based on Open Headunit by andreknieriem.'));
});

test('/get/openauto and /get/openplay send the app\'s own file, or 502 while none is readable', async () => {
  upstream = projectionGithub();
  const r = await get('/get/openauto');
  assert.equal(r.status, 302);
  assert.equal(r.headers.get('Location'), `${ORIGIN}/gh/asset/abhijithvijayan/opendash-auto/v1.0.0/opendash-auto-1.0.0.apk`);
  assert.equal((await get('/get/openplay')).status, 502);
});

test('the page can be shared: the address stays on the page, the button needs a browser that runs its script', async () => {
  upstream = pageGithub();
  const html = await (await get('/')).text();
  assert.ok(html.includes('Share this page'));
  assert.ok(html.includes(`<code>${ORIGIN}/</code>`));
  assert.ok(html.includes('<button id="share" type="button" hidden>'));
  assert.ok(html.includes('navigator.share') && html.includes('clipboard'));
});

test('/report: GitHub\'s new issue while there is one, the same details for the community when there is not', async () => {
  const details = 'OpenDash 0.6.0-beta.42\nS1 Pro <Gen 1>\n\nWhat happened:\n';
  const r = await get(`/report?body=${encodeURIComponent(details)}`);
  assert.equal(r.status, 302);
  assert.equal(r.headers.get('Location'), `https://github.com/abhijithvijayan/opendash/issues/new?body=${encodeURIComponent(details)}`);
  assert.equal((await get('/report')).headers.get('Location'), 'https://github.com/abhijithvijayan/opendash/issues/new');
  // The phone app's own reports go to its own repository; an app it does not know, to OpenDash's.
  assert.equal((await get('/report?app=companion&body=x')).headers.get('Location'), 'https://github.com/abhijithvijayan/opendash-companion/issues/new?body=x');
  assert.equal((await get('/report?app=__proto__')).headers.get('Location'), 'https://github.com/abhijithvijayan/opendash/issues/new');
  assert.equal(calls.length, 0);

  const off = await get(`/report?body=${encodeURIComponent(details)}`, {}, { UPSTREAM: 'off' });
  assert.equal(off.status, 200);
  const html = await off.text();
  assert.ok(html.includes('S1 Pro &lt;Gen 1&gt;'));
  assert.ok(html.includes('https://t.me/opendash_official'));
  assert.equal(calls.length, 0);
  const long = await get(`/report?body=${'a'.repeat(9000)}`);
  assert.ok(long.headers.get('Location').length < 4200);
});

test('a code: the right size for its text, the three finders, and the modules a reader decoded', async () => {
  const sizes = [[1, 21], [14, 21], [15, 25], [26, 25], [27, 29], [62, 33], [84, 37], [106, 41], [122, 45], [152, 49], [180, 53], [213, 57]];
  for (const [length, size] of sizes) assert.equal(qrMatrix('a'.repeat(length)).length, size, `${length} bytes`);
  assert.throws(() => qrMatrix('a'.repeat(214)));
  const m = qrMatrix('https://apps.opendash.abhijithvijayan.in/companion');
  const n = m.length;
  for (const [x, y] of [[0, 0], [n - 7, 0], [0, n - 7]]) {
    for (let i = 0; i < 7; i++) assert.ok(m[y][x + i] && m[y + 6][x + i] && m[y + i][x] && m[y + i][x + 6], 'a finder\'s ring');
    assert.ok(m[y + 3][x + 3] && !m[y + 1][x + 1]);
  }
  // These exact modules were read back by zbarimg when the encoder was written.
  const hash = createHash('sha256').update(m.map((row) => row.map((on) => (on ? 1 : 0)).join('')).join('\n')).digest('hex');
  assert.equal(hash, 'b343f5043ecaff421af2c4c8c68186dfb164a46d7128696a7364a9a29a4a3bbf');
  assert.match(qrSvg('x'), /^<svg [^>]*viewBox="0 0 29 29"/);
});

test("OpenDash's own Android Auto and CarPlay are served before the published catalogue names them", async () => {
  upstream = (url) => url.startsWith('https://github.com/')
    ? new Response('APK', { status: 200 })
    : new Response(JSON.stringify({ schema: 1, apps: [] }), { status: 200 });
  const a = await get('/gh/asset/abhijithvijayan/opendash-play/v0.1.0/opendash-play-0.1.0.apk');
  assert.equal(a.status, 200);
  assert.equal(calls.at(-1).url, 'https://github.com/abhijithvijayan/opendash-play/releases/download/v0.1.0/opendash-play-0.1.0.apk');
  assert.equal((await get('/gh/asset/abhijithvijayan/opendash-auto/v0.1.0/opendash-auto-0.1.0.apk')).status, 200);
  assert.equal((await get('/gh/asset/abhijithvijayan/someone-else/v1/x.apk')).status, 404, 'no other repository of the owner');
});
