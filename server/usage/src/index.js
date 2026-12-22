// OpenDash's anonymous usage counts. The app sends one small ping at most
// once a week (see the README's Privacy section); this stores it without
// the sender's address and answers aggregate counts to the maintainer.
//
// Nothing here can prove a ping came from a real scooter: the app is open
// source, so anything it holds can be copied. What it does instead is make
// faking many pings cost real work, and make fakes easy to see:
// - each ping carries a proof of work over its own text (BITS zero bits of
//   SHA-256), and each proof is taken once;
// - a ping must be for this week, so they cannot be made in advance;
// - one address may send only a few a minute (Cloudflare's rate limiter,
//   which keys on the address in memory and keeps nothing);
// - a correction (below) is proved like any ping, and its proof taken once;
// - the stats count apart versions that were never released, and flag a
//   week far above the ones before it.

const BITS = 22;

// A random code the app makes for each ISO week, never for two, from
// nothing about the scooter or the rider (OpenDash 0.6 on). The week's first
// ping with it is a row; a later ping with the same code and `new` false is
// a correction: it brings that row up to date (an OpenDash or firmware
// update in the week) instead of being counted again. Old apps send none.
const CODE = /^[0-9a-f]{32}$/;
export const MAX_CORRECTIONS = 3;
const REPO = 'abhijithvijayan/opendash';
const WEEK = /^\d{4}-W\d{2}$/;
const TEXT = /^[\w .()+-]{0,40}$/;

// The head unit's hardware and firmware (OpenDash 0.3.5 on): the same on
// every unit of one model and firmware. Optional, '' when not sent.
export const HARDWARE = ['screen', 'density', 'density_default', 'maker', 'device', 'board', 'soc', 'abi', 'ram_gb', 'fw', 'patch'];
const DAY = 86400000;

const LONG = /^[\w .()+-]{0,80}$/;

// The theme in use, by the id it has in the app's own list (OpenDash 0.4 on):
// a short lowercase name, never free text.
const THEME = /^[a-z][a-z0-9-]{0,23}$/;
const RATING_VOTER = /^[0-9a-f]{64}$/;
// Less work than a ping: a vote is made on the head unit, where Dart's
// SHA-256 at 22 bits took 40-90 s; 18 bits is a few seconds there and about
// 0.3 s on a desktop. Votes from apps that still do 22 bits pass.
export const RATING_BITS = 18;
// The themes that may be rated: these, and every theme the published gallery
// lists (ratingThemes). Both apps read the list from GET /v1/ratings
// (`themes`) and offer a rating only for those. It was this list alone,
// kept by hand, and the five themes 0.6 added to the gallery could not be
// rated (owner, 2026-12-22). These stay so a theme taken out of the gallery
// keeps its ratings.
export const RATING_THEMES = new Set(['classic', 'apex', 'pulse', 'ember', 'cockpit', 'blades', 'ribbon', 'terrain', 'wild-mood']);
export const GALLERY_INDEX = 'https://abhijithvijayan.github.io/opendash-themes/themes/v1/index.json';
const GALLERY_TTL_MS = 10 * 60 * 1000;
const THEME_ID = /^[a-z][a-z0-9-]{0,23}$/;
const MAX_GALLERY_THEMES = 64;
let gallery = { at: 0, ids: null };

/// RATING_THEMES and the gallery's themes, the gallery read at most once in
/// GALLERY_TTL_MS per isolate. A gallery that does not answer, or answers
/// with something else, leaves the last good list (or RATING_THEMES alone).
export async function ratingThemes(now = Date.now()) {
  if (now - gallery.at > GALLERY_TTL_MS) {
    gallery.at = now;
    try {
      const res = await fetch(GALLERY_INDEX, { cf: { cacheTtl: 600 } });
      if (res.ok) {
        const body = await res.json();
        if (Array.isArray(body?.packs)) {
          gallery.ids = body.packs
            .map((p) => p?.id)
            .filter((id) => typeof id === 'string' && THEME_ID.test(id))
            .slice(0, MAX_GALLERY_THEMES);
        }
      }
    } catch {}
  }
  return new Set([...RATING_THEMES, ...(gallery.ids ?? [])]);
}

/// For tests: forget what the gallery said.
export function forgetGallery() {
  gallery = { at: 0, ids: null };
}

