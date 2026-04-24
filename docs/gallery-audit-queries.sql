-- Этап 1: SQL-набор для аудита структуры и статусов legacy-базы
-- Запускать read-only пользователем.

-- 1) Список таблиц по ключевым маскам
SELECT table_name
FROM information_schema.tables
WHERE table_schema = DATABASE()
  AND (
    table_name LIKE '%contest%'
    OR table_name LIKE '%application%'
    OR table_name LIKE '%participant%'
    OR table_name LIKE '%work%'
    OR table_name LIKE '%user%'
    OR table_name LIKE '%publication%'
    OR table_name LIKE '%diplom%'
    OR table_name LIKE '%status%'
  )
ORDER BY table_name;

-- 2) Поля ключевых таблиц
SELECT table_name, column_name, column_type, is_nullable, column_key, extra
FROM information_schema.columns
WHERE table_schema = DATABASE()
  AND table_name IN ('contests', 'applications', 'participants', 'works', 'users', 'gallery_publications')
ORDER BY table_name, ordinal_position;

-- 3) Внешние ключи
SELECT
    kcu.table_name,
    kcu.column_name,
    kcu.referenced_table_name,
    kcu.referenced_column_name,
    rc.update_rule,
    rc.delete_rule
FROM information_schema.key_column_usage kcu
LEFT JOIN information_schema.referential_constraints rc
  ON rc.constraint_schema = kcu.table_schema
 AND rc.constraint_name = kcu.constraint_name
WHERE kcu.table_schema = DATABASE()
  AND kcu.referenced_table_name IS NOT NULL
  AND kcu.table_name IN ('contests', 'applications', 'participants', 'works', 'gallery_publications')
ORDER BY kcu.table_name, kcu.column_name;

-- 4) Индексы (текущее состояние)
SELECT
    table_name,
    index_name,
    non_unique,
    seq_in_index,
    column_name,
    index_type
FROM information_schema.statistics
WHERE table_schema = DATABASE()
  AND table_name IN ('contests', 'applications', 'participants', 'works', 'gallery_publications')
ORDER BY table_name, index_name, seq_in_index;

-- 5) Инвентаризация статусов works
SELECT status, COUNT(*) AS cnt
FROM works
GROUP BY status
ORDER BY cnt DESC, status;

-- 6) Инвентаризация статусов applications
SELECT status, COUNT(*) AS cnt
FROM applications
GROUP BY status
ORDER BY cnt DESC, status;

-- 7) Проверка наличия критичных полей в participants
SELECT
    SUM(CASE WHEN COALESCE(public_number, '') = '' THEN 1 ELSE 0 END) AS missing_public_number,
    SUM(CASE WHEN COALESCE(fio, '') = '' THEN 1 ELSE 0 END) AS missing_fio,
    SUM(CASE WHEN COALESCE(region, '') = '' THEN 1 ELSE 0 END) AS missing_region,
    SUM(CASE WHEN COALESCE(education_organization, '') = '' THEN 1 ELSE 0 END) AS missing_education_organization,
    COUNT(*) AS total_participants
FROM participants;

-- 8) Проверка наличия путей изображений
SELECT
    SUM(CASE WHEN COALESCE(image_path, '') = '' THEN 1 ELSE 0 END) AS missing_image_path,
    SUM(CASE WHEN COALESCE(preview_path, '') = '' THEN 1 ELSE 0 END) AS missing_preview_path,
    COUNT(*) AS total_works
FROM works;

-- 9) Быстрый sanity-check связей
SELECT
    COUNT(*) AS total_works,
    SUM(CASE WHEN p.id IS NULL THEN 1 ELSE 0 END) AS works_without_participant,
    SUM(CASE WHEN a.id IS NULL THEN 1 ELSE 0 END) AS works_without_application,
    SUM(CASE WHEN c.id IS NULL THEN 1 ELSE 0 END) AS works_without_contest
FROM works w
LEFT JOIN participants p ON p.id = w.participant_id
LEFT JOIN applications a ON a.id = w.application_id
LEFT JOIN contests c ON c.id = w.contest_id;

-- 10) Кандидат на выборку публичной галереи (адаптировать имена полей при необходимости)
SELECT
    w.id AS work_id,
    p.public_number,
    p.fio,
    p.region,
    p.education_organization,
    c.title AS contest_title,
    w.title AS work_title,
    w.preview_path,
    w.image_path,
    w.status AS work_status,
    a.status AS application_status
FROM works w
JOIN participants p ON p.id = w.participant_id
JOIN applications a ON a.id = w.application_id
JOIN contests c ON c.id = w.contest_id
WHERE w.status IN ('accepted', 'reviewed_accepted')
  AND a.status NOT IN ('rejected', 'draft', 'correction_required', 'pending')
  AND COALESCE(w.image_path, '') <> ''
  AND COALESCE(p.public_number, '') <> ''
ORDER BY w.id DESC
LIMIT 50;
