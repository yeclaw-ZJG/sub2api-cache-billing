
-- yeclaw | psql -X -v from_ts=... -v to_ts=... -f profit.sql
\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL statement_timeout = '30s';
WITH eligible AS (
  SELECT l.group_id, l.cache_billing_shift AS shifted, l.actual_cost AS charged,
         CASE WHEN jsonb_typeof(l.cache_billing_costs->'uncapped_actual_cost') = 'number'
              THEN (l.cache_billing_costs->>'uncapped_actual_cost')::numeric END AS baseline
  FROM public.usage_logs l
  JOIN public.users u ON u.id=l.user_id AND u.role <> 'admin'
  WHERE l.created_at >= :'from_ts'::timestamptz AND l.created_at < :'to_ts'::timestamptz
    AND l.billing_type=0 AND l.cache_billing_shift > 0
)
SELECT group_id, count(*) AS adjusted_rows,
       count(*) FILTER (WHERE baseline IS NULL OR charged IS NULL) AS missing_comparison,
       sum(shifted) AS reclassified_tokens,
       sum(baseline) FILTER (WHERE charged IS NOT NULL) AS uncapped,
       sum(charged) FILTER (WHERE baseline IS NOT NULL) AS billed,
       sum(charged-baseline) AS incremental_gross_profit
FROM eligible GROUP BY group_id ORDER BY group_id;
COMMIT;