// The head unit's eMMC (OpenDash 0.5 on), to see whether scooters of one age
// wear out alike: the chip's model, the year it was made, its worse life
// estimate (1-10 tenths of the rated life, 11 past it) and its spare-block
// level (1-3). Optional, '' when not sent or not known.
export const STORAGE = {
  emmc_chip: /^[A-Za-z0-9]{0,12}$/,
  emmc_year: /^(\d{4})?$/,
  emmc_life: /^([1-9]|1[01])?$/,
  emmc_eol: /^[1-3]?$/,
};

// The protections OpenDash keeps on (0.6.0-beta.27 on), to see that they
// hold across generations: the firmware block (locked: thresholds at 101
// and the file locked; unlocked: at 101 where the head unit cannot lock)
// and the block on incoming mobile-data connections. Optional, '' when not
// sent.
export const PROTECTION = {
  fw_block: /^(locked|unlocked|off|waiting|unreadable|unavailable|failed|unknown)?$/,
  cell_fw: /^(on|off|unavailable|failed|unknown)?$/,
};

// Which update source last answered a check (OpenDash 0.6.0-beta.29 on), to
// see which path reaches a release over the scooter's restricted mobile data:
// 'gh' (GitHub, the single origin), 'mirror1'..'mirror99' (the Nth Worker
// mirror) and 'ip1'..'ip99' (the Nth pinned bare-IP mirror a build carries —
// its position, never its address), 'cat' (a source the catalogue added) or
// 'none' (nothing yet). The number is a build-list position, so more mirrors
// or IPs need no schema change. Optional, '' when an older app does not send it.
export const SOURCE = {
  upd_src: /^(gh|mirror[1-9][0-9]?|ip[1-9][0-9]?|cat|none)?$/,
  // How far over-the-air updates got this week (OpenDash 0.6.0-beta.34 on),
  // the furthest of: 'off' (switched off), 'none' (on, never connected),
  // 'wifi' (connected, only ever on Wi-Fi), 'm-fail' (tried on the scooter's
  // mobile data and never connected there), and connected on mobile data:
  // 'm-udp' (the usual port), 'm-port' (another port), 'm-tcp' (over TCP),
  // 'm-up' (an engine too old to say which). It only moves forward within a
  // week, so it costs a row at most a few corrections. '' when not sent.
  link: /^(off|none|wifi|m-fail|m-up|m-udp|m-port|m-tcp)?$/,
  // Whether Ola's software was switching mobile data off for rides after a
  // 12 V dip, and whether OpenDash undid it (0.6.0-beta.38 on): 'off' (the
  // rider turned that off), 'none' (could not be read), 'clear' (not on),
  // 'held' (not on, and set so a dip cannot turn it on), 'fixed' (found on
  // this week, turned back off), 'stuck' (found on, still on). '' when not
  // sent.
  lte: /^(off|none|clear|held|fixed|stuck)?$/,
};

function text(v, pattern = TEXT) {
  return typeof v === 'string' && pattern.test(v) ? v : null;
}

// ISO 8601 week of the UTC date of [ms], as 2026-W48.
export function isoWeek(ms) {
  const d = new Date(ms);
  const day = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate());
  const thursday = new Date(day + (4 - (new Date(day).getUTCDay() || 7)) * DAY);
  const year = thursday.getUTCFullYear();
  const week = Math.floor((thursday - Date.UTC(year, 0, 1)) / DAY / 7) + 1;
  return `${year}-W${String(week).padStart(2, '0')}`;
}

// The weeks a ping sent now may name: a scooter's local date can be a day
// either side of UTC, and a ping held back can arrive a few days late.
function weeksNow(now) {
  return new Set([now - 3 * DAY, now - DAY, now, now + DAY].map(isoWeek));
}

// A correction is sent as soon as the change is seen: only this week, a day
// either side for the scooter's local date.
function weeksCurrent(now) {
  return new Set([now - DAY, now, now + DAY].map(isoWeek));
}

export function leadingZeroBits(bytes) {
  let bits = 0;
  for (const b of bytes) {
    if (b === 0) {
      bits += 8;
      continue;
    }
    return bits + Math.clz32(b) - 24;
  }
  return bits;
}

