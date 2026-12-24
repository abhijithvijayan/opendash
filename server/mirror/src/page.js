// The page a rider lands on: where to get the apps, from GitHub or
// straight from this mirror, and how to check what was downloaded. It is the
// address the dashboard's codes and the README give, on a name the project
// owns, so it stays where it is whatever happens to a repository.
import { qrSvg } from './qr.js';

/// The certificates releases are signed with (SHA-256), as Android and
/// `apksigner verify --print-certs` show them.
export const CERTS = {
  opendash: '25f012a33b86ab2365b480b594998a131fa8e0edc3768c9e258440f98d4ba7ee',
  companion: 'f1d52a0d7ca9b96a33f1fb68c3006d16b8065ef4a59b0d0cda624e3c44160472',
};

/// The apps, in the order a new rider needs them. `slug` is the name in
/// this page's own addresses (/get/<slug>); `asset`, when a release can
/// carry more than one APK, the one that is the app.
export const APPS = [
  {
    slug: 'companion',
    repo: 'abhijithvijayan/opendash-companion',
    name: 'OpenDash Companion',
    what: 'The phone app. It installs OpenDash on the scooter, keeps it updated, and sends themes and your own photos.',
    cert: 'companion',
    phone: true,
  },
  {
    slug: 'opendash',
    repo: 'abhijithvijayan/opendash',
    name: 'OpenDash',
    what: "The dashboard itself, for the scooter's own screen. The Companion installs it for you; download it only to install it on the scooter yourself over adb.",
    cert: 'opendash',
  },
  {
    slug: 'link',
    repo: 'abhijithvijayan/opendash-link-releases',
    name: 'OpenDash Link',
    what: "A part of OpenDash for over-the-air updates, on the scooter's screen. OpenDash and the Companion install it when it is wanted.",
    cert: 'opendash',
  },
  {
    slug: 'openauto',
    repo: 'abhijithvijayan/opendash-auto',
    asset: /^opendash-auto-.+\.apk$/,
    name: 'OpenAuto',
    what: "Android Auto on the scooter's screen: your Android phone's maps, music and calls. It sends the scooter's battery and range to the phone's maps, and shows the next turn on the dashboard.",
    install: 'Install it from OpenDash: Apps → Android Auto. It needs an Android phone, and replaces Headunit Revived.',
    licence: 'AGPL-3.0',
    upstream: ['Open Headunit', 'https://github.com/andreknieriem/open-headunit', 'andreknieriem'],
    cert: 'opendash',
    projection: true,
  },
  {
    slug: 'openplay',
    repo: 'abhijithvijayan/opendash-play',
    asset: /^opendash-play-.+\.apk$/,
    name: 'OpenPlay',
    what: "CarPlay on the scooter's screen: your iPhone's maps, music and calls. It sends the scooter's battery, range and speed to the iPhone, and shows the next turn on the dashboard.",
    install: 'Install it from OpenDash: Apps → CarPlay. It needs an iPhone, and replaces DiPlay.',
    licence: 'GPL-3.0',
    upstream: ['DiPlay', 'https://github.com/shihabal3amri/DiPlay', 'shihabal3amri'],
    cert: 'opendash',
    projection: true,
  },
];

/// The dashboard itself (public/shots): the README's pictures, drawn by
/// tool/screenshots from the app's own code, and three of the gallery's
/// themes as its check draws them (opendash-themes build/render).
export const SHOTS = [
  ['riding', 'Classic, the theme OpenDash starts with, riding in Hyper mode: speed, power, battery and range', 'Classic, the theme it starts with'],
  ['horizons', 'Horizons, a theme from the gallery: the readings over a photograph of a coast', 'Horizons, from the theme gallery'],
  ['cockpit', 'Cockpit, a theme from the gallery: speed between two blue power and speed ladders', 'Cockpit'],
  ['pulse', 'Pulse, a theme from the gallery: a thin dial with battery, range, trip and motor temperature around it', 'Pulse'],
  ['apps', 'Apps screen: recent apps, Android Auto, maps, music and a store', 'Apps, CarPlay and Android Auto'],
  ['diagnostics', 'Diagnostics overview: battery cells, motor and controller temperature, faults, switches and connections', 'Diagnostics at a glance, down to each cell'],
];

