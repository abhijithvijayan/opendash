// node --test server/usage/test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import worker, { check, forgetGallery, GALLERY_INDEX, isoWeek, leadingZeroBits, RATING_BITS, RATING_THEMES, ratingThemes, SOURCE } from './src/index.js';

// The published gallery, as the Worker reads it: no test reaches the network.
const GALLERY_IDS = ['apex', 'chrono', 'horizons', 'nocturne', 'paper', 'segment'];
let galleryAnswer = () => new Response(JSON.stringify({ packs: GALLERY_IDS.map((id) => ({ id })) }));
const realFetch = globalThis.fetch;
globalThis.fetch = async (url, init) => (String(url) === GALLERY_INDEX ? galleryAnswer() : realFetch(url, init));
const RATABLE = [...new Set([...RATING_THEMES, ...GALLERY_IDS])];

const NOW = Date.UTC(2026, 10, 25, 9);
const payload = (o = {}) =>
  JSON.stringify({ v: 2, week: '2026-W48', new: true, app: '0.2.0', build: 1612, gen: '1', model: 'S1 Pro', moveos: '4.6.14', stock: '4.6.14', android: '10', ...o });

function solve(ping, bits) {
  for (let n = 0; ; n++) {
    if (leadingZeroBits(createHash('sha256').update(`${ping}:${n}`).digest()) >= bits) return n;
  }
}

test('iso weeks', () => {
  assert.equal(isoWeek(NOW), '2026-W48');
  assert.equal(isoWeek(Date.UTC(2027, 0, 1)), '2026-W53');
  assert.equal(isoWeek(Date.UTC(2024, 11, 30)), '2025-W01');
});

test('a proved ping for this week is taken', async () => {
  const ping = payload();
  const row = await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW);
  assert.equal(row.week, '2026-W48');
  assert.equal(row.proof.length, 64);
});

test('too little work, another week, an old version or a changed ping is refused', async () => {
  const ping = payload();
  const n = solve(ping, 22);
  let weak = 0;
  while (leadingZeroBits(createHash('sha256').update(`${ping}:${weak}`).digest()) >= 22) weak++;
  assert.equal(await check(JSON.stringify({ ping, n: weak }), NOW), null);
  assert.equal(await check(JSON.stringify({ ping: payload({ new: false }), n }), NOW), null);
  const future = payload({ week: '2026-W52' });
  assert.equal(await check(JSON.stringify({ ping: future, n: solve(future, 22) }), NOW), null);
  const v1 = payload({ v: 1 });
  assert.equal(await check(JSON.stringify({ ping: v1, n: solve(v1, 22) }), NOW), null);
});

test('the Android version is kept, and an app too old to send it still counts', async () => {
  const ping = payload();
  assert.equal((await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW)).android, '10');
  const old = payload({ android: undefined });
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).android, '');
  const odd = payload({ android: '10; DROP TABLE' });
  assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null);
});

test('the theme is kept by its id; an app too old to send it still counts; free text is refused', async () => {
  const ping = payload({ theme: 'apex' });
  assert.equal((await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW)).theme, 'apex');
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).theme, '');
  for (const bad of ['My Theme', 'Apex', 'apex; DROP TABLE', 'x'.repeat(30), 7]) {
    const odd = payload({ theme: bad });
    assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null, String(bad));
  }
});

test('the eMMC is kept as sent; an app too old to send it still counts; anything else is refused', async () => {
  const ping = payload({ emmc_chip: 'GX6BAB', emmc_year: '2023', emmc_life: '11', emmc_eol: '1' });
  const row = await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW);
  assert.deepEqual([row.emmc_chip, row.emmc_year, row.emmc_life, row.emmc_eol], ['GX6BAB', '2023', '11', '1']);
  const unknown = payload({ emmc_chip: '', emmc_year: '', emmc_life: '', emmc_eol: '' });
  assert.equal((await check(JSON.stringify({ ping: unknown, n: solve(unknown, 22) }), NOW)).emmc_life, '');
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).emmc_chip, '');
  for (const [k, bad] of [['emmc_chip', 'GX6 BAB'], ['emmc_chip', 'X'.repeat(13)], ['emmc_year', '01/2023'], ['emmc_life', '12'], ['emmc_life', '0'], ['emmc_eol', '4'], ['emmc_eol', 2]]) {
    const odd = payload({ [k]: bad });
    assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null, `${k}=${bad}`);
  }
});