async function proof(ping, n) {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${ping}:${n}`)));
  return { bits: leadingZeroBits(digest), hex: [...digest].map((b) => b.toString(16).padStart(2, '0')).join('') };
}

export async function check(raw, now) {
  let outer, b;
  try {
    outer = JSON.parse(raw);
    b = JSON.parse(outer.ping);
  } catch {
    return null;
  }
  if (typeof outer.ping !== 'string' || !Number.isSafeInteger(outer.n) || outer.n < 0) return null;
  const row = {
    week: typeof b.week === 'string' && WEEK.test(b.week) && weeksNow(now).has(b.week) ? b.week : null,
    new: b.new === true ? 1 : 0,
    app: text(b.app),
    build: Number.isInteger(b.build) && b.build >= 0 && b.build < 1e7 ? b.build : null,
    gen: text(b.gen),
    model: text(b.model),
    moveos: text(b.moveos),
    stock: text(b.stock),
    // Optional: apps before it was added don't send it.
    android: b.android === undefined ? '' : text(b.android),
    theme: b.theme === undefined ? '' : text(b.theme, THEME),
    wcode: b.wcode === undefined ? '' : typeof b.wcode === 'string' && CODE.test(b.wcode) ? b.wcode : null,
    // The firmware build name runs long; the end is the most specific part.
    ...Object.fromEntries(HARDWARE.map((k) => [k, b[k] === undefined ? '' : text(b[k], k === 'fw' ? LONG : TEXT)])),
    ...Object.fromEntries(Object.entries(STORAGE).map(([k, pattern]) => [k, b[k] === undefined ? '' : text(b[k], pattern)])),
    ...Object.fromEntries(Object.entries(PROTECTION).map(([k, pattern]) => [k, b[k] === undefined ? '' : text(b[k], pattern)])),
    ...Object.fromEntries(Object.entries(SOURCE).map(([k, pattern]) => [k, b[k] === undefined ? '' : text(b[k], pattern)])),
  };
  // No stock service version: the app ran where there is no stock service,
  // a phone and not a scooter (apps before 0.3.3 sent these).
  if (b.v !== 2 || Object.values(row).some((x) => x === null) || !row.app || !row.stock) return null;
  const p = await proof(outer.ping, outer.n);
  if (p.bits < BITS) return null;
  return { ...row, proof: p.hex, current: weeksCurrent(now).has(row.week) };
}

// What a correction may change: everything the app reports, never the week,
// `new`, the code, the country or when the row came in.
const CHANGEABLE = ['app', 'build', 'gen', 'model', 'moveos', 'stock', 'android', 'theme', ...HARDWARE, ...Object.keys(STORAGE), ...Object.keys(PROTECTION), ...Object.keys(SOURCE)];

// 409: nothing to do (a first ping sent again, or nothing changed);
// 400: not this week; 403: this install has had its corrections this week.
async function correct(env, row, known) {
  if (row.new || CHANGEABLE.every((c) => known[c] === row[c])) return 409;
  if (!row.current) return 400;
  if (known.corrections >= MAX_CORRECTIONS) return 403;
  try {
    await env.DB.batch([
      env.DB.prepare('INSERT INTO correction_proofs (proof, week) VALUES (?, ?)').bind(row.proof, row.week),
      env.DB.prepare(
        `UPDATE pings SET ${CHANGEABLE.map((c) => `${c} = ?`).join(', ')}, corrections = corrections + 1 WHERE week = ? AND wcode = ? AND corrections < ?`,
      ).bind(...CHANGEABLE.map((c) => row[c]), row.week, row.wcode, MAX_CORRECTIONS),
    ]);
  } catch (e) {
    if (String(e).includes('UNIQUE')) return 409;
    throw e;
  }
  return 204;
}

async function ping(request, env) {
  if (Number(request.headers.get('content-length') ?? 0) > 1024) return new Response(null, { status: 413 });
  const address = request.headers.get('cf-connecting-ip') ?? '';
  if (env.PING_LIMIT && !(await env.PING_LIMIT.limit({ key: address })).success) return new Response(null, { status: 429 });
  const row = await check(await request.text(), Date.now());
  if (!row) return new Response(null, { status: 400 });
  const country = text(request.cf?.country ?? '') ?? '';
  // Which deployment took it (the VIA var): the address in released apps
  // changed once, after forks had copied the old one.
  const via = text(env.VIA ?? '') ?? '';
  if (row.wcode) {
    // Repeat the partial-index predicate explicitly so SQLite can use
    // pings_week_wcode for this lookup.
    const known = await env.DB.prepare(
      `SELECT corrections, ${CHANGEABLE.join(', ')} FROM pings WHERE week = ? AND wcode = ? AND wcode != ''`,
    )
      .bind(row.week, row.wcode)
      .first();
    if (known) return new Response(null, { status: await correct(env, row, known) });
  }
  try {
    const columns = ['week', 'new', 'wcode', ...CHANGEABLE];
    await env.DB.prepare(
      `INSERT INTO pings (${columns.join(', ')}, country, proof, via) VALUES (${columns.map(() => '?').join(', ')}, ?, ?, ?)`,
    )
      .bind(...columns.map((c) => row[c]), country, row.proof, via)
      .run();
  } catch (e) {
    if (String(e).includes('UNIQUE')) return new Response(null, { status: 409 });
    throw e;
  }
  return new Response(null, { status: 204 });
}

async function ratingHash(theme, voter) {
  const bytes = new TextEncoder().encode(`opendash-theme-rating-v1:${theme}:${voter}`);
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return [...digest].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function ratingVote(request, env) {
  if (Number(request.headers.get('content-length') ?? 0) > 1024) return new Response(null, { status: 413 });
  const address = request.headers.get('cf-connecting-ip') ?? '';
  if (env.RATING_LIMIT && !(await env.RATING_LIMIT.limit({ key: address })).success) {
    return new Response(null, { status: 429 });
  }

  let outer, vote;
  const raw = await request.text();
  if (new TextEncoder().encode(raw).length > 1024) return new Response(null, { status: 413 });
  try {
    outer = JSON.parse(raw);
    if (typeof outer.vote !== 'string' || !Number.isSafeInteger(outer.n) || outer.n < 0) return new Response(null, { status: 400 });
    vote = JSON.parse(outer.vote);
  } catch {
    return new Response(null, { status: 400 });
  }

  const { theme, stars, voter } = vote ?? {};
  if (
    !(await ratingThemes()).has(theme) ||
    !Number.isInteger(stars) || stars < 1 || stars > 5 ||
    typeof voter !== 'string' || !RATING_VOTER.test(voter)
  ) {
    return new Response(null, { status: 400 });
  }
  const p = await proof(outer.vote, outer.n);
  if (p.bits < RATING_BITS) return new Response(null, { status: 400 });

  // Hash a theme-specific token: the same app cannot add another row for this
  // theme, and the stored hashes cannot link its ratings across themes.
  const voterHash = await ratingHash(theme, voter);
  await env.DB.prepare(
    `INSERT INTO theme_ratings (theme, voter_hash, stars) VALUES (?, ?, ?)
     ON CONFLICT(theme, voter_hash) DO UPDATE SET stars = excluded.stars, updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')`,
  ).bind(theme, voterHash, stars).run();
  return new Response(null, { status: 204 });
}

