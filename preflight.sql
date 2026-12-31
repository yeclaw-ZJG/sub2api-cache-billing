-- Run with psql -X -v ON_ERROR_STOP=1 against a v0.2.30 to v0.2.34 database.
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
        RAISE EXCEPTION 'Expected official v0.2.30–v0.2.34 migration 252 and its exact checksum';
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
    IF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='255_recreate_ops_alert_silences.sql') THEN
        IF NOT EXISTS (
            SELECT 1 FROM schema_migrations WHERE filename='255_recreate_ops_alert_silences.sql' AND checksum='e92f244ced97af590d110f01e118431499dec6e1e0fc8334991b21fb64b2d6c7'
        ) OR NOT EXISTS (
            SELECT 1 FROM schema_migrations WHERE filename='254_allow_8k_image_usage.sql'
        ) THEN
            RAISE EXCEPTION 'Official alert silence migration checksum or prerequisite mismatch';
        END IF;
    ELSE
        RAISE NOTICE 'Official alert silence migration introduced in v0.2.34 is pending';
    END IF;
    -- Existing sites may already have the table. IF NOT EXISTS does not
    -- repair an incompatible table or a conflicting index.
    IF to_regclass('ops_alert_silences') IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1 FROM pg_class WHERE oid=to_regclass('ops_alert_silences') AND relkind IN ('r','p')
        ) OR (SELECT count(*) FROM (VALUES
              ('id','bigint',true),('rule_id','bigint',true),('platform','character varying(64)',true),
              ('group_id','bigint',false),('region','character varying(64)',false),
              ('until','timestamp with time zone',true),('reason','text',false),
              ('created_by','bigint',false),('created_at','timestamp with time zone',true)
            ) AS x(col,typ,nn) JOIN pg_attribute a ON a.attrelid=to_regclass('ops_alert_silences')
              AND a.attname=x.col AND NOT a.attisdropped AND a.attnum>0
              AND format_type(a.atttypid,a.atttypmod)=x.typ AND a.attnotnull=x.nn)<>9 THEN
            RAISE EXCEPTION 'Alert silence table is incompatible with official migration 255';
        END IF;
    ELSIF EXISTS (SELECT 1 FROM schema_migrations WHERE filename='255_recreate_ops_alert_silences.sql') THEN
        RAISE EXCEPTION 'Alert silence table missing after official migration 255';
    END IF;
    IF to_regclass('idx_ops_alert_silences_lookup') IS NOT NULL OR
       EXISTS (SELECT 1 FROM schema_migrations WHERE filename='255_recreate_ops_alert_silences.sql') THEN
        IF NOT EXISTS (
            SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid JOIN pg_am am ON am.oid=c.relam
            WHERE i.indexrelid=to_regclass('idx_ops_alert_silences_lookup')
              AND i.indrelid=to_regclass('ops_alert_silences') AND i.indisvalid AND i.indisready
              AND am.amname='btree' AND NOT i.indisunique AND i.indpred IS NULL
              AND i.indnkeyatts=5 AND i.indexprs IS NULL AND (
                SELECT array_agg(a.attname::text ORDER BY k.pos)
                FROM unnest(i.indkey) WITH ORDINALITY AS k(num,pos)
                JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.num
                WHERE k.pos<=i.indnkeyatts
              )=ARRAY['rule_id','platform','group_id','region','until']
        ) THEN
            RAISE EXCEPTION 'Official alert silence lookup index is missing or incompatible';
        END IF;
    END IF;
    IF EXISTS (
        SELECT 1 FROM schema_migrations
        WHERE substring(filename from '^([0-9]+)')::numeric >= 253
          AND filename NOT IN ('253_cache_billing_cap.sql', '253_group_image_price_8k.sql', '254_allow_8k_image_usage.sql', '255_recreate_ops_alert_silences.sql')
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
