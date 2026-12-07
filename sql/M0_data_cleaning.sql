-- user 테이블 확인

-- [0] 테이블 전체 확인 (실무 팁: 탐색기 '미리보기' 탭을 쓰면 비용 0)

-- [0-1] 컬럼 프로파일링: 결측·고유값 개수
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT user_id)   AS uniq_user_id,
  COUNT(DISTINCT channel)   AS uniq_channel,
  COUNT(DISTINCT os)        AS uniq_os,
  COUNT(DISTINCT gender)    AS uniq_gender,
  COUNT(DISTINCT device_id) AS uniq_device_id,
  COUNTIF(gender IS NULL OR gender = '')         AS null_gender,
  COUNTIF(birth_year IS NULL OR birth_year = '') AS null_birth_year
FROM walk_reward.users;

-- [0-2] 범주형 컬럼(channel, os, gender) 값 분포
SELECT 'channel' AS col, channel AS val, COUNT(*) AS n FROM walk_reward.users GROUP BY 1, 2
UNION ALL
SELECT 'os', os, COUNT(*) FROM walk_reward.users GROUP BY 1, 2
UNION ALL
SELECT 'gender', gender, COUNT(*) FROM walk_reward.users GROUP BY 1, 2
ORDER BY col, n DESC;


/* ---------- 1. 식별자: 중복 ---------- */

-- [1-1] 전체 행 수 vs 고유 유저 수
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT user_id) AS unique_users
FROM walk_reward.users;

-- [1-2] 중복이 완전 중복인지 확인
SELECT COUNT(*) AS distinct_rows
FROM (SELECT DISTINCT * FROM walk_reward.users);


/* ---------- 2. 범주형: 채널 표기 통일 ---------- */

-- [2-1] TRIM + LOWER + REPLACE + CASE WHEN
SELECT
  CASE REPLACE(REPLACE(LOWER(TRIM(channel)), ' ', '_'), '-', '_')
    WHEN 'paidsocial'    THEN 'paid_social'
    WHEN 'rewardnetwork' THEN 'reward_network'
    WHEN 'rwd_network'   THEN 'reward_network'
    ELSE REPLACE(REPLACE(LOWER(TRIM(channel)), ' ', '_'), '-', '_')
  END AS channel_clean,
  COUNT(*) AS n
FROM (SELECT DISTINCT * FROM walk_reward.users)
GROUP BY channel_clean
ORDER BY n DESC;


/* ---------- 3. 숫자형: 출생 연도 ---------- */

-- [3-1] 범위와 결측
SELECT
  MIN(SAFE_CAST(birth_year AS INT64)) AS min_year,
  MAX(SAFE_CAST(birth_year AS INT64)) AS max_year,
  COUNTIF(birth_year IS NULL OR birth_year = '') AS null_count
FROM (SELECT DISTINCT * FROM walk_reward.users);

-- [3-2] 범위 밖 값 (만 14~100세 = 1926~2012년 기준)
SELECT SAFE_CAST(birth_year AS INT64) AS birth_year, COUNT(*) AS n
FROM (SELECT DISTINCT * FROM walk_reward.users)
WHERE SAFE_CAST(birth_year AS INT64) < 1926
   OR SAFE_CAST(birth_year AS INT64) > 2012
GROUP BY 1
ORDER BY 1;

-- [3-3] 결측 행 샘플 (주의: LIMIT만 쓰면 저장 순서대로 나와서 치우칠 수 있음)
SELECT *
FROM (SELECT DISTINCT * FROM walk_reward.users)
WHERE birth_year IS NULL OR birth_year = ''
LIMIT 20;

-- [3-4] 출생 연도 결측 여부별 성별 결측 비율
SELECT
  (birth_year IS NULL OR birth_year = '') AS birth_missing,
  COUNT(*) AS n,
  COUNTIF(gender IS NULL OR gender = '') AS gender_missing,
  ROUND(COUNTIF(gender IS NULL OR gender = '') / COUNT(*) * 100, 1) AS gender_missing_pct
FROM (SELECT DISTINCT * FROM walk_reward.users)
GROUP BY 1;

-- [3-5] 채널·OS별 출생 연도 결측 비율 (무작위 결측인지 확인)
SELECT
  CASE REPLACE(REPLACE(LOWER(TRIM(channel)), ' ', '_'), '-', '_')
    WHEN 'paidsocial'    THEN 'paid_social'
    WHEN 'rewardnetwork' THEN 'reward_network'
    WHEN 'rwd_network'   THEN 'reward_network'
    ELSE REPLACE(REPLACE(LOWER(TRIM(channel)), ' ', '_'), '-', '_')
  END AS channel_clean,
  os,
  COUNT(*) AS n,
  ROUND(COUNTIF(birth_year IS NULL OR birth_year = '') / COUNT(*) * 100, 1) AS birth_missing_pct
FROM (SELECT DISTINCT * FROM walk_reward.users)
GROUP BY 1, 2
ORDER BY 1, 2;


/* ---------- 4. 날짜형: 가입 시각 ---------- */