/// An app's private vote list, authenticated by its random 256-bit bearer id.
/// The raw id is accepted only in memory and never stored or logged.
async function myRatings(request, env) {
  const address = request.headers.get('cf-connecting-ip') ?? '';
  if (env.RATING_LIMIT && !(await env.RATING_LIMIT.limit({ key: address })).success) {
    return new Response(null, { status: 429 });
  }
  const match = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.get('authorization') ?? '');
  if (!match) return new Response(null, { status: 401 });
  const pairs = await Promise.all([...(await ratingThemes())].map(async (theme) => [theme, await ratingHash(theme, match[1])]));
  const rows = await env.DB.prepare(
    `SELECT theme, stars FROM theme_ratings WHERE voter_hash IN (${pairs.map(() => '?').join(', ')})`,
  ).bind(...pairs.map(([, hash]) => hash)).all();
  const votes = Object.fromEntries(rows.results.map(({ theme, stars }) => [theme, stars]));
  return Response.json({ votes }, { headers: { 'cache-control': 'no-store' } });
}

/// Merges a prior id into a scooter + phone pair's id (the phone derives it,
/// and sends this from the receipt OpenDash gave it). The pair's vote wins
/// if both rated a theme; otherwise the prior vote moves over. Only
/// theme-scoped hashes are written, so the raw ids remain ephemeral.
async function pairRatings(request, env) {
  if (Number(request.headers.get('content-length') ?? 0) > 1024) return new Response(null, { status: 413 });
  const address = request.headers.get('cf-connecting-ip') ?? '';
  if (env.RATING_LIMIT && !(await env.RATING_LIMIT.limit({ key: address })).success) {
    return new Response(null, { status: 429 });
  }
  let outer, pair;
  const raw = await request.text();
  if (new TextEncoder().encode(raw).length > 1024) return new Response(null, { status: 413 });
  try {
    outer = JSON.parse(raw);
    if (typeof outer.pair !== 'string' || !Number.isSafeInteger(outer.n) || outer.n < 0) return new Response(null, { status: 400 });
    pair = JSON.parse(outer.pair);
  } catch {
    return new Response(null, { status: 400 });
  }
  const { voter, previous } = pair ?? {};
  if (typeof voter !== 'string' || !RATING_VOTER.test(voter) || typeof previous !== 'string' || !RATING_VOTER.test(previous)) {
    return new Response(null, { status: 400 });
  }
  const p = await proof(outer.pair, outer.n);
  if (p.bits < RATING_BITS) return new Response(null, { status: 400 });
  if (voter === previous) return new Response(null, { status: 204 });

  const changes = [];
  for (const theme of await ratingThemes()) {
    const [target, old] = await Promise.all([
      ratingHash(theme, voter),
      ratingHash(theme, previous),
    ]);
    const rows = await env.DB.prepare(
      'SELECT voter_hash, stars FROM theme_ratings WHERE theme = ? AND voter_hash IN (?, ?)',
    ).bind(theme, target, old).all();
    const targetRow = rows.results.find((row) => row.voter_hash === target);
    const oldRow = rows.results.find((row) => row.voter_hash === old);
    if (targetRow || oldRow) {
      changes.push(env.DB.prepare(
        `INSERT INTO theme_ratings (theme, voter_hash, stars) VALUES (?, ?, ?)
         ON CONFLICT(theme, voter_hash) DO UPDATE SET stars = excluded.stars,
         updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now')`,
      ).bind(theme, target, targetRow?.stars ?? oldRow.stars));
      changes.push(env.DB.prepare(
        'DELETE FROM theme_ratings WHERE theme = ? AND voter_hash = ?',
      ).bind(theme, old));
    }
  }
  if (changes.length) await env.DB.batch(changes);
  return new Response(null, { status: 204 });
}