export const DEFAULT_LINKS = {
  telegram: 'https://t.me/opendash_official',
  youtube: 'https://www.youtube.com/@PracticalOverkill',
  instagram: 'https://www.instagram.com/practical.overkill',
};
const LINK_NAMES = { telegram: 'Telegram community', youtube: 'YouTube', instagram: 'Instagram' };

export const esc = (s) =>
  String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

const megabytes = (bytes) => (Number.isFinite(bytes) && bytes > 0 ? `${Math.max(1, Math.round(bytes / 1048576))} MB` : '');
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
function day(iso) {
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? '' : `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}
const spaced = (hex) => hex.replace(/(.{4})/g, '$1 ').trim();

const CSS = `
:root{--ink:#05070A;--lift:#0D1117;--bone:#ECEEF1;--ash:#8A919C;--slate:#232932;--sky:#78AEFF;--on-sky:#05070A}
@media (prefers-color-scheme:light){:root{--ink:#F3F5F8;--lift:#FFFFFF;--bone:#0B0F14;--ash:#56606D;--slate:#D3D9E1;--sky:#1D5FD1;--on-sky:#FFFFFF}}
*{box-sizing:border-box}
html{background:var(--ink);color:var(--bone);font:400 17px/1.55 Archivo,"Helvetica Neue",Helvetica,"Segoe UI",Roboto,Arial,sans-serif;-webkit-text-size-adjust:100%}
body{margin:0;padding:clamp(1.25rem,5vw,4rem) clamp(1.25rem,5vw,3rem) 4rem}
main{max-width:46rem;margin:0 auto}
a{color:var(--sky);text-underline-offset:.18em}
a:focus-visible,summary:focus-visible,button:focus-visible{outline:2px solid var(--sky);outline-offset:3px;border-radius:2px}
h1{font-size:1.15rem;font-weight:600;letter-spacing:.01em;margin:0}
h2{font-size:1.5rem;font-weight:600;line-height:1.2;margin:4rem 0 1rem}
p{margin:0 0 1rem;max-width:38rem}
.lede{color:var(--ash);margin-top:.35rem}
.first{display:grid;grid-template-columns:1fr auto;gap:2rem 3rem;align-items:end;margin-top:3rem;padding-bottom:2.5rem;
 background:repeating-linear-gradient(90deg,var(--slate) 0 2px,transparent 2px 14px) left bottom/100% 10px no-repeat}
.readout{font-size:clamp(4.5rem,19vw,9rem);font-weight:700;line-height:.86;letter-spacing:-.045em;font-variant-numeric:tabular-nums;margin:.5rem 0 1.25rem;overflow-wrap:anywhere}
.readout small{display:block;font-size:1.05rem;font-weight:500;letter-spacing:0;line-height:1.4;color:var(--ash);margin-top:.9rem}
.acts{display:flex;flex-wrap:wrap;gap:.75rem 1.25rem;align-items:center}
.go{display:inline-block;background:var(--sky);color:var(--on-sky);font-weight:600;text-decoration:none;padding:.8rem 1.25rem;border-radius:999px}
.code{width:9.5rem;margin:0}
.code svg{display:block;width:100%;height:auto;border-radius:6px}
.code figcaption{font-size:.8rem;line-height:1.35;color:var(--ash);margin-top:.5rem}
.app{border-top:1px solid var(--slate);padding:1.4rem 0}
.app:last-of-type{border-bottom:1px solid var(--slate)}
.app h3{font-size:1.1rem;font-weight:600;margin:0;display:flex;flex-wrap:wrap;gap:.25rem .75rem;align-items:baseline}
.app h3 span{font-weight:400;color:var(--ash);font-variant-numeric:tabular-nums}
.app p{color:var(--ash);margin:.3rem 0 .8rem}
.app ul,ul.plain{list-style:none;margin:0;padding:0;display:flex;flex-wrap:wrap;gap:.3rem 1.5rem}
.sum{font:400 .82rem/1.6 ui-monospace,"SF Mono",Menlo,Consolas,monospace;color:var(--ash);overflow-wrap:anywhere;margin:.6rem 0 0}
details{margin-top:.7rem}
summary{cursor:pointer;color:var(--ash);font-size:.9rem;width:fit-content}
ul.join{gap:.75rem 1.25rem;align-items:center}
ul.join li:first-child a{display:inline-block;border:1px solid var(--sky);border-radius:999px;padding:.6rem 1.1rem;text-decoration:none;font-weight:600}
dl{margin:0}
dt{font-weight:600;margin-top:1.1rem}
dd{margin:.15rem 0 0}
.none{color:var(--ash)}
h3.where{font-size:1.1rem;font-weight:600;margin:2rem 0 .5rem}
.warn{border-left:3px solid var(--sky);padding:.2rem 0 .2rem .9rem}
details.scooter{margin-top:1rem}
footer{margin-top:4.5rem;color:var(--ash);font-size:.9rem}
footer p{margin-bottom:.4rem}
textarea{width:100%;min-height:11rem;background:var(--lift);color:var(--bone);border:1px solid var(--slate);border-radius:8px;padding:.9rem;font:inherit;font-size:.95rem}
button{font:inherit;font-weight:600;background:var(--sky);color:var(--on-sky);border:0;border-radius:999px;padding:.7rem 1.2rem;cursor:pointer}
.shots img{display:block;width:100%;height:auto;aspect-ratio:5/3;background:var(--lift);border-radius:10px;border:1px solid var(--slate)}
.shots{display:grid;grid-template-columns:1fr 1fr;gap:1.5rem 1.25rem;margin:0}
.shots figure{margin:0}
.share{display:flex;flex-wrap:wrap;gap:.75rem 1.25rem;align-items:center}
.share code{font:400 .95rem/1.4 ui-monospace,"SF Mono",Menlo,Consolas,monospace;overflow-wrap:anywhere}
.shots figcaption{color:var(--ash);font-size:.9rem;margin-top:.5rem}
@media (max-width:34rem){.first{grid-template-columns:1fr}.code{display:none}.shots{grid-template-columns:1fr}}
`;

/// What a link to the page shows in a chat app or a search result: its
/// title, a line, and a picture (public/og.jpg, 1200x630, under WhatsApp's
/// 300 KB), all by absolute address.
export const DESCRIPTION =
  'A new dashboard for Ola S1 scooters: themes, apps over everything and Diagnostics down to each cell. Get the Companion app to install it. Free and open source.';

function previewTags({ origin, path = '/', title, description }) {
  if (!origin) return '';
  const url = `${origin}${path}`;
  const image = `${origin}/og.jpg`;
  return [
    `<meta name="description" content="${esc(description)}">`,
    `<link rel="canonical" href="${esc(url)}">`,
    '<meta property="og:type" content="website">',
    '<meta property="og:site_name" content="OpenDash">',
    `<meta property="og:title" content="${esc(title)}">`,
    `<meta property="og:description" content="${esc(description)}">`,
    `<meta property="og:url" content="${esc(url)}">`,
    `<meta property="og:image" content="${esc(image)}">`,
    '<meta property="og:image:type" content="image/jpeg">',
    '<meta property="og:image:width" content="1200">',
    '<meta property="og:image:height" content="630">',
    '<meta property="og:image:alt" content="OpenDash on an Ola S1 head unit: the Classic theme riding, and a photo theme">',
    '<meta name="twitter:card" content="summary_large_image">',
    `<meta name="twitter:title" content="${esc(title)}">`,
    `<meta name="twitter:description" content="${esc(description)}">`,
    `<meta name="twitter:image" content="${esc(image)}">`,
  ].join('');
}

function shell(title, body, script = '', preview = null) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="dark light"><meta name="theme-color" content="#05070A"><meta name="referrer" content="no-referrer"><title>${esc(title)}</title>${preview ? previewTags({ title, ...preview }) : ''}<link rel="icon" href="/icon.svg" type="image/svg+xml"><link rel="apple-touch-icon" href="/apple-touch-icon.png"><style>${CSS}</style></head><body><main>${body}</main>${script}</body></html>`;
}

function fileLinks(app, release, origin, githubUp) {
  if (!release) return '';
  const items = [`<li><a href="${esc(release.direct)}">Download ${app.phone ? '' : 'for the scooter '}${esc(release.version)}${release.size ? ` (${megabytes(release.size)})` : ''}</a></li>`];
  if (githubUp) items.push(`<li><a href="https://github.com/${esc(app.repo)}/releases/tag/${esc(encodeURIComponent(release.tag))}">On GitHub</a></li>`);
  return `<ul>${items.join('')}</ul>${release.sha256 ? `<p class="sum">SHA-256 ${esc(spaced(release.sha256))}</p>` : ''}`;
}

// Where an app's code is and whose it builds on.
function credit(a, githubUp) {
  const [name, url, author] = a.upstream;
  const source = githubUp ? `<a href="https://github.com/${esc(a.repo)}">Source</a>, ${esc(a.licence)}` : esc(a.licence);
  return `<p class="sum">${source}. Based on ${githubUp ? `<a href="${esc(url)}">${esc(name)}</a>` : esc(name)} by ${esc(author)}.</p>`;
}

/// The page. [apps]: each of [APPS] with `stable` and `beta` (either may be
/// null): `{version, tag, date, size, direct, sha256}`. [githubUp]: whether
/// GitHub is still asked, and so still worth linking to.
export function homePage({ apps, origin, links, githubUp }) {
  const companion = apps.find((a) => a.slug === 'companion');
  const first = companion?.stable ?? companion?.beta;
  const here = `${origin}/companion`;
  const hero = first
    ? `<section class="first"><div>
<p class="readout">${esc(first.version)}<small>OpenDash Companion for Android${first.date ? `, released ${esc(first.date)}` : ''}</small></p>
<div class="acts"><a class="go" href="${esc(first.direct)}">Download the Companion${first.size ? ` (${megabytes(first.size)})` : ''}</a>${githubUp ? `<a href="https://github.com/${esc(companion.repo)}/releases/tag/${esc(encodeURIComponent(first.tag))}">Get it from GitHub</a>` : ''}</div>
</div><figure class="code">${qrSvg(here, { label: 'A code that opens this page' })}<figcaption>On a computer? Scan to open this page on your phone.</figcaption></figure></section>`
    : `<section class="first"><div><p class="readout">—<small>The Companion's newest release could not be read just now. Try again in a few minutes, or ask in the community below.</small></p></div></section>`;

  const row = (a) => {
      const shown = a.stable ?? a.beta;
      const beta = a.stable && a.beta ? `<details><summary>Beta ${esc(a.beta.version)}${a.beta.date ? `, ${esc(a.beta.date)}` : ''}</summary>${fileLinks(a, a.beta, origin, githubUp)}</details>` : '';
      return `<section class="app" id="${esc(a.slug)}"><h3>${esc(a.name)} <span>${shown ? `${esc(shown.version)}${shown.date ? `, ${esc(shown.date)}` : ''}` : 'not available just now'}</span></h3>
<p>${esc(a.what)}</p>${a.install ? `<p>${esc(a.install)}</p>` : ''}${shown ? fileLinks(a, shown, origin, githubUp) : ''}${beta}${a.upstream ? credit(a, githubUp) : ''}</section>`;
  };
  const kind = (a) => APPS.find((x) => x.slug === a.slug) ?? {};
  const phoneRows = apps.filter((a) => kind(a).phone).map(row).join('');
  const scooterRows = apps.filter((a) => !kind(a).phone && !kind(a).projection).map(row).join('');
  const projectionRows = apps.filter((a) => kind(a).projection).map(row).join('');
  const share = `${origin}/`;

  const follow = Object.entries(LINK_NAMES)
    .filter(([name]) => links[name])
    .map(([name, title]) => `<li><a href="${esc(links[name])}">${title}</a></li>`)
    .join('');

  return shell(
    'OpenDash: get the apps',
    `<header><h1>OpenDash</h1><p class="lede">A dashboard for the screen of Ola S1 scooters, not an app for your phone. On your phone you need only the Companion: it puts OpenDash on the scooter and keeps it up to date.</p></header>
${hero}
<h2>Join the community</h2>
<p>Other riders, help with installing, and news of each release.</p>
<ul class="plain join">${follow}</ul>
<h2>What it looks like</h2>
<div class="shots">${SHOTS.map(([file, alt, caption]) => `<figure><img src="/shots/${file}.webp" width="800" height="480" loading="lazy" alt="${esc(alt)}"><figcaption>${esc(caption)}</figcaption></figure>`).join('')}</div>
<h2>All the apps</h2>
<h3 class="where">On your phone</h3>
${phoneRows}
<h3 class="where">On the scooter, not on a phone</h3>
<p class="warn">OpenDash and OpenDash Link run only on the scooter's own screen. On a phone they do nothing useful, and OpenDash asks to become the phone's home screen. Riders never need to download these: the Companion installs them on the scooter.</p>
<details class="scooter"><summary>Files for installing on the scooter by hand (adb)</summary>
${scooterRows}
</details>
<h3 class="where">Android Auto and CarPlay, on the scooter's screen</h3>
<p>OpenDash's own Android Auto and CarPlay, signed with OpenDash's key. They too go on the scooter, not on your phone, and OpenDash installs them.</p>
${projectionRows}
<h2>Check what you downloaded</h2>
<p>Every release is signed with one of two keys, and the apps install only what is signed with them. To check a file yourself, compare its SHA-256 with the one listed above, or its signing certificate with these.</p>
<dl><dt>OpenDash, OpenDash Link, OpenAuto and OpenPlay</dt><dd class="sum">${esc(spaced(CERTS.opendash))}</dd><dt>OpenDash Companion</dt><dd class="sum">${esc(spaced(CERTS.companion))}</dd></dl>
<h2>Something not working?</h2>
<p><a href="${esc(origin)}/report">Report a problem</a>. From the scooter, Settings → About has a code that fills in your versions for you.</p>
<h2>Share this page</h2>
<p>Know another rider? Send them this address.</p>
<div class="share"><code>${esc(share)}</code><button id="share" type="button" hidden>Share</button></div>
<footer>${githubUp ? `<p>The source is at <a href="https://github.com/abhijithvijayan/opendash">github.com/abhijithvijayan/opendash</a>.</p>` : ''}<p>OpenDash is an independent project. It is not made by or affiliated with Ola Electric.</p></footer>`,
    `<script>(function(){var b=document.getElementById('share'),u=${JSON.stringify(share).replace(/</g, '\\u003c')};b.hidden=false;b.addEventListener('click',function(){if(navigator.share){navigator.share({title:document.title,url:u}).catch(function(){});return}(navigator.clipboard?navigator.clipboard.writeText(u):Promise.reject()).then(function(){b.textContent='Copied'},function(){b.textContent='Copy the address above'})})})();</script>`,
    { origin, description: DESCRIPTION },
  );
}

/// Where a report goes when GitHub's issues cannot take it: the details the
/// dashboard filled in, to copy, and the community to send them to.
export function reportPage({ body, links }) {
  const community = links.telegram ?? DEFAULT_LINKS.telegram;
  return shell(
    'OpenDash: report a problem',
    `<header><h1>OpenDash</h1><p class="lede">Report a problem</p></header>
<h2>Tell the community what happened</h2>
<p>Copy the details below, add what you were doing and what went wrong, and post it in the <a href="${esc(community)}">Telegram community</a>. A log from the Companion (Share logs) helps a great deal.</p>
<textarea id="details" aria-label="Details of your scooter and what happened">${esc(body || 'OpenDash version:\nScooter model and software:\n\nWhat happened:\n')}</textarea>
<p style="margin-top:1rem"><button id="copy" type="button">Copy the details</button></p>
<footer><p>Nothing typed here is sent anywhere until you post it yourself.</p></footer>`,
    `<script>document.getElementById('copy').addEventListener('click',function(){var t=document.getElementById('details');t.select();(navigator.clipboard?navigator.clipboard.writeText(t.value):Promise.reject()).catch(function(){document.execCommand('copy')});this.textContent='Copied'});</script>`,
  );
}
