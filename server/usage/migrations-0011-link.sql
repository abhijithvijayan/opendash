-- How far over-the-air updates got in the week, sent from 0.6.0-beta.34 on.
-- Run once on the live database, before deploying the Worker:
--   npx wrangler d1 execute opendash-usage --remote --file migrations-0011-link.sql
ALTER TABLE pings ADD COLUMN link TEXT NOT NULL DEFAULT '';
