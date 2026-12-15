-- The protections OpenDash keeps on, sent from 0.6.0-beta.27 on.
-- Run once on the live database, before deploying the Worker:
--   npx wrangler d1 execute opendash-usage --remote --file migrations-0009-protection.sql
ALTER TABLE pings ADD COLUMN fw_block TEXT NOT NULL DEFAULT '';
ALTER TABLE pings ADD COLUMN cell_fw TEXT NOT NULL DEFAULT '';