async function ratings(request, env) {
  const address = request.headers.get('cf-connecting-ip') ?? '';
  if (env.RATING_LIMIT && !(await env.RATING_LIMIT.limit({ key: address })).success) {
    return new Response(null, { status: 429 });
  }
  // Without `themes`, every theme that may be rated; `themes` in the answer
  // is always the whole list, so the apps need none of their own.
  const requested = new URL(request.url).searchParams.get('themes');
  const ratable = await ratingThemes();
  const allowed = [...ratable];
  const themes = requested == null ? allowed : [...new Set(requested.split(',').filter((id) => ratable.has(id)))];
  if (themes.length === 0) return Response.json({ ratings: {}, themes: allowed }, { headers: { 'cache-control': 'no-store' } });
  const rows = await env.DB.prepare(
    `SELECT theme, ROUND(AVG(stars), 2) AS average, COUNT(*) AS count
     FROM theme_ratings WHERE theme IN (${themes.map(() => '?').join(', ')}) GROUP BY theme`,
  ).bind(...themes).all();
  const summary = Object.fromEntries(rows.results.map(({ theme, average, count }) => [theme, { average, count }]));
  return Response.json({ ratings: summary, themes: allowed }, { headers: { 'cache-control': 'no-store' } });
}

// Every version ever released on GitHub, or null when GitHub did not answer.
async function releasedVersions() {
  try {
    const r = await fetch(`https://api.github.com/repos/${REPO}/releases?per_page=100`, {
      headers: { 'User-Agent': 'opendash-usage', Accept: 'application/vnd.github+json' },
    });
    if (!r.ok) return null;
    return [...new Set((await r.json()).map((x) => String(x.tag_name).replace(/^v/, '')))];
  } catch {
    return null;
  }
}

function median(xs) {
  const s = [...xs].sort((a, b) => a - b);
  return s.length ? s[Math.floor(s.length / 2)] : 0;
}

