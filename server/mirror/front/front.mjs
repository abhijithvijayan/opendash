// The mirror's front door on a bare IP, for networks that pass HTTPS to an IP
// and not to names (the scooter's mobile data stalled every named host it was
// tried on, and 1.1.1.1 by address answered). The apps trust this server's
// self-signed certificate only by its SHA-256, which the signed catalogue
// carries with the address. It forwards /gh/*, /catalog/v1/* and /themes/v1/* to the Worker and nothing else,
// passes on no address or header of the caller but If-None-Match, logs nothing.
//
//   ORIGIN=https://203.0.113.5 CERT=cert.pem KEY=key.pem node front.mjs
import { createServer } from 'node:https';
import { readFileSync } from 'node:fs';
import { Readable } from 'node:stream';

const UPSTREAM = process.env.UPSTREAM ?? 'https://opendash-releases.abhijithvijayan.workers.dev';
const PASS_BACK = ['content-type', 'content-length', 'etag', 'cache-control'];

export function handler(origin, upstream = UPSTREAM, fetchFn = fetch) {
  return async (req, res) => {
    if (req.method !== 'GET' || !(req.url.startsWith('/gh/') || req.url.startsWith('/catalog/v1/') || req.url.startsWith('/themes/v1/'))) {
      res.writeHead(404).end('not found');
      return;
    }
    try {
      const headers = { 'X-Mirror-Origin': origin, 'User-Agent': 'opendash-releases-front' };
      if (req.headers['if-none-match']) headers['If-None-Match'] = req.headers['if-none-match'];
      const up = await fetchFn(upstream + req.url, { headers });
      const out = {};
      for (const h of PASS_BACK) if (up.headers.get(h)) out[h] = up.headers.get(h);
      res.writeHead(up.status, out);
      if (up.body) Readable.fromWeb(up.body).pipe(res);
      else res.end();
    } catch {
      res.writeHead(502).end('upstream unavailable');
    }
  };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { ORIGIN, CERT, KEY, PORT = '443' } = process.env;
  if (!/^https:\/\//.test(ORIGIN ?? '') || !CERT || !KEY) {
    console.error('ORIGIN=https://<this ip> CERT=… KEY=… node front.mjs');
    process.exit(1);
  }
  createServer({ cert: readFileSync(CERT), key: readFileSync(KEY) }, handler(ORIGIN)).listen(Number(PORT));
}
