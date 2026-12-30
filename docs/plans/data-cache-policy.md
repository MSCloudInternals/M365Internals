# Module data cache policy

Baseline `724b47d`. One change for the in-memory data cache. No live calls, release, authentication changes or persistent settings.

## Contract

* Default to 15 minutes for all data. HomeData changes from five minutes to 15. Keep each feature's cache keys, Force behavior and invalidation. Shorter and longer durations are user choices.
* Export one local command, `Set-M365DataCachePolicy -Minutes 30`. Accept whole minutes from 0 through 1440, bounding staleness at one day. Zero disables data caching. Provide a mutually exclusive `-Reset` for the default. Require one of two mandatory parameter sets without a default. Reject false Reset. Validate the original scalar as an integer before conversion, rejecting null, fractions, arrays, strings and booleans. Check for a no-op first, then guard both update and eviction with one ShouldProcess at Medium impact. No portal connection, remote writes or output required.
* Apply to the current module instance across tenants and reconnects until reset or unload. A changed value immediately removes all data entries across tenants. The same effective value leaves entries intact. Preserve broker entries and freshness metadata. Normal disconnect and replacement still clear the cache.
* During a read, use the policy at publication. Disabling before publication prevents storage. A positive change permits fresh data to be stored under the new duration. No promise to cancel requests or revoke values already returned.

## Ownership

* The setter owns binding and confirmation. Keep one private module preference and one default. Centralize lifetime selection in the existing Set-M365Cache helper. Remove per-reader data durations and the portal CacheMinutes forwarding parameter. Include bootstrap ShellInfo, direct reads and both Enhanced Restore entries.
* Distinguish broker writes explicitly by a private broker lifetime parameter and entry metadata. Never identify broker entries by parsing keys. Check the entry tag before copying on disabled lookup. Treat untagged entries as data. Snapshot keys before selective eviction and leave connection generation and freshness untouched. Only the broker calculates its own lifetime. Preserve the independent absolute UTC deadline, Force ordering and fallback. Disabled data caching must leave broker lookup and publication operational.
* Reuse the cache's existing clear and lookup mechanisms for selective eviction and disabled reads. Preserve tenant prefixes, isolation, generation and readback assertions and the different post-copy expiry decisions pinned by #174. The separate clock correction uses UTC for creation, stored deadlines, pruning, lookup and caller rechecks of NotValidAfter. This keeps elapsed minutes consistent across daylight-saving transitions. The broker independently checks its UTC cutoff.
* Update the manifest, offline catalog, generated documentation, help, inventory and exact guardrails where needed. No new policy framework, per-getter switches, exported variables or additional discovery command.

## Acceptance and rollback

Run controlled-clock offline tests against the real cache for default, shorter and longer values, expiry boundaries, mixed tenants, reset, disabled reads and publication, unchanged settings, invalid input, WhatIf, confirmation, Force and re-entrant preference changes. Check broker coexistence, connection changes, pinned readback, bootstrap, direct readers and grouped results. Exercise packaging and help in a fresh process. Prove failures with deliberate changes to disabled publication and selective invalidation in disposable copies.

Require independent Grok, DeepSeek and fresh Astra review against the exact diff, full offline validation, both pinned PowerShell function suites and all selected hosted gates. Merge only a reviewed green head. Revert the command, wiring, tests and docs together and verify original defaults and exports.
