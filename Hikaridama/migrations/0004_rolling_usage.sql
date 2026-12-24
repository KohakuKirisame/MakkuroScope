-- SPDX-License-Identifier: AGPL-3.0-only
-- A different digest per dimension prevents cross-field joins. Keep only the most recent value.
CREATE TABLE usage_activity (member TEXT PRIMARY KEY, dimension TEXT NOT NULL, bucket TEXT NOT NULL, last_day TEXT NOT NULL) WITHOUT ROWID;
CREATE INDEX usage_activity_day ON usage_activity(last_day);
-- Histogram totals have no member or request key.
CREATE TABLE usage_daily_bins (day TEXT NOT NULL, dimension TEXT NOT NULL, bucket TEXT NOT NULL, samples INTEGER NOT NULL, PRIMARY KEY(day,dimension,bucket)) WITHOUT ROWID;