-- [4-1] 가입 시각 범위 (분석 기간 2026-07-06 ~ 2026-10-04 안에 있는지)
SELECT
  MIN(SAFE_CAST(signup_at AS TIMESTAMP)) AS first_signup,
  MAX(SAFE_CAST(signup_at AS TIMESTAMP)) AS last_signup,
  COUNTIF(SAFE_CAST(signup_at AS TIMESTAMP) IS NULL) AS cast_failed
FROM (SELECT DISTINCT * FROM walk_reward.users);


/* ---------- 5. 식별자: 기기 공유 ---------- */

-- [5-1] 기기 1대당 계정 수 분포
SELECT
  accounts_per_device,
  COUNT(*) AS devices,
  SUM(accounts_per_device) AS accounts
FROM (
  SELECT device_id, COUNT(*) AS accounts_per_device
  FROM (SELECT DISTINCT * FROM walk_reward.users)
  GROUP BY device_id
)
GROUP BY accounts_per_device
ORDER BY accounts_per_device;

-- [5-2] 계정 6개 이상 공유 기기의 계정 특징
WITH u AS (
  SELECT DISTINCT * FROM walk_reward.users
),
shared AS (
  SELECT device_id FROM u GROUP BY device_id HAVING COUNT(*) >= 6
)
SELECT
  LOWER(TRIM(channel)) AS channel,
  os,
  COUNT(*) AS accounts,
  MIN(signup_at) AS first_signup,
  MAX(signup_at) AS last_signup
FROM u
WHERE device_id IN (SELECT device_id FROM shared)
GROUP BY 1, 2
ORDER BY accounts DESC;

/* ---------- 6. 내부 계정 ---------- */

-- [6-1] internal 채널 계정
SELECT *
FROM (SELECT DISTINCT * FROM walk_reward.users)
WHERE LOWER(TRIM(channel)) = 'internal'
ORDER BY user_id;

-- [6-2] 테스트 계정 vs 일반 유저 활동량
SELECT
  STARTS_WITH(LOWER(TRIM(user_id)), 'test_') AS is_test,
  COUNT(DISTINCT LOWER(TRIM(user_id))) AS users,
  COUNT(*) AS events,
  ROUND(COUNT(*) / COUNT(DISTINCT LOWER(TRIM(user_id))), 1) AS events_per_user
FROM walk_reward.events
WHERE user_id IS NOT NULL AND user_id != ''
GROUP BY 1;

-- [6-3] 테이블별 테스트 계정 행 수
SELECT 'users' AS tbl, COUNTIF(STARTS_WITH(LOWER(TRIM(user_id)), 'test_')) AS test_rows FROM walk_reward.users
UNION ALL
SELECT 'events', COUNTIF(STARTS_WITH(LOWER(TRIM(user_id)), 'test_')) FROM walk_reward.events
UNION ALL
SELECT 'reward_ledger', COUNTIF(STARTS_WITH(LOWER(TRIM(user_id)), 'test_')) FROM walk_reward.reward_ledger
UNION ALL
SELECT 'experiment_assignments', COUNTIF(STARTS_WITH(LOWER(TRIM(user_id)), 'test_')) FROM walk_reward.experiment_assignments;

-- [6-4] 실험에 배정된 테스트 계정
SELECT *
FROM walk_reward.experiment_assignments
WHERE STARTS_WITH(LOWER(TRIM(user_id)), 'test_');

-- [7] 분석용 users_clean 테이블 생성
CREATE OR REPLACE TABLE walk_reward.users_clean AS
WITH u AS (
  SELECT DISTINCT * FROM walk_reward.users                          -- ① 중복 제거
),
dev AS (
  SELECT device_id, COUNT(*) AS accounts_per_device
  FROM u
  GROUP BY device_id
)
SELECT
  u.user_id,
  TIMESTAMP(u.signup_at, 'Asia/Seoul') AS signup_at,                -- ⑥ KST로 변환
  CASE REPLACE(REPLACE(LOWER(TRIM(u.channel)), ' ', '_'), '-', '_')   -- ② 채널 통일
    WHEN 'paidsocial'    THEN 'paid_social'
    WHEN 'rewardnetwork' THEN 'reward_network'
    WHEN 'rwd_network'   THEN 'reward_network'
    ELSE REPLACE(REPLACE(LOWER(TRIM(u.channel)), ' ', '_'), '-', '_')
  END AS channel,
  u.os,
  u.device_id,
  dev.accounts_per_device,
  dev.accounts_per_device >= 6 AS shared_device_suspect,             -- ⑦ 의심 표시
  CASE WHEN SAFE_CAST(u.birth_year AS INT64) BETWEEN 1926 AND 2012
       THEN SAFE_CAST(u.birth_year AS INT64) END AS birth_year,      -- ④⑤ 출생 연도 정리
  COALESCE(NULLIF(u.gender, ''), 'unknown') AS gender               -- ③ 성별 빈 값
FROM u
JOIN dev USING (device_id)
WHERE NOT STARTS_WITH(LOWER(TRIM(u.user_id)), 'test_');             -- ⑧ 테스트 계정 제외

