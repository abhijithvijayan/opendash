-- Whether Ola's drive-mode switch-off of mobile data was found on, sent
-- from 0.6.0-beta.38 on.
-- Run once on the live database, before deploying the Worker:
--   npx wrangler d1 execute opendash-usage --remote --file migrations-0012-lte.sql
ALTER TABLE pings ADD COLUMN lte TEXT NOT NULL DEFAULT '';
