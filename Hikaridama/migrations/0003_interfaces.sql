-- SPDX-License-Identifier: AGPL-3.0-only
-- Only a one-way receipt and aggregate counts are retained. The receipt contains no cohort columns.
CREATE TABLE interface_receipts (digest TEXT PRIMARY KEY, nonce TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE interface_totals (probe_set INTEGER NOT NULL, model TEXT NOT NULL, os_version TEXT NOT NULL, family TEXT NOT NULL, item TEXT NOT NULL, contributors INTEGER NOT NULL, PRIMARY KEY(probe_set,model,os_version,family,item)) WITHOUT ROWID;
