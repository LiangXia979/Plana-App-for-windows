-- Only daily totals. No raw events, identifiers, request metadata or text.
CREATE TABLE IF NOT EXISTS plana_counts_v1 (
  day TEXT NOT NULL,
  build INTEGER NOT NULL CHECK (build BETWEEN 1 AND 9999),
  kind TEXT NOT NULL CHECK (kind IN ('crash', 'performance', 'help')),
  metric TEXT NOT NULL,
  total INTEGER NOT NULL CHECK (total > 0),
  PRIMARY KEY (day, build, kind, metric)
) WITHOUT ROWID;

-- The denominator excludes clarification prompts. Error counters can coexist
-- with a confirmed local answer and must never enter the denominator twice.
CREATE VIEW IF NOT EXISTS plana_help_daily_v1 AS
WITH counts AS (
  SELECT day, build,
    sum(CASE WHEN metric IN ('local_hit','assist_hit') THEN total ELSE 0 END) AS hits,
    sum(CASE WHEN metric IN ('local_partial','assist_partial') THEN total ELSE 0 END) AS partials,
    sum(CASE WHEN metric IN ('local_miss','assist_miss') THEN total ELSE 0 END) AS misses,
    sum(CASE WHEN metric IN ('local_failed','assist_failed') THEN total ELSE 0 END) AS failures,
    sum(CASE WHEN metric IN ('local_clarify','assist_clarify') THEN total ELSE 0 END) AS clarifications,
    sum(CASE WHEN metric='err_limit' THEN total ELSE 0 END) AS limited,
    sum(CASE WHEN metric='err_timeout' THEN total ELSE 0 END) AS timeouts,
    sum(CASE WHEN metric='err_network' THEN total ELSE 0 END) AS network_errors,
    sum(CASE WHEN metric='err_other' THEN total ELSE 0 END) AS other_errors
  FROM plana_counts_v1 WHERE kind='help' GROUP BY day,build
)
SELECT day,build,
  hits + partials + misses + failures AS queries,
  round(100.0 * hits / nullif(hits + partials + misses + failures,0), 1) AS hit_percent,
  hits,partials,misses,failures,clarifications,limited,timeouts,network_errors,other_errors
FROM counts;

-- User-initiated submissions only. No client ID or link to the counters.
CREATE TABLE IF NOT EXISTS plana_feedback_v1 (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  day TEXT NOT NULL,
  build INTEGER NOT NULL CHECK (build BETWEEN 1 AND 9999),
  source TEXT NOT NULL CHECK (source IN ('help','chat')),
  reason TEXT NOT NULL CHECK (reason IN ('wrong','missing','intent','steps','other')),
  note TEXT CHECK (length(note) BETWEEN 1 AND 600),
  question TEXT CHECK (length(question) BETWEEN 1 AND 2000),
  answer TEXT CHECK (length(answer) BETWEEN 1 AND 4000),
  CHECK ((question IS NULL) = (answer IS NULL))
);
CREATE INDEX IF NOT EXISTS plana_feedback_day_v1 ON plana_feedback_v1(day);