test('the protections are kept as sent; an app too old to send them still counts; anything else is refused', async () => {
  const ping = payload({ fw_block: 'locked', cell_fw: 'on' });
  const row = await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW);
  assert.deepEqual([row.fw_block, row.cell_fw], ['locked', 'on']);
  const old = payload();
  assert.deepEqual(Object.values(await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).length > 0, true);
  const oldRow = await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW);
  assert.deepEqual([oldRow.fw_block, oldRow.cell_fw], ['', '']);
  for (const [k, bad] of [['fw_block', 'yes'], ['fw_block', 'locked; DROP'], ['cell_fw', 'enabled'], ['cell_fw', 1]]) {
    const odd = payload({ [k]: bad });
    assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null, `${k}=${bad}`);
  }
});

test('the update source label is a kind with a number (gh/mirrorN/ipN/cat/none); an address or anything else is refused', () => {
  // The value matrix is the regex: cheap and exact, no proof-of-work needed.
  for (const ok of ['', 'gh', 'mirror1', 'mirror12', 'ip1', 'ip9', 'ip42', 'cat', 'none']) {
    assert.equal(SOURCE.upd_src.test(ok), true, `upd_src=${ok}`);
  }
  for (const bad of ['github', 'mirror', 'ip0', 'IP1', 'mirror0', 'ip100', 'gh1', 'https://198.51.100.7/gh', 'mirror; DROP', ' ip1']) {
    assert.equal(SOURCE.upd_src.test(bad), false, `upd_src=${bad}`);
  }
});

test("Ola's switch-off of mobile data is one of a few words; anything else is refused", async () => {
  for (const ok of ['', 'off', 'none', 'clear', 'held', 'fixed', 'stuck']) {
    assert.equal(SOURCE.lte.test(ok), true, `lte=${ok}`);
  }
  for (const bad of ['TRUE', 'latched', 'Fixed', ' clear', 'fixed 2']) {
    assert.equal(SOURCE.lte.test(bad), false, `lte=${bad}`);
  }
  const ping = payload({ lte: 'fixed' });
  assert.equal((await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW)).lte, 'fixed');
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).lte, '');
});

test('how far over-the-air updates got is one of a few words; anything else is refused', async () => {
  for (const ok of ['', 'off', 'none', 'wifi', 'm-fail', 'm-up', 'm-udp', 'm-port', 'm-tcp']) {
    assert.equal(SOURCE.link.test(ok), true, `link=${ok}`);
  }
  for (const bad of ['up', 'mobile', 'm-udp443', 'tcp 162.159.198.2:443', 'M-TCP', ' wifi', 'm-']) {
    assert.equal(SOURCE.link.test(bad), false, `link=${bad}`);
  }
  const ping = payload({ link: 'm-tcp' });
  assert.equal((await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW)).link, 'm-tcp');
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).link, '');
  const odd = payload({ link: 'tcp 162.159.198.2:443' });
  assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null);
});

test('a sent update source is stored; an app too old to send one still counts', async () => {
  const ping = payload({ upd_src: 'ip1' });
  const row = await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW);
  assert.equal(row.upd_src, 'ip1');
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).upd_src, '');
});

test('a ping without the stock service version is refused: it came from a phone, not a scooter', async () => {
  const phone = payload({ gen: '', model: '', moveos: '', stock: '', android: '16' });
  assert.equal(await check(JSON.stringify({ ping: phone, n: solve(phone, 22) }), NOW), null);
});

test('a stored ping says which address it came in on', async () => {
  const ping = payload();
  const body = JSON.stringify({ ping, n: solve(ping, 22) });
  const bound = [];
  const DB = { prepare: () => ({ bind: (...args) => ({ run: async () => bound.push(args) }) }) };
  const now = Date.now;
  Date.now = () => NOW;
  try {
    const res = await worker.fetch(new Request('https://w/v1/ping', { method: 'POST', body }), { DB, VIA: 'v2' });
    assert.equal(res.status, 204);
  } finally {
    Date.now = now;
  }
  assert.equal(bound.length, 1);
  assert.equal(bound[0].at(-1), 'v2');
});

