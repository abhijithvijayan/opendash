#!/usr/bin/env node
// Puts a release into the mirror's own store by hand, for when it cannot
// come from GitHub: the repository gone, or UPSTREAM = "off". The apps then
// find it exactly as they find one mirrored from GitHub.
//
//   node server/mirror/publish.mjs <owner/repo> <tag> [--prerelease] [--notes <file>] <file>...
//   node server/mirror/publish.mjs --catalog <catalog.json> <catalog.json.sig>
//
// The files are the release's own: the APK and its `*-release.json`, as
// scripts/release.sh writes them. Needs `wrangler` logged in to the account.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';

const BUCKET = 'opendash-mirror';
const LIST = 10;
const tmp = mkdtempSync(join(tmpdir(), 'mirror-'));
const wrangler = (...a) => execFileSync('npx', ['wrangler', 'r2', 'object', ...a, '--remote'], { stdio: ['ignore', 'pipe', 'inherit'] });
const put = (key, file, type) => wrangler('put', `${BUCKET}/${key}`, '--file', file, '--content-type', type);
function get(key) {
  const file = join(tmp, 'got');
  try {
    wrangler('get', `${BUCKET}/${key}`, '--file', file);
    return readFileSync(file, 'utf8');
  } catch {
    return null;
  }
}
function putJson(key, value) {
  const file = join(tmp, 'put.json');
  writeFileSync(file, JSON.stringify(value));
  put(key, file, 'application/json');
}

/// A release as the apps read GitHub's: only the fields they use. The
/// Worker fills in each file's address as it answers.
export function entry(tag, files, { prerelease = false, notes = '', now = new Date() } = {}) {
  return {
    tag_name: tag,
    name: tag,
    draft: false,
    prerelease,
    published_at: now.toISOString(),
    html_url: '',
    body: notes,
    assets: files.map((f) => ({ name: f.name, size: f.size })),
  };
}

/// [list] with [release] in front, in place of one of the same tag.
export const withRelease = (list, release) => [release, ...list.filter((r) => r.tag_name !== release.tag_name)].slice(0, LIST);

function main(argv) {
  if (argv[0] === '--catalog') {
    const [, json, sig] = argv;
    if (!json || !sig) throw new Error('usage: --catalog <catalog.json> <catalog.json.sig>');
    JSON.parse(readFileSync(json, 'utf8'));
    put('catalog/catalog.json', json, 'application/json');
    put('catalog/catalog.json.sig', sig, 'application/octet-stream');
    console.log('catalogue kept');
    return;
  }
  const [repo, tag, ...rest] = argv;
  const prerelease = rest.includes('--prerelease');
  const n = rest.indexOf('--notes');
  const notes = n >= 0 ? readFileSync(rest[n + 1], 'utf8') : '';
  const paths = rest.filter((a, i) => a !== '--prerelease' && a !== '--notes' && i !== n + 1);
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo ?? '') || !/^v[0-9A-Za-z.+-]+$/.test(tag ?? '') || paths.length === 0) {
    throw new Error('usage: <owner/repo> <tag> [--prerelease] [--notes <file>] <file>...');
  }
  const files = paths.map((p) => ({ path: p, name: basename(p), size: statSync(p).size }));
  if (!files.some((f) => f.name.endsWith('-release.json')) || !files.some((f) => f.name.endsWith('.apk'))) {
    throw new Error('a release is its APK and its *-release.json');
  }
  for (const f of files) {
    put(`asset/${repo}/${tag}/${f.name}`, f.path, f.name.endsWith('.apk') ? 'application/vnd.android.package-archive' : 'application/json');
    console.log(`kept ${f.name}`);
  }
  const release = entry(tag, files, { prerelease, notes });
  const had = get(`api/${repo}/releases`);
  putJson(`api/${repo}/releases`, withRelease(had ? JSON.parse(had) : [], release));
  if (!prerelease) putJson(`api/${repo}/latest`, release);
  console.log(`${repo} ${tag} is in the mirror${prerelease ? ' (beta list only)' : ''}`);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try {
    main(process.argv.slice(2));
  } catch (e) {
    console.error(String(e.message ?? e));
    process.exit(1);
  }
}