-- [7-1] users_clean 확인
SELECT
  COUNT(*) AS n_users,                                -- 22,117이면 정상 (22,147 - 테스트 30)
  COUNT(DISTINCT channel) AS n_channel,               -- 5가 아니라 4가 정상 (internal 제외됨)
  COUNTIF(shared_device_suspect) AS suspect_accounts, -- 1,384
  COUNTIF(birth_year IS NULL) AS null_birth_year,     -- 792 (결측 661 + 이상값 131)
  COUNTIF(gender = 'unknown') AS unknown_gender
FROM walk_reward.users_clean;



-- events 테이블

-- [E-0] 테이블 전체 확인 (실무 팁: 탐색기 '미리보기' 탭을 쓰면 비용 0)

-- [E-1] user_id가 비어 있는 이벤트의 종류
-- [E-0]단계에서 user_id가 비어 있는 케이스는 app_open 이벤트가 많았어서 확인.
SELECT
  event_name,
  COUNT(*) AS n
FROM walk_reward.events
WHERE user_id IS NULL OR user_id = ''
GROUP BY event_name
ORDER BY n DESC;

-- [E-2] events 프로파일링
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT event_id)    AS uniq_event_id,
  COUNT(DISTINCT user_id)     AS uniq_user_id_raw,
  COUNT(DISTINCT LOWER(TRIM(user_id))) AS uniq_user_id_clean,
  COUNT(DISTINCT event_name)  AS uniq_event_name,
  COUNT(DISTINCT app_version) AS uniq_app_version,
  COUNT(DISTINCT os)          AS uniq_os,
  MIN(event_ts) AS min_ts,
  MAX(event_ts) AS max_ts
FROM walk_reward.events;

-- [E-3] event_id 중복이 완전 중복인지 확인
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT event_id) AS uniq_event_id,
  (SELECT COUNT(*) FROM (SELECT DISTINCT * FROM walk_reward.events)) AS distinct_rows
FROM walk_reward.events;

-- [E-4] event_id만 다르고 나머지가 같은 중복(재전송 의심)
SELECT
  COUNT(*) AS rows_after_exact_dedup,
  COUNT(DISTINCT FORMAT('%s|%s|%s|%s', LOWER(TRIM(user_id)), event_name, event_ts, properties)) AS uniq_content
FROM (SELECT DISTINCT * FROM walk_reward.events)
WHERE user_id IS NOT NULL;

-- [E-5] 이벤트 종류별 재전송 중복 건수와 비율
WITH dedup AS (
  SELECT DISTINCT * FROM walk_reward.events WHERE user_id IS NOT NULL
)
SELECT
  event_name,
  COUNT(*) AS rows_n,
  COUNT(*) - COUNT(DISTINCT FORMAT('%s|%s|%s', LOWER(TRIM(user_id)), event_ts, properties)) AS retry_dups,
  ROUND((COUNT(*) - COUNT(DISTINCT FORMAT('%s|%s|%s', LOWER(TRIM(user_id)), event_ts, properties))) / COUNT(*) * 100, 2) AS retry_pct
FROM dedup
GROUP BY event_name
ORDER BY retry_pct DESC;

-- [E-6] user_id 표기 유형별 건수
SELECT
  CASE
    WHEN user_id IS NULL OR user_id = '' THEN '비어 있음'
    WHEN user_id != TRIM(user_id) THEN '앞뒤 공백'
    WHEN user_id != LOWER(user_id) THEN '대문자 포함'
    ELSE '정상'
  END AS id_type,
  COUNT(*) AS n
FROM walk_reward.events
GROUP BY 1
ORDER BY n DESC;

-- [E-6-2] 공백과 대문자를 따로 세기
SELECT
  COUNTIF(user_id != TRIM(user_id)) AS has_space,
  COUNTIF(user_id != LOWER(user_id)) AS has_upper,
  COUNTIF(user_id != TRIM(user_id) AND user_id != LOWER(user_id)) AS both,
  COUNTIF(STARTS_WITH(user_id, ' ')) AS leading_space,
  COUNTIF(ENDS_WITH(user_id, ' ')) AS trailing_space
FROM walk_reward.events
WHERE user_id IS NOT NULL;


-- [E-7] 이상한 표기 예시 보기
SELECT DISTINCT CONCAT('[', user_id, ']') AS user_id_shown
FROM walk_reward.events
WHERE user_id != LOWER(TRIM(user_id))
LIMIT 10;

-- [E-7-2] 대문자 예시 보기
SELECT DISTINCT CONCAT('[', user_id, ']') AS user_id_shown
FROM walk_reward.events
WHERE user_id != LOWER(user_id)
LIMIT 10;

-- [E-8] events에만 있고 users에 없는 유저
WITH ev_users AS (
  SELECT DISTINCT LOWER(TRIM(user_id)) AS user_id
  FROM walk_reward.events
  WHERE user_id IS NOT NULL AND user_id != ''
)
SELECT
  COUNT(*) AS ev_users,
  COUNTIF(user_id NOT IN (SELECT LOWER(TRIM(user_id)) FROM walk_reward.users)) AS not_in_users_raw,
  COUNTIF(user_id NOT IN (SELECT user_id FROM walk_reward.users_clean)) AS not_in_users_clean