test('the head unit hardware is kept, and an app too old to send it still counts', async () => {
  const hw = {
    screen: '1280x768', density: '236', density_default: '480', maker: 'QUALCOMM', device: 'Ola HU',
    board: 'msmnile', soc: 'qcom', abi: 'arm64-v8a', ram_gb: '4', fw: 'QKQ1.200830.002 release-keys', patch: '2021-10-05',
  };
  const ping = payload(hw);
  const row = await check(JSON.stringify({ ping, n: solve(ping, 22) }), NOW);
  for (const [k, v] of Object.entries(hw)) assert.equal(row[k], v, k);
  const old = payload();
  const oldRow = await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW);
  assert.equal(oldRow.screen, '');
  assert.equal(oldRow.fw, '');
  const odd = payload({ ...hw, fw: 'a/b' });
  assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null, 'the app cleans these; one that does not is not this app');
});

test('a firmware build name may be up to 80 characters; the other fields 40', async () => {
  const fw = 'sdk_phone64_arm64-userdebug 10 QSR1.211112.011 7955567 test-keys';
  const ok = payload({ fw });
  assert.equal((await check(JSON.stringify({ ping: ok, n: solve(ok, 22) }), NOW)).fw, fw);
  const long = payload({ fw: 'x'.repeat(81) });
  assert.equal(await check(JSON.stringify({ ping: long, n: solve(long, 22) }), NOW), null);
  const board = payload({ board: 'x'.repeat(41) });
  assert.equal(await check(JSON.stringify({ ping: board, n: solve(board, 22) }), NOW), null);
});

// A D1 over Node's own SQLite, with schema.sql: what the Worker's SQL does,
// not what a stub was told to answer.
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';

const schema = readFileSync(new URL('./schema.sql', import.meta.url), 'utf8');

function d1(sql = schema) {
  const db = new DatabaseSync(':memory:');
  db.exec(sql);
  const stmt = (text, args = []) => ({
    bind: (...a) => stmt(text, a),
    run: async () => ({ meta: { changes: Number(db.prepare(text).run(...args).changes) } }),
    first: async () => db.prepare(text).get(...args) ?? null,
    all: async () => ({ results: db.prepare(text).all(...args) }),
    exec: () => db.prepare(text).run(...args),
  });
  return {
    db,
    prepare: (text) => stmt(text),
    batch: async (list) => {
      db.exec('BEGIN');
      try {
        const out = list.map((s) => s.exec());
        db.exec('COMMIT');
        return out;
      } catch (e) {
        db.exec('ROLLBACK');
        throw e;
      }
    },
  };
}

const CODE = 'a'.repeat(32);

async function post(DB, o, at = NOW) {
  const ping = payload(o);
  const body = JSON.stringify({ ping, n: solve(ping, 22) });
  const now = Date.now;
  Date.now = () => at;
  try {
    return (await worker.fetch(new Request('https://w/v1/ping', { method: 'POST', body }), { DB, VIA: 'v2' })).status;
  } finally {
    Date.now = now;
  }
}

const rows = (DB) => DB.db.prepare('SELECT week, new, app, build, stock, theme, wcode, corrections FROM pings ORDER BY rowid').all().map((r) => ({ ...r }));

async function statsOf(DB) {
  const env = { DB, STATS_TOKEN: 't' };
  const fetch0 = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify([{ tag_name: 'v0.2.0' }, { tag_name: 'v0.2.1' }]));
  try {
    return await (await worker.fetch(new Request('https://w/v1/stats', { headers: { authorization: 'Bearer t' } }), env)).json();
  } finally {
    globalThis.fetch = fetch0;
  }
}

