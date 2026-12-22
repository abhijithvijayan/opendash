-- The week code and corrections, sent from OpenDash 0.6 on.
-- Run once on the live database, before deploying the Worker:
--   npx wrangler d1 execute opendash-usage --remote --file migrations-0007-week-code.sql
ALTER TABLE pings ADD COLUMN wcode TEXT NOT NULL DEFAULT '';
ALTER TABLE pings ADD COLUMN corrections INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX IF NOT EXISTS pings_week_wcode ON pings (week, wcode) WHERE wcode != '';
CREATE TABLE IF NOT EXISTS correction_proofs (proof TEXT PRIMARY KEY, week TEXT NOT NULL);
