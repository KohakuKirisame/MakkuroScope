-- SPDX-License-Identifier: AGPL-3.0-only
-- Independent, expiring receipt digests. No request or installation level join key.
CREATE TABLE usage_v2_receipts (valid_through TEXT NOT NULL, digest TEXT NOT NULL, PRIMARY KEY(valid_through,digest)) WITHOUT ROWID;
-- Period is a UTC month (YYYY-MM) or a UTC Monday (YYYY-MM-DD).
CREATE TABLE usage_period_totals (period TEXT NOT NULL, dimension TEXT NOT NULL, bucket TEXT NOT NULL, samples INTEGER NOT NULL, contributors INTEGER NOT NULL, PRIMARY KEY(period,dimension,bucket)) WITHOUT ROWID;