test('a week code is 32 lowercase hex or absent; anything else is refused', async () => {
  const ok = payload({ wcode: CODE });
  assert.equal((await check(JSON.stringify({ ping: ok, n: solve(ok, 22) }), NOW)).wcode, CODE);
  const old = payload();
  assert.equal((await check(JSON.stringify({ ping: old, n: solve(old, 22) }), NOW)).wcode, '');
  for (const bad of ['A'.repeat(32), 'a'.repeat(31), 'a'.repeat(33), 'g'.repeat(32), '', 7]) {
    const odd = payload({ wcode: bad });
    assert.equal(await check(JSON.stringify({ ping: odd, n: solve(odd, 22) }), NOW), null, String(bad));
  }
});

test('the first ping of a week with a code is a row; a correction updates it, never marks it new', async () => {
  const DB = d1();
  assert.equal(await post(DB, { wcode: CODE }), 204);
  assert.equal(await post(DB, { wcode: CODE, new: false, app: '0.2.1', build: 1620, stock: '5.0.2', theme: 'apex' }), 204);
  assert.deepEqual(rows(DB), [{ week: '2026-W48', new: 1, app: '0.2.1', build: 1620, stock: '5.0.2', theme: 'apex', wcode: CODE, corrections: 1 }]);
});

test('a first ping sent again (its answer lost, a fresh proof) is not a second row', async () => {
  const DB = d1();
  assert.equal(await post(DB, { wcode: CODE }), 204);
  assert.equal(await post(DB, { wcode: CODE }), 409);
  assert.equal(await post(DB, { wcode: CODE, new: false }), 409, 'nothing changed: not a correction');
  assert.equal(rows(DB).length, 1);
  assert.equal(rows(DB)[0].corrections, 0);
});

test('at most three corrections per install per week', async () => {
  const DB = d1();
  await post(DB, { wcode: CODE });
  for (const build of [1, 2, 3]) assert.equal(await post(DB, { wcode: CODE, new: false, build }), 204);
  assert.equal(await post(DB, { wcode: CODE, new: false, build: 4 }), 403);
  assert.deepEqual([rows(DB)[0].build, rows(DB)[0].corrections], [3, 3]);
});

async function rate(DB, theme, stars, voter, bits = RATING_BITS) {
  const vote = JSON.stringify({ theme, stars, voter });
  return (await worker.fetch(new Request('https://w/v1/rating', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ vote, n: solve(vote, bits) }),
  }), { DB })).status;
}

test('private ratings require the app bearer id and return only its votes', async () => {
  const DB = d1();
  const voter = 'a'.repeat(64);
  const other = 'b'.repeat(64);
  assert.equal(await rate(DB, 'classic', 4, voter), 204);
  const unauthenticated = await worker.fetch(new Request('https://w/v1/my-ratings'), { DB });
  assert.equal(unauthenticated.status, 401);
  const own = await worker.fetch(new Request('https://w/v1/my-ratings', {
    headers: { authorization: `Bearer ${voter}` },
  }), { DB });
  assert.deepEqual(await own.json(), { votes: { classic: 4 } });
  const theirs = await worker.fetch(new Request('https://w/v1/my-ratings', {
    headers: { authorization: `Bearer ${other}` },
  }), { DB });
  assert.deepEqual(await theirs.json(), { votes: {} });
});

test('rating identity pairing merges old votes and keeps the shared id vote on duplicates', async () => {
  const DB = d1();
  const previous = 'c'.repeat(64);
  const voter = 'd'.repeat(64);
  assert.equal(await rate(DB, 'classic', 3, previous), 204);
  assert.equal(await rate(DB, 'apex', 2, previous), 204);
  assert.equal(await rate(DB, 'classic', 5, voter), 204);
  const pair = JSON.stringify({ voter, previous });
  const merged = await worker.fetch(new Request('https://w/v1/rating/pair', {
    method: 'POST',
    body: JSON.stringify({ pair, n: solve(pair, RATING_BITS) }),
  }), { DB });
  assert.equal(merged.status, 204);
  const mine = await worker.fetch(new Request('https://w/v1/my-ratings', {
    headers: { authorization: `Bearer ${voter}` },
  }), { DB });
  assert.deepEqual(await mine.json(), { votes: { classic: 5, apex: 2 } });
  const summaries = await worker.fetch(new Request('https://w/v1/ratings?themes=classic,apex'), { DB });
  assert.deepEqual(await summaries.json(), {
    ratings: {
      classic: { average: 5, count: 1 },
      apex: { average: 2, count: 1 },
    },
    themes: RATABLE,
  });
});