FROM ev_users;

-- [E-9] 앱 버전 표기 × OS별 건수
SELECT
  app_version,
  os,
  COUNT(*) AS n
FROM walk_reward.events
GROUP BY 1, 2
ORDER BY 1, 2;

-- [E-10] 앱 버전 표기 통일
SELECT
  CASE
    WHEN ARRAY_LENGTH(SPLIT(REGEXP_REPLACE(app_version, r'^v', ''), '.')) = 2
      THEN CONCAT(REGEXP_REPLACE(app_version, r'^v', ''), '.0')
    ELSE REGEXP_REPLACE(app_version, r'^v', '')
  END AS app_version_clean,
  os,
  COUNT(*) AS n
FROM walk_reward.events
GROUP BY 1, 2
ORDER BY 1, 2;


-- [E-11] 버전별 '가입 전 이벤트' 비율
WITH ev AS (
  SELECT
    LOWER(TRIM(user_id)) AS user_id,
    CASE
      WHEN ARRAY_LENGTH(SPLIT(REGEXP_REPLACE(app_version, r'^v', ''), '.')) = 2
        THEN CONCAT(REGEXP_REPLACE(app_version, r'^v', ''), '.0')
      ELSE REGEXP_REPLACE(app_version, r'^v', '')
    END AS app_version,
    TIMESTAMP(event_ts, 'Asia/Seoul') AS event_ts   -- README대로 KST라고 가정
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE user_id IS NOT NULL
)
SELECT
  ev.app_version,
  COUNT(*) AS events,
  COUNTIF(ev.event_ts < u.signup_at) AS before_signup,
  ROUND(COUNTIF(ev.event_ts < u.signup_at) / COUNT(*) * 100, 2) AS before_signup_pct
FROM ev
JOIN walk_reward.users_clean u USING (user_id)
GROUP BY 1
ORDER BY 1;

-- [E-12] 2.1.0 '가입 전 이벤트'가 가입보다 몇 시간 먼저 찍혔나
WITH ev AS (
  SELECT
    LOWER(TRIM(user_id)) AS user_id,
    TIMESTAMP(event_ts, 'Asia/Seoul') AS event_ts
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE user_id IS NOT NULL
    AND REGEXP_REPLACE(app_version, r'^v', '') IN ('2.1.0', '2.1')
)
SELECT
  TIMESTAMP_DIFF(u.signup_at, ev.event_ts, HOUR) AS hours_before_signup,
  COUNT(*) AS n
FROM ev
JOIN walk_reward.users_clean u USING (user_id)
WHERE ev.event_ts < u.signup_at
GROUP BY 1
ORDER BY 1;

-- [E-13] 시간대 보정 후 '가입 전 이벤트' 비율 재확인
WITH ev AS (
  SELECT
    LOWER(TRIM(user_id)) AS user_id,
    CASE
      WHEN ARRAY_LENGTH(SPLIT(REGEXP_REPLACE(app_version, r'^v', ''), '.')) = 2
        THEN CONCAT(REGEXP_REPLACE(app_version, r'^v', ''), '.0')
      ELSE REGEXP_REPLACE(app_version, r'^v', '')
    END AS app_version,
    event_ts AS event_ts_raw
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE user_id IS NOT NULL
),
ev_fixed AS (
  SELECT
    user_id,
    app_version,
    CASE WHEN app_version = '2.1.0'
      THEN TIMESTAMP(event_ts_raw, 'UTC')          -- 2.1.0: UTC로 기록됨
      ELSE TIMESTAMP(event_ts_raw, 'Asia/Seoul')   -- 2.2.0~: KST로 기록됨
    END AS event_ts
  FROM ev
)
SELECT
  app_version,
  COUNT(*) AS events,
  COUNTIF(event_ts < u.signup_at) AS before_signup,
  ROUND(COUNTIF(event_ts < u.signup_at) / COUNT(*) * 100, 2) AS before_signup_pct
FROM ev_fixed
JOIN walk_reward.users_clean u USING (user_id)
GROUP BY 1
ORDER BY 1;

-- [E-14] step_sync의 걸음 수 분포 확인
SELECT
  MIN(SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64)) AS min_steps,
  MAX(SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64)) AS max_steps,
  APPROX_QUANTILES(SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64), 100)[OFFSET(50)] AS median_steps,
  APPROX_QUANTILES(SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64), 100)[OFFSET(99)] AS p99_steps,
  COUNTIF(SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64) < 0) AS negative_cnt
FROM (SELECT DISTINCT * FROM walk_reward.events)
WHERE event_name = 'step_sync';

-- [E-15] 걸음 수 큰 값 분포
SELECT
  CASE
    WHEN steps < 0 THEN 'a. 음수'
    WHEN steps <= 20000 THEN 'b. 0~2만'
    WHEN steps <= 50000 THEN 'c. 2만~5만'
    WHEN steps <= 100000 THEN 'd. 5만~10만'
    ELSE 'e. 10만 초과'
  END AS range_bucket,
  COUNT(*) AS n,
  MIN(steps) AS min_v,
  MAX(steps) AS max_v,
  COUNT(DISTINCT steps) AS distinct_values
