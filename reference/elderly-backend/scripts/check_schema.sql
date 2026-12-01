-- Elderly / MediVision: read-only schema check. Run it against the database after `alembic upgrade head`.
-- Nothing here changes data.

\echo '=== 1. Tables (expected 17 + alembic_version = 18 rows) ==='
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE' ORDER BY table_name;

\echo '=== 2. Column count per table (expected total 100 in the 17 tables) ==='
SELECT table_name, count(*) AS columns FROM information_schema.columns
WHERE table_schema = 'public' AND table_name <> 'alembic_version'
GROUP BY table_name ORDER BY table_name;

\echo '=== 3. Foreign keys (expected 17 rows) ==='
SELECT tc.table_name, kcu.column_name, ccu.table_name AS references_table,
       ccu.column_name AS references_column, rc.delete_rule
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu
     ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema
JOIN information_schema.constraint_column_usage ccu
     ON ccu.constraint_name = tc.constraint_name AND ccu.table_schema = tc.table_schema
JOIN information_schema.referential_constraints rc
     ON rc.constraint_name = tc.constraint_name AND rc.constraint_schema = tc.table_schema
WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = 'public'
ORDER BY tc.table_name, kcu.column_name;

\echo '=== 4. Primary keys and unique constraints ==='
SELECT tc.table_name, tc.constraint_type,
       string_agg(kcu.column_name, ', ' ORDER BY kcu.ordinal_position) AS columns
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu
     ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema
WHERE tc.constraint_type IN ('PRIMARY KEY', 'UNIQUE') AND tc.table_schema = 'public'
GROUP BY tc.table_name, tc.constraint_name, tc.constraint_type
ORDER BY tc.table_name, tc.constraint_type DESC;

\echo '=== 5. Indexes ==='
SELECT tablename, indexname FROM pg_indexes WHERE schemaname = 'public' ORDER BY tablename, indexname;

\echo '=== 6. Columns that may be NULL (expected only the optional ones) ==='
SELECT table_name, column_name FROM information_schema.columns
WHERE table_schema = 'public' AND is_nullable = 'YES' AND table_name <> 'alembic_version'
ORDER BY table_name, column_name;

\echo '=== 7. CHECK constraints (expected: NO rows; the models define none) ==='
SELECT conrelid::regclass AS table_name, conname, pg_get_constraintdef(oid) AS definition
FROM pg_constraint WHERE contype = 'c' AND connamespace = 'public'::regnamespace ORDER BY 1, 2;

\echo '=== 8. Columns Gemini suggested changing ==='
\echo 'Expected: text_size integer NO | caregiver_id uuid NO | NO invited_email row | signature_backup bytea YES | dose_id uuid NO'
SELECT table_name, column_name, data_type, is_nullable FROM information_schema.columns
WHERE table_schema = 'public' AND (
      (table_name = 'users' AND column_name = 'text_size')
   OR (table_name = 'caregiver_links' AND column_name IN ('caregiver_id', 'invited_email'))
   OR (table_name = 'face_enrolments' AND column_name = 'signature_backup')
   OR (table_name = 'caregiver_notifications' AND column_name = 'dose_id'))
ORDER BY table_name, column_name;