async function pair(DB, voter, previous) {
  const body = JSON.stringify({ voter, previous });
  return (await worker.fetch(new Request('https://w/v1/rating/pair', {
    method: 'POST',
    body: JSON.stringify({ pair: body, n: solve(body, RATING_BITS) }),
  }), { DB })).status;
}

test('the rated themes are one list, which the answer carries; any other id is refused', async () => {
  const DB = d1();
  assert.equal(await rate(DB, 'wild-mood', 4, 'e'.repeat(64)), 204);
  assert.equal(await rate(DB, 'not-a-theme', 4, 'e'.repeat(64)), 400);
  const all = await (await worker.fetch(new Request('https://w/v1/ratings'), { DB })).json();
  assert.deepEqual(all.themes, RATABLE);
  assert.deepEqual(all.ratings, { 'wild-mood': { average: 4, count: 1 } });
  const none = await (await worker.fetch(new Request('https://w/v1/ratings?themes=nope'), { DB })).json();
  assert.deepEqual(none, { ratings: {}, themes: RATABLE });
});

// Chrono, Horizons, Nocturne, Paper and Segment came with 0.6 and could not
// be rated: the list was kept by hand (owner, 2026-12-22).
test('every theme the published gallery lists can be rated, with no change here', async () => {
  const DB = d1();
  assert.equal(await rate(DB, 'paper', 5, '7'.repeat(64)), 204);
  const all = await (await worker.fetch(new Request('https://w/v1/ratings?themes=paper,chrono'), { DB })).json();
  assert.deepEqual(all.ratings, { paper: { average: 5, count: 1 } });
  assert.ok(all.themes.includes('chrono') && all.themes.includes('classic'));
});

test('a gallery that does not answer, or answers nonsense, leaves the list it had; ids are checked', async () => {
  const keep = galleryAnswer;
  try {
    forgetGallery();
    galleryAnswer = () => new Response('down', { status: 503 });
    assert.deepEqual([...(await ratingThemes())], [...RATING_THEMES]);
    forgetGallery();
    galleryAnswer = () => new Response(JSON.stringify({ packs: [{ id: 'Bad Id' }, { id: 'x'.repeat(40) }, { id: 'neon' }, {}] }));
    assert.deepEqual([...(await ratingThemes())], [...RATING_THEMES, 'neon']);
    galleryAnswer = () => new Response('down', { status: 503 });
    assert.ok((await ratingThemes(Date.now() + 11 * 60 * 1000)).has('neon'), 'a failed read keeps the last good list');
  } finally {
    galleryAnswer = keep;
    forgetGallery();
  }
});

test('a vote costs 18 bits of work; one with more (older apps) still counts, one with less does not', async () => {
  const DB = d1();
  assert.equal(RATING_BITS, 18);
  assert.equal(await rate(DB, 'apex', 3, 'f'.repeat(64), 22), 204);
  const vote = JSON.stringify({ theme: 'apex', stars: 3, voter: '1'.repeat(64) });
  let n = 0;
  while (leadingZeroBits(createHash('sha256').update(`${vote}:${n}`).digest()) >= 18) n++;
  const weak = await worker.fetch(new Request('https://w/v1/rating', {
    method: 'POST',
    body: JSON.stringify({ vote, n }),
  }), { DB });
  assert.equal(weak.status, 400);
});

