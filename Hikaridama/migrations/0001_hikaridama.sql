-- SPDX-License-Identifier: AGPL-3.0-only
CREATE TABLE reports (id TEXT PRIMARY KEY, owner_digest TEXT NOT NULL, payload TEXT NOT NULL CHECK(json_valid(payload)), expires INTEGER NOT NULL, link_digest TEXT, link_until INTEGER, consent INTEGER NOT NULL CHECK(consent IN(0,1)), review TEXT CHECK(review IS NULL OR (consent=1 AND review IN('compatible','limited','incompatible','rejected')))) STRICT;
CREATE INDEX report_expiry ON reports(expires);
CREATE INDEX report_review ON reports(consent,review,expires);
CREATE TABLE usage_receipts (month TEXT NOT NULL, request_digest TEXT NOT NULL, transaction_id TEXT NOT NULL, PRIMARY KEY(month,request_digest)) WITHOUT ROWID;
CREATE TABLE usage_totals (month TEXT NOT NULL, dimension TEXT NOT NULL, bucket TEXT NOT NULL, samples INTEGER NOT NULL, contributors INTEGER NOT NULL, PRIMARY KEY(month,dimension,bucket)) WITHOUT ROWID;
CREATE TABLE published (name TEXT PRIMARY KEY, payload TEXT NOT NULL CHECK(json_valid(payload))) STRICT;