FROM (
  SELECT SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64) AS steps
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE event_name = 'step_sync'
)
GROUP BY 1
ORDER BY 1;

-- [E-16] 10만 초과 값은 어떤 숫자들인가
SELECT
  SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64) AS steps,
  COUNT(*) AS n
FROM (SELECT DISTINCT * FROM walk_reward.events)
WHERE event_name = 'step_sync'
  AND SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64) > 100000
GROUP BY 1
ORDER BY n DESC;

-- [E-17] 테스트 계정 제외 후 2만 이상 걸음 수 분포
SELECT
  CASE
    WHEN steps <= 50000 THEN 'c. 2만~5만'
    WHEN steps <= 100000 THEN 'd. 5만~10만'
  END AS range_bucket,
  COUNT(*) AS n,
  COUNT(DISTINCT e.user_id) AS users,
  MAX(steps) AS max_v
FROM (
  SELECT
    LOWER(TRIM(user_id)) AS user_id,
    SAFE_CAST(JSON_VALUE(properties, '$.daily_steps') AS INT64) AS steps
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE event_name = 'step_sync'
) e
JOIN walk_reward.users_clean u USING (user_id)
WHERE steps > 20000 AND steps <= 100000
GROUP BY 1
ORDER BY 1;

-- [E-18] 리워드 유형별 금액 분포
SELECT
  JSON_VALUE(properties, '$.reward_type') AS reward_type,
  COUNT(*) AS n,
  MIN(SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64)) AS min_amt,
  MAX(SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64)) AS max_amt,
  SUM(SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64)) AS total_amt
FROM (SELECT DISTINCT * FROM walk_reward.events)
WHERE event_name = 'reward_claim'
GROUP BY 1
ORDER BY 1;

-- [E-19] 하루 걷기 리워드 합계가 100을 넘는 유저·날짜
WITH claims AS (
  SELECT DISTINCT
    LOWER(TRIM(user_id)) AS user_id,
    CASE WHEN REGEXP_REPLACE(app_version, r'^v', '') IN ('2.1.0', '2.1')
      THEN TIMESTAMP(event_ts, 'UTC')
      ELSE TIMESTAMP(event_ts, 'Asia/Seoul')
    END AS event_ts,
    JSON_VALUE(properties, '$.claim_id') AS claim_id,
    SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64) AS amount
  FROM walk_reward.events
  WHERE event_name = 'reward_claim'
    AND JSON_VALUE(properties, '$.reward_type') = 'walk'
)
SELECT
  STARTS_WITH(user_id, 'test_') AS is_test,
  COUNT(*) AS user_days_over_100,
  MAX(daily_amt) AS max_daily_amt
FROM (
  SELECT user_id, DATE(event_ts, 'Asia/Seoul') AS dt, SUM(amount) AS daily_amt
  FROM claims
  GROUP BY 1, 2
)
WHERE daily_amt > 100
GROUP BY 1;

-- [E-20] 이벤트 시각(폰) vs 원장 시각(서버) 차이 분포
WITH claims AS (
  SELECT DISTINCT
    LOWER(TRIM(user_id)) AS user_id,
    CASE WHEN REGEXP_REPLACE(app_version, r'^v', '') IN ('2.1.0', '2.1')
      THEN TIMESTAMP(event_ts, 'UTC')
      ELSE TIMESTAMP(event_ts, 'Asia/Seoul')
    END AS event_ts,
    JSON_VALUE(properties, '$.claim_id') AS claim_id
  FROM walk_reward.events
  WHERE event_name = 'reward_claim'
)
SELECT
  CASE
    WHEN ABS(diff_min) <= 1 THEN 'a. 1분 이내'
    WHEN ABS(diff_min) <= 60 THEN 'b. 1시간 이내'
    WHEN ABS(diff_min) <= 60 * 24 THEN 'c. 하루 이내'
    ELSE 'd. 하루 초과'
  END AS gap,
  COUNT(*) AS n,
  ROUND(AVG(diff_min) / 60, 1) AS avg_diff_hours
FROM (
  SELECT TIMESTAMP_DIFF(l.claimed_at_ts, c.event_ts, MINUTE) AS diff_min
  FROM claims c
  JOIN (
    SELECT ledger_id, TIMESTAMP(claimed_at) AS claimed_at_ts
    FROM walk_reward.reward_ledger
  ) l ON l.ledger_id = c.claim_id
)
GROUP BY 1
ORDER BY 1;