test('one vote per scooter + phone pair: the scooter and the phone own votes move to the pair, in any order', async () => {
  const DB = d1();
  const scooter = '2'.repeat(64);
  const phone = '3'.repeat(64);
  const pairId = '4'.repeat(64);
  assert.equal(await rate(DB, 'classic', 2, scooter), 204);
  assert.equal(await rate(DB, 'apex', 5, phone), 204);
  assert.equal(await rate(DB, 'classic', 4, pairId), 204);
  assert.equal(await pair(DB, pairId, scooter), 204);
  assert.equal(await pair(DB, pairId, phone), 204);
  assert.equal(await pair(DB, pairId, scooter), 204, 'merging again changes nothing');
  const mine = await worker.fetch(new Request('https://w/v1/my-ratings', { headers: { authorization: `Bearer ${pairId}` } }), { DB });
  assert.deepEqual(await mine.json(), { votes: { classic: 4, apex: 5 } });
  const counts = await (await worker.fetch(new Request('https://w/v1/ratings'), { DB })).json();
  assert.deepEqual(counts.ratings, { classic: { average: 4, count: 1 }, apex: { average: 5, count: 1 } });
});

test('a correction must be for the current week', async () => {
  const DB = d1();
  await post(DB, { wcode: CODE });
  const later = Date.UTC(2026, 11, 3, 9);
  assert.equal(await post(DB, { wcode: CODE, new: false, build: 9 }, later), 400, 'a ping may come in late; a correction may not');
  assert.equal(rows(DB)[0].build, 1612);
});

test('a correction is proved, and its proof is taken once', async () => {
  const DB = d1();
  await post(DB, { wcode: CODE });
  const ping = payload({ wcode: CODE, new: false, build: 2 });
  let weak = 0;
  while (leadingZeroBits(createHash('sha256').update(`${ping}:${weak}`).digest()) >= 22) weak++;
  const send = async (n) => {
    const now = Date.now;
    Date.now = () => NOW;
    try {
      return (await worker.fetch(new Request('https://w/v1/ping', { method: 'POST', body: JSON.stringify({ ping, n }) }), { DB })).status;
    } finally {
      Date.now = now;
    }
  };
  assert.equal(await send(weak), 400);
  const n = solve(ping, 22);
  assert.equal(await send(n), 204);
  await post(DB, { wcode: CODE, new: false, build: 3 });
  assert.equal(await send(n), 409, 'a replayed correction cannot put an older version back');
  assert.equal(rows(DB)[0].build, 3);
});

test('the same code another week is another row; codes of two installs are two rows', async () => {
  const DB = d1();
  await post(DB, { wcode: CODE });
  await post(DB, { wcode: 'b'.repeat(32) });
  await post(DB, { wcode: CODE, week: '2026-W49' }, Date.UTC(2026, 11, 1, 9));
  assert.equal(rows(DB).length, 3);
});

test('old clients without a code are counted as before, every ping a row', async () => {
  const DB = d1();
  assert.equal(await post(DB, {}), 204);
  assert.equal(await post(DB, { new: false }), 204);
  assert.deepEqual(rows(DB).map((r) => [r.wcode, r.corrections]), [['', 0], ['', 0]]);
});

test('corrections count nothing twice: users, installs and versions as rows of the week', async () => {
  const DB = d1();
  await post(DB, { wcode: CODE });
  await post(DB, { wcode: CODE, new: false, app: '0.2.1' });
  await post(DB, { wcode: CODE, new: false, app: '0.2.1', theme: 'apex' });
  await post(DB, { new: false });
  const s = await statsOf(DB);
  assert.equal(s.installs, 1);
  assert.deepEqual([s.weekly[0].users, s.weekly[0].new, s.weekly[0].corrected], [2, 1, 1]);
  assert.deepEqual([...s.latestWeek.versions].sort((a, b) => a.app.localeCompare(b.app)), [{ app: '0.2.0', n: 1 }, { app: '0.2.1', n: 1 }]);
});

test('migration 0007 brings a database made before it to schema.sql', () => {
  const before = schema
    .split('\n')
    .filter((l) => !/wcode|corrections|correction_proofs/.test(l))
    .join('\n');
  const old = d1(before).db;
  old.exec(readFileSync(new URL('./migrations-0007-week-code.sql', import.meta.url), 'utf8'));
  const shape = (db) => ({
    cols: db.prepare('PRAGMA table_info(pings)').all().map((c) => `${c.name} ${c.type} ${c.notnull} ${c.dflt_value}`).sort(),
    objects: db.prepare("SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name").all().map((o) => `${o.type} ${o.name}`),
  });
  assert.deepEqual(shape(old), shape(d1().db));
});
