# Этап 1 — технический аудит legacy-базы для публичной галереи

Дата: 2026-04-24

## Контекст и границы

Цель этапа — получить **точную** карту данных для read-only Django-галереи (источник истины остаётся текущий сайт конкурса):

- где физически хранится изображение и preview;
- как устроены связи `work → participant → application → contest`;
- где хранятся ФИО, `public_number`, регион, учреждение;
- какие статусы означают «рисунок принят»;
- какие поля разрешены/запрещены для публичной выдачи.

> В репозитории `/workspace/gallery` нет исходников/миграций PHP-проекта `SbitnevPS/blago`, поэтому этот документ фиксирует **реализацию аудита**: точные SQL-проверки, формат результата и критерии принятия. После запуска SQL на целевой БД документ заполняется фактическими именами таблиц/полей.

---

## 1) Какие таблицы и артефакты проверяем

Обязательно:

- `contests`
- `applications`
- `participants`
- `works`
- `users`

Дополнительно (если есть):

- публикация в галерее (`gallery_publications`, `publications`, и т.п.);
- дипломы/выгрузки (`diploma*`);
- словари статусов (`*_statuses`, enum-справочники);
- история модерации (`*_history`, `moderation_*`).

---

## 2) Итоговая карта связей (что должно быть подтверждено)

Ожидаемая логическая цепочка:

```text
contest (1) ──< application (N)
application (1) ──< participant (N)
participant (1) ──< work (N)
```

Допустимые вариации (должны быть явно зафиксированы в результате аудита):

- `works.contest_id` (денормализация);
- `works.application_id` (прямая связь work → application);
- M:N через таблицы-связки.

---

## 3) Поля, которые должны быть найдены точно

### contests

- `contest_id`
- `contest_title`
- `contest_status` / `is_published`

### applications

- `application_id`
- `application_status`
- `contest_id`

### participants

- `participant_id`
- `fio` (полное ФИО)
- `first_name` (если отдельное поле есть)
- `age` / `age_group`
- `region`
- `education_organization` / `institution_name`
- `public_number`

### works

- `work_id`
- `work_title`
- `image_path` / `image`
- `preview_path` / `preview`
- `work_status`
- `accepted_at` / `reviewed_at` / `published_at`
- `contest_id`, `application_id`, `participant_id`

---

## 4) Классификация полей для публичного API

### Публично допустимые

- `work_id`
- `public_number`
- `participant_display_name` (только имя)
- `age_group`
- `region`
- `education_organization` (только название)
- `contest_title`
- `work_title`
- `preview_url`
- `image_url`
- `publication_status`

### Приватные (строго запрещены к выдаче)

- полное ФИО;
- email, телефон;
- данные родителя/куратора;
- адресные и иные контактные данные;
- внутренние ID пользователей/админов;
- комментарии модератора;
- платёжные/квитанционные данные;
- служебные статусы и технические поля workflow.

---

## 5) Статусы, пригодные для публичной галереи

Базовое правило:

- включать: `accepted`, `reviewed_accepted`, «Рисунок принят» (или их фактические аналоги);
- исключать: `pending`, `rejected`, `correction_required`, `draft`.

Минимальные условия публикации:

1. статус работы = принята;
2. заявка не отклонена;
3. файл изображения реально указан;
4. у участника есть `public_number`;
5. если есть отдельная таблица публикаций — `is_public=1` и `publication_status='published'`.

---

## 6) SQL-шаблон целевой выборки принятых работ

```sql
SELECT
    w.id AS work_id,
    p.public_number,
    p.fio,
    COALESCE(p.age_group, CAST(p.age AS CHAR)) AS age_group_raw,
    p.region,
    p.education_organization,
    c.id AS contest_id,
    c.title AS contest_title,
    w.title AS work_title,
    w.preview_path,
    w.image_path,
    w.status AS work_status,
    a.status AS application_status,
    gp.is_public,
    gp.publication_status
FROM works w
JOIN participants p ON p.id = w.participant_id
JOIN applications a ON a.id = w.application_id
JOIN contests c ON c.id = w.contest_id
LEFT JOIN gallery_publications gp ON gp.work_id = w.id
WHERE w.status IN ('accepted', 'reviewed_accepted')
  AND a.status NOT IN ('rejected', 'draft', 'correction_required', 'pending')
  AND COALESCE(w.image_path, '') <> ''
  AND COALESCE(p.public_number, '') <> ''
  AND (gp.work_id IS NULL OR (gp.is_public = 1 AND gp.publication_status = 'published'))
ORDER BY COALESCE(gp.published_at, w.reviewed_at, w.created_at) DESC
LIMIT 24 OFFSET 0;
```

---

## 7) Индексы для 10 000+ рисунков

### Обязательные

- `works(status)`
- `works(contest_id)`
- `works(participant_id)`
- `works(application_id)`
- `participants(public_number)`
- `participants(fio)`
- `participants(region)`
- `participants(education_organization)`
- `applications(contest_id)`
- `applications(status)`
- `contests(is_published)` или `contests(status)`

### Желательные

- `works(created_at)` / `works(reviewed_at)`;
- составной `works(contest_id, status, reviewed_at)` для лент;
- MySQL FULLTEXT по `participants(fio, education_organization)`, если движок/кодировка поддерживают.

---

## 8) Критерии завершения Этапа 1

Этап считается завершённым, когда в документе зафиксированы:

1. фактические имена таблиц/полей (не шаблон);
2. фактические enum/коды статусов «принят/отклонён/на проверке»;
3. подтверждённый join-путь от работы к конкурсу;
4. итоговый whitelist публичных полей;
5. blacklist приватных полей;
6. рабочий SQL `SELECT` для принятой публикации;
7. набор индексов и аргументация по производительности.

---

## 9) Где выполнять аудит

Готовые запросы для запуска по реальной БД: `docs/gallery-audit-queries.sql`.