-- [E-21] 이벤트 로그 vs 원장 리워드 합계 비교
WITH ev_raw AS (   -- 완전 중복만 제거
  SELECT SUM(SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64)) AS amt
  FROM (SELECT DISTINCT * FROM walk_reward.events)
  WHERE event_name = 'reward_claim'
),
ev_dedup AS (      -- 재전송 중복까지 제거(claim_id 기준)
  SELECT SUM(amount) AS amt
  FROM (
    SELECT DISTINCT
      JSON_VALUE(properties, '$.claim_id') AS claim_id,
      SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64) AS amount
    FROM walk_reward.events
    WHERE event_name = 'reward_claim'
  )
)
SELECT 'events (완전 중복만 제거)' AS source, (SELECT amt FROM ev_raw) AS amount
UNION ALL
SELECT 'events (재전송까지 제거)', (SELECT amt FROM ev_dedup)
UNION ALL
SELECT CONCAT('ledger: ', reward_type, ' / ', status), SUM(amount)
FROM walk_reward.reward_ledger
GROUP BY reward_type, status
ORDER BY source;

-- [E-22] 원장에 없는 claim 확인
WITH claims AS (
  SELECT DISTINCT
    JSON_VALUE(properties, '$.claim_id') AS claim_id,
    SAFE_CAST(JSON_VALUE(properties, '$.amount') AS INT64) AS amount
  FROM walk_reward.events
  WHERE event_name = 'reward_claim'
)
SELECT
  COUNT(*) AS total_claims,
  COUNTIF(l.ledger_id IS NULL) AS missing_in_ledger,
  ROUND(COUNTIF(l.ledger_id IS NULL) / COUNT(*) * 100, 2) AS missing_pct,
  SUM(IF(l.ledger_id IS NULL, c.amount, 0)) AS missing_amount
FROM claims c
LEFT JOIN walk_reward.reward_ledger l ON l.ledger_id = c.claim_id;

-- [E-23] 분석용 events_clean 테이블 생성
CREATE OR REPLACE TABLE walk_reward.events_clean AS
WITH base AS (
  SELECT
    event_id,
    LOWER(TRIM(user_id)) AS user_id,                                     -- ④ user_id 표기 정리
    event_name,
    event_ts AS event_ts_raw,
    CASE                                                                 -- ⑤ 앱 버전 통일
      WHEN ARRAY_LENGTH(SPLIT(REGEXP_REPLACE(app_version, r'^v', ''), '.')) = 2
        THEN CONCAT(REGEXP_REPLACE(app_version, r'^v', ''), '.0')
      ELSE REGEXP_REPLACE(app_version, r'^v', '')
    END AS app_version,
    os,
    properties
  FROM walk_reward.events
  WHERE user_id IS NOT NULL AND user_id != ''                            -- ① 비로그인 이벤트 제외
),
dedup AS (                                                               -- ②③ 완전 중복 + 재전송 중복 제거
  SELECT *
  FROM base
  WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (
    PARTITION BY user_id, event_name, event_ts_raw, properties
    ORDER BY event_id
  ) = 1
),
fixed AS (                                                               -- ⑥ 버전별 시간대 보정
  SELECT
    *,
    CASE WHEN app_version = '2.1.0'
      THEN TIMESTAMP(event_ts_raw, 'UTC')
      ELSE TIMESTAMP(event_ts_raw, 'Asia/Seoul')
    END AS event_ts
  FROM dedup
)
SELECT
  f.event_id,
  f.user_id,
  f.event_name,
  f.event_ts,
  DATE(f.event_ts, 'Asia/Seoul') AS event_date,                          -- 한국 날짜(일별 집계용)
  f.app_version,
  f.os,
  f.properties,
  CASE WHEN f.event_name = 'step_sync'                                   -- ⑧ 걸음 센서 오류 코드 제외
        AND SAFE_CAST(JSON_VALUE(f.properties, '$.daily_steps') AS INT64) BETWEEN 0 AND 100000
       THEN SAFE_CAST(JSON_VALUE(f.properties, '$.daily_steps') AS INT64)
  END AS daily_steps,
  JSON_VALUE(f.properties, '$.claim_id')    AS claim_id,
  JSON_VALUE(f.properties, '$.reward_type') AS reward_type,
  SAFE_CAST(JSON_VALUE(f.properties, '$.amount') AS INT64) AS amount
FROM fixed f
JOIN walk_reward.users_clean u USING (user_id)                           -- 테스트 계정 자동 제외
WHERE f.event_ts >= u.signup_at;                                         -- ⑦ 가입 전 이벤트(시계 오류) 제외

-- [E-24] events_clean 확인
SELECT
  COUNT(*) AS n_events,                    -- 2,885,774
  COUNT(DISTINCT user_id) AS n_users,      -- 22,117 (users_clean과 같아야 함)
  MIN(event_date) AS first_date,           -- 2026-07-06
  MAX(event_date) AS last_date,            -- 2026-10-04
  COUNTIF(event_name = 'step_sync' AND daily_steps IS NULL) AS step_errors   -- 걸음 오류 코드 수
FROM walk_reward.events_clean;