async function stats(request, env) {
  if (!env.STATS_TOKEN || request.headers.get('authorization') !== `Bearer ${env.STATS_TOKEN}`) {
    return new Response(null, { status: 404 });
  }
  const all = async (sql, ...args) => (await env.DB.prepare(sql).bind(...args).all()).results;
  const released = await releasedVersions();
  const inReleased = released?.length ? `app IN (${released.map(() => '?').join(',')})` : '0';
  const weeks = await all(
    `SELECT week, COUNT(*) AS users, SUM(new) AS new, SUM(${inReleased}) AS released, SUM(corrections > 0) AS corrected FROM pings GROUP BY week ORDER BY week DESC LIMIT 27`,
    ...(released ?? []),
  );
  // A week far above the four before it is worth a look before it is believed.
  for (let i = 0; i < weeks.length; i++) {
    const before = weeks.slice(i + 1, i + 5).map((w) => w.users);
    weeks[i].suspect = before.length > 0 && weeks[i].users > 3 * median(before) + 20;
    if (!released) weeks[i].released = null;
  }
  const latest = 'week = (SELECT MAX(week) FROM pings)';
  return Response.json({
    installs: (await all('SELECT COUNT(*) AS n FROM pings WHERE new = 1'))[0].n,
    releasedVersions: released,
    weekly: weeks.slice(0, 26),
    latestWeek: {
      versions: await all(`SELECT app, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY app ORDER BY n DESC`),
      scooters: await all(
        `SELECT gen, model, moveos, stock, android, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY gen, model, moveos, stock, android ORDER BY n DESC`,
      ),
      themes: await all(`SELECT theme, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY theme ORDER BY n DESC`),
      countries: await all(`SELECT country, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY country ORDER BY n DESC`),
      // legacy: the address in apps before 0.3.4, which forks copied.
      via: await all(`SELECT via, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY via ORDER BY n DESC`),
      // Every scooter that sent its eMMC, by chip, age and wear.
      storage: await all(
        `SELECT gen, emmc_chip, emmc_year, emmc_life, emmc_eol, COUNT(*) AS n FROM pings WHERE ${latest} AND emmc_chip != '' GROUP BY gen, emmc_chip, emmc_year, emmc_life, emmc_eol ORDER BY n DESC`,
      ),
      // Whether the protections hold, by generation and software.
      protection: await all(
        `SELECT gen, moveos, fw_block, cell_fw, COUNT(*) AS n FROM pings WHERE ${latest} AND (fw_block != '' OR cell_fw != '') GROUP BY gen, moveos, fw_block, cell_fw ORDER BY n DESC`,
      ),
      // Which update source reaches releases, by generation and software:
      // how often the bare-IP mirror is what answers over mobile data.
      sources: await all(
        `SELECT gen, moveos, upd_src, COUNT(*) AS n FROM pings WHERE ${latest} AND upd_src != '' GROUP BY gen, moveos, upd_src ORDER BY n DESC`,
      ),
      // Whether over-the-air updates connect over the scooter's own mobile
      // data, and how, by generation and software.
      lte: await all(
        `SELECT gen, moveos, lte, COUNT(*) AS n FROM pings WHERE ${latest} AND lte != '' GROUP BY gen, moveos, lte ORDER BY n DESC`,
      ),
      link: await all(
        `SELECT gen, moveos, link, COUNT(*) AS n FROM pings WHERE ${latest} AND link != '' GROUP BY gen, moveos, link ORDER BY n DESC`,
      ),
      hardware: await all(
        `SELECT gen, ${HARDWARE.join(', ')}, COUNT(*) AS n FROM pings WHERE ${latest} GROUP BY gen, ${HARDWARE.join(', ')} ORDER BY n DESC`,
      ),
    },
  });
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method === 'POST' && pathname === '/v1/ping') return ping(request, env);
    if (request.method === 'GET' && pathname === '/v1/stats') return stats(request, env);
    if (request.method === 'POST' && pathname === '/v1/rating') return ratingVote(request, env);
    if (request.method === 'POST' && pathname === '/v1/rating/pair') return pairRatings(request, env);
    if (request.method === 'GET' && pathname === '/v1/ratings') return ratings(request, env);
    if (request.method === 'GET' && pathname === '/v1/my-ratings') return myRatings(request, env);
    return new Response(null, { status: 404 });
  },
};
