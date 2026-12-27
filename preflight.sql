-- Run with psql -X -v ON_ERROR_STOP=1 against a v0.2.30 to v0.2.33 database.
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
        WHERE filename='252_channel_pricing_ultrafast_multiplier.sql'
          AND checksum='458752b3523254ee60ab4a821261ab64df9216a6f208c1960e7b816f8c7cfd1d'
    ) THEN
        RAISE EXCEPTION 'Expected official v0.2.30–v0.2.33 migration 252 and its exact checksum';
    END IF;
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='253_group_image_price_8k.sql') THEN
        IF NOT EXISTS (
            SELECT 1 FROM schema_migrations WHERE filename='253_group_image_price_8k.sql'
              AND checksum='374502b6fb23349053fa71cb9ee73f51c6ea3f9d1544df1344cf5e374398579c'
        ) OR NOT EXISTS (
            SELECT 1 FROM pg_attribute
            WHERE attrelid='groups'::regclass AND attname='image_price_8k'
              AND NOT attisdropped AND NOT attnotnull AND attnum > 0
              AND format_type(atttypid, atttypmod) = 'numeric(20,8)'
        ) THEN
            RAISE EXCEPTION 'Official 8K price migration checksum or column mismatch';
        END IF;
    ELSIF EXISTS (
        SELECT 1 FROM pg_attribute WHERE attrelid='groups'::regclass
        AND attname='image_price_8k' AND NOT attisdropped
    ) THEN
        RAISE EXCEPTION 'Unexpected image_price_8k column before official migration';
    ELSE
        RAISE NOTICE 'Official 8K price migration introduced in v0.2.31 is pending';
    END IF;
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='254_allow_8k_image_usage.sql') THEN
        IF NOT EXISTS (
            SELECT 1 FROM schema_migrations
             WHERE filename='254_allow_8k_image_usage.sql' AND checksum='aa4288638694b879398387c617dda47ef85def759a94a867ef1f720a23c2d479'
        ) OR NOT EXISTS (
            SELECT 1 FROM schema_migrations WHERE filename='253_group_image_price_8k.sql'
        ) THEN
            RAISE EXCEPTION 'Official 8K usage migration checksum or prerequisite mismatch';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM pg_constraint
             WHERE conrelid='usage_logs'::regclass AND contype='c'
               AND conname='usage_logs_image_billing_size_check'
               AND pg_get_constraintdef(oid) LIKE '%''8K''%'
               AND pg_get_constraintdef(oid) LIKE '%video_count%'
               AND pg_get_constraintdef(oid) LIKE '%billing_mode%'
        ) THEN
            RAISE EXCEPTION 'Official 8K usage constraint is missing or incomplete';
        END IF;
    ELSE
        RAISE NOTICE 'Official 8K usage migration introduced in v0.2.33 is pending';
    END IF;
    IF EXISTS (
        SELECT 1 FROM schema_migrations
        WHERE substring(filename from '^([0-9]+)')::numeric >= 253
          AND filename NOT IN ('253_cache_billing_cap.sql', '253_group_image_price_8k.sql', '254_allow_8k_image_usage.sql')
    ) THEN
        RAISE EXCEPTION 'Unrecognized migration at 253 or later. Review before deploying';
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
        RAISE NOTICE 'READY: cache billing migration is not installed';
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