-- reward_ledger 테이블
-- [L-1] reward_ledger 프로파일링
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT ledger_id) AS uniq_ledger_id,
  COUNT(DISTINCT user_id) AS uniq_user_raw,
  COUNT(DISTINCT LOWER(TRIM(user_id))) AS uniq_user_clean,
  COUNT(DISTINCT reward_type) AS uniq_reward_type,
  COUNT(DISTINCT status) AS uniq_status,
  MIN(amount) AS min_amount,
  MAX(amount) AS max_amount,
  COUNTIF(amount IS NULL) AS null_amount,
  MIN(claimed_at) AS min_claimed_at,
  MAX(claimed_at) AS max_claimed_at,
  COUNTIF(SAFE_CAST(claimed_at AS TIMESTAMP) IS NULL) AS ts_cast_failed
FROM walk_reward.reward_ledger;

-- [L-2] 리워드 수령 여부 × 걸음 권한 허용 여부
WITH perm AS (
  SELECT user_id, LOGICAL_OR(JSON_VALUE(properties, '$.granted') = 'true') AS granted
  FROM walk_reward.events_clean
  WHERE event_name = 'health_permission'
  GROUP BY user_id
),
rewarded AS (
  SELECT DISTINCT user_id FROM walk_reward.reward_ledger
)
SELECT
  COALESCE(CAST(p.granted AS STRING), '응답 없음') AS permission,
  COUNT(*) AS users,
  COUNTIF(r.user_id IS NOT NULL) AS got_reward,
  ROUND(COUNTIF(r.user_id IS NOT NULL) / COUNT(*) * 100, 1) AS got_reward_pct
FROM walk_reward.users_clean u
LEFT JOIN perm p USING (user_id)
LEFT JOIN rewarded r USING (user_id)
GROUP BY 1
ORDER BY 1;

-- [L-3] '권한 응답 없음' 유저: 온보딩 어디서 멈췄나 + 리워드 받은 179명의 정체
WITH perm AS (
  SELECT DISTINCT user_id FROM walk_reward.events_clean WHERE event_name = 'health_permission'
),
max_step AS (
  SELECT user_id, MAX(SAFE_CAST(JSON_VALUE(properties, '$.step') AS INT64)) AS max_step
  FROM walk_reward.events_clean
  WHERE event_name = 'onboarding_step'
  GROUP BY user_id
),
rewarded AS (
  SELECT user_id, SUM(amount) AS reward_amt, COUNT(*) AS reward_cnt
  FROM walk_reward.reward_ledger
  GROUP BY user_id
)
SELECT
  r.user_id IS NOT NULL AS got_reward,
  m.max_step,
  COUNT(*) AS users,
  COUNTIF(u.shared_device_suspect) AS shared_device_suspect,
  STRING_AGG(DISTINCT u.channel) AS channels,
  ROUND(AVG(r.reward_amt)) AS avg_reward_amt
FROM walk_reward.users_clean u
LEFT JOIN max_step m USING (user_id)
LEFT JOIN rewarded r USING (user_id)
WHERE u.user_id NOT IN (SELECT user_id FROM perm)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [L-4] 분석용 ledger_clean 테이블 생성
CREATE OR REPLACE TABLE walk_reward.ledger_clean AS
SELECT
  l.ledger_id,
  l.user_id,
  l.reward_type,
  l.amount,
  TIMESTAMP(l.claimed_at) AS claimed_at,                  -- UTC 그대로 변환('Z' 포함)
  DATE(TIMESTAMP(l.claimed_at), 'Asia/Seoul') AS claimed_date,  -- 한국 날짜(일별 비용 집계용)
  l.status
FROM walk_reward.reward_ledger l
JOIN walk_reward.users_clean u USING (user_id);           -- 테스트 계정 자동 제외

-- [L-5] ledger_clean 확인
SELECT
  COUNT(*) AS n_rows,
  COUNT(DISTINCT user_id) AS n_users,
  SUM(IF(status = 'paid', amount, 0)) AS paid_amount,
  SUM(IF(status = 'reversed', amount, 0)) AS reversed_amount,
  MIN(claimed_date) AS first_date,
  MAX(claimed_date) AS last_date
FROM walk_reward.ledger_clean;


-- ad_network_daily 테이블
-- [A-1] ad_network_daily 프로파일링
SELECT
  COUNT(*) AS total_rows,
  (SELECT COUNT(*) FROM (SELECT DISTINCT * FROM walk_reward.ad_network_daily)) AS distinct_rows,
  COUNT(DISTINCT report_date) AS n_dates,
  MIN(report_date) AS min_date,
  MAX(report_date) AS max_date,
  COUNT(DISTINCT placement) AS n_placement,
  COUNT(DISTINCT network) AS n_network,
  STRING_AGG(DISTINCT currency) AS currencies,
  COUNTIF(filled > ad_requests OR impressions > filled OR clicks > impressions OR ivt_impressions > impressions) AS logic_errors,
  COUNTIF(revenue < 0 OR ad_requests < 0) AS negative_values
FROM walk_reward.ad_network_daily;

