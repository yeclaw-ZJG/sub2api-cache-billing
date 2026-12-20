-- Run with psql -X -v ON_ERROR_STOP=1 against an existing v0.2.30 database.
-- Only reads migration metadata and the catalog. No customer rows are queried.
BEGIN READ ONLY;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '20s';
DO $check$
DECLARE
    applied text;
    occupied integer;
    valid integer;
BEGIN
    IF to_regclass('groups') IS NULL OR to_regclass('usage_logs') IS NULL
       OR to_regclass('schema_migrations') IS NULL THEN
        RAISE EXCEPTION 'Missing Sub2API tables or incorrect search_path';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM schema_migrations
        WHERE filename = '252_channel_pricing_ultrafast_multiplier.sql'
          AND checksum = '458752b3523254ee60ab4a821261ab64df9216a6f208c1960e7b816f8c7cfd1d'
    ) THEN
        RAISE EXCEPTION 'Expected the official v0.2.30 migration 252 and its exact checksum';
    END IF;
    IF EXISTS (
        SELECT 1 FROM schema_migrations
        WHERE substring(filename from '^([0-9]+)')::numeric >= 253
          AND filename <> '253_cache_billing_cap.sql'
    ) THEN
        RAISE EXCEPTION 'Other migrations numbered 253 or later exist. Review the fork before deploying';
    END IF;
    SELECT checksum INTO applied FROM schema_migrations
    WHERE filename = '253_cache_billing_cap.sql';

    WITH expected(tbl, col, typ, nn) AS (
        VALUES ('groups'::regclass, 'cache_billing_cap', 'smallint'::regtype, true),
               ('usage_logs'::regclass, 'cache_billing_cap', 'smallint'::regtype, true),
               ('usage_logs'::regclass, 'cache_billing_shift', 'integer'::regtype, true),
               ('usage_logs'::regclass, 'cache_billing_costs', 'jsonb'::regtype, false)
    )
    SELECT count(*), count(*) FILTER (WHERE a.atttypid = e.typ AND a.attnotnull = e.nn)
    INTO occupied, valid FROM expected e JOIN pg_attribute a
        ON a.attrelid = e.tbl AND a.attname = e.col AND a.attnum > 0 AND NOT a.attisdropped;

    IF applied IS NULL AND occupied = 0 THEN
        RAISE NOTICE 'READY: migration 253 is not installed';
    ELSIF applied = '231bcf47bb39a9012d35cb864aff34c8b8ac7be3ff954c067e5e8d374e517b58' AND valid = 4 THEN
        RAISE NOTICE 'INSTALLED: migration and four column types match';
    ELSE
        RAISE EXCEPTION 'Cache billing columns or migration checksum conflict. Do not overwrite existing data';
    END IF;
END
$check$;
SELECT CASE WHEN EXISTS (
    SELECT 1 FROM schema_migrations WHERE filename = '253_cache_billing_cap.sql'
) THEN 'INSTALLED' ELSE 'READY' END AS cache_billing_check;
COMMIT;
