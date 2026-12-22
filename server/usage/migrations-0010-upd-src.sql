-- Which update source last answered a check, sent from 0.6.0-beta.29 on.
-- Run once on the live database, before deploying the Worker:
--   npx wrangler d1 execute opendash-usage --remote --file migrations-0010-upd-src.sql
ALTER TABLE pings ADD COLUMN upd_src TEXT NOT NULL DEFAULT '';