-- [A-2] 네트워크별 통화
SELECT network, currency, COUNT(*) AS n, ROUND(AVG(revenue), 2) AS avg_revenue
FROM (SELECT DISTINCT * FROM walk_reward.ad_network_daily)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [A-3] 날짜별 리포트 줄 수 (평소와 다른 날 찾기)
SELECT report_date, COUNT(*) AS n_rows, STRING_AGG(CONCAT(placement, '/', network) ORDER BY placement, network) AS combos
FROM (SELECT DISTINCT * FROM walk_reward.ad_network_daily)
GROUP BY report_date
HAVING COUNT(*) != (
  SELECT APPROX_TOP_COUNT(cnt, 1)[OFFSET(0)].value
  FROM (SELECT report_date, COUNT(*) AS cnt FROM (SELECT DISTINCT * FROM walk_reward.ad_network_daily) GROUP BY 1)
)
ORDER BY report_date;

-- [A-4] 분석용 ad_clean 테이블 생성
CREATE OR REPLACE TABLE walk_reward.ad_clean AS
SELECT
  report_date,
  placement,
  network,
  waterfall_position,
  ad_requests,
  filled,
  impressions,
  clicks,
  ivt_impressions,
  CASE WHEN currency = 'USD' THEN revenue * 1380 ELSE revenue END AS revenue_krw   -- ② 원화 환산
FROM (SELECT DISTINCT * FROM walk_reward.ad_network_daily);                       -- ① 중복 제거

-- [A-5] ad_clean 확인
SELECT
  COUNT(*) AS n_rows,                        -- 633
  ROUND(SUM(revenue_krw)) AS total_revenue_krw,
  COUNT(DISTINCT report_date) AS n_dates     -- 91
FROM walk_reward.ad_clean;


-- experiment_assignments 테이블
-- [X-1] experiment_assignments 프로파일링
SELECT
  COUNT(*) AS total_rows,
  COUNT(DISTINCT user_id) AS uniq_users,
  STRING_AGG(DISTINCT experiment_id) AS experiments,
  STRING_AGG(DISTINCT variant) AS variants,
  MIN(assigned_at) AS min_assigned,
  MAX(assigned_at) AS max_assigned,
  COUNTIF(variant = 'control') AS control_rows,
  COUNTIF(variant = 'treatment') AS treatment_rows
FROM walk_reward.experiment_assignments;

-- [X-2] 한 유저가 여러 번 배정된 경우
SELECT
  n_assign,
  n_variants,
  COUNT(*) AS users
FROM (
  SELECT user_id, COUNT(*) AS n_assign, COUNT(DISTINCT variant) AS n_variants
  FROM walk_reward.experiment_assignments
  GROUP BY user_id
)
GROUP BY 1, 2
ORDER BY 1, 2;

-- [X-3] 9/21 이후 배정된 유저: 가입일과 다른 배정 기록 비교 (수정)
WITH all_asg AS (
  SELECT
    user_id,
    STRING_AGG(CONCAT(variant, ' @ ', assigned_at), ' | ' ORDER BY assigned_at) AS all_assignments
  FROM walk_reward.experiment_assignments
  GROUP BY user_id
)
SELECT
  a.user_id,
  a.variant,
  a.assigned_at,
  u.signup_at,
  g.all_assignments
FROM walk_reward.experiment_assignments a
LEFT JOIN (SELECT DISTINCT user_id, signup_at FROM walk_reward.users) u USING (user_id)
LEFT JOIN all_asg g USING (user_id)
WHERE a.assigned_at > '2026-09-21'
ORDER BY a.assigned_at;

-- [X-4] 실험 대상 조건 전체 검증 (첫 배정 기준)
WITH first_asg AS (
  SELECT user_id, variant, assigned_at
  FROM walk_reward.experiment_assignments
  WHERE TRUE
  QUALIFY ROW_NUMBER() OVER (PARTITION BY user_id ORDER BY assigned_at) = 1
)
SELECT
  COUNT(*) AS users,
  COUNTIF(STARTS_WITH(f.user_id, 'test_')) AS test_accounts,
  COUNTIF(u.signup_at IS NULL) AS not_in_users,
  COUNTIF(DATE(u.signup_at) < '2026-09-07' OR DATE(u.signup_at) > '2026-09-20') AS signup_out_of_window,
  COUNTIF(f.assigned_at != u.signup_at) AS assigned_not_at_signup
FROM first_asg f
LEFT JOIN (SELECT DISTINCT user_id, signup_at FROM walk_reward.users) u USING (user_id);

-- [X-5] 분석용 experiment_clean 테이블 생성
CREATE OR REPLACE TABLE walk_reward.experiment_clean AS
SELECT
  a.user_id,
  a.experiment_id,
  a.variant,
  TIMESTAMP(a.assigned_at, 'Asia/Seoul') AS assigned_at          -- KST로 변환
FROM walk_reward.experiment_assignments a
JOIN walk_reward.users_clean u USING (user_id)                   -- ③ 테스트 계정 제외
WHERE a.user_id NOT IN (                                         -- ① 양쪽 그룹 배정 유저 제외
  SELECT user_id
  FROM walk_reward.experiment_assignments
  GROUP BY user_id
  HAVING COUNT(DISTINCT variant) > 1
);

-- [X-6] experiment_clean 확인
SELECT
  variant,
  COUNT(*) AS users,
  COUNT(DISTINCT user_id) AS uniq_users
FROM walk_reward.experiment_clean
GROUP BY variant;