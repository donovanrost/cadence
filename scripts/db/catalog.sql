-- One line per catalog fact of a database, for the structural comparison of verify_baselines.sh.
-- Schema qualifiers are stripped by the caller (sed), so layer placement is compared separately.
\pset format unaligned
\pset tuples_only on
SELECT 'table|' || c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.relkind IN ('r', 'p') AND n.nspname NOT IN ('pg_catalog', 'information_schema');
SELECT 'column|' || c.relname || '|' || lpad(rank() OVER (PARTITION BY a.attrelid ORDER BY a.attnum)::text, 4, '0') || '|' || a.attname || '|' || format_type(a.atttypid, a.atttypmod)
  || '|' || a.attnotnull || '|' || coalesce(pg_get_expr(d.adbin, d.adrelid), '') || '|'
  || coalesce((SELECT collname FROM pg_collation WHERE oid = a.attcollation AND a.attcollation <> t.typcollation), '')
  || '|' || a.attidentity || a.attgenerated
  FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_type t ON t.oid = a.atttypid LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
  WHERE c.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped 
    AND n.nspname NOT IN ('pg_catalog', 'information_schema');
SELECT 'constraint|' || c.relname || '|' || k.conname || '|' || pg_get_constraintdef(k.oid)
  FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname NOT IN ('pg_catalog', 'information_schema');
SELECT 'index|' || indexdef FROM pg_indexes WHERE schemaname NOT IN ('pg_catalog', 'information_schema');
SELECT 'trigger|' || pg_get_triggerdef(t.oid) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace WHERE NOT t.tgisinternal AND true;
SELECT 'function|' || replace(pg_get_functiondef(p.oid), E'\n', ' ~ ') FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname NOT IN ('pg_catalog', 'information_schema');
SELECT 'sequence|' || s.sequencename || '|' || s.data_type || '|' || s.start_value || '|' || s.increment_by
  || '|' || s.max_value || '|' || s.min_value || '|' || s.cycle FROM pg_sequences s WHERE true;
SELECT 'view|' || v.viewname || '|' || replace(v.definition, E'\n', ' ~ ') FROM pg_views v
  WHERE v.schemaname NOT IN ('pg_catalog', 'information_schema');
