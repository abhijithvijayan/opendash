-- Public theme ratings, kept separately from the anonymous install counts.
CREATE TABLE IF NOT EXISTS theme_ratings (
  theme      TEXT    NOT NULL,
  voter_hash TEXT    NOT NULL,
  stars      INTEGER NOT NULL CHECK (stars BETWEEN 1 AND 5),
  created_at TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  updated_at TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  PRIMARY KEY (theme, voter_hash)
);
