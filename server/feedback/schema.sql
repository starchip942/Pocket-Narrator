CREATE TABLE IF NOT EXISTS messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at INTEGER NOT NULL,            -- ms since 1970
  kind TEXT NOT NULL,             -- 'bug', 'idea' or 'crash'
  message TEXT NOT NULL,
  app TEXT NOT NULL, os TEXT NOT NULL, device TEXT NOT NULL,
  done INTEGER NOT NULL DEFAULT 0
);
-- How many messages a sender has sent today. Kept apart from the messages, so the two can't be joined.
CREATE TABLE IF NOT EXISTS hits (day TEXT NOT NULL, who TEXT NOT NULL, n INTEGER NOT NULL, PRIMARY KEY (day, who));
