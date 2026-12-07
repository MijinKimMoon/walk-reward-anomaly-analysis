-- [M2-1] 가입 → 습관화 퍼널 (OS별, 8/10 이전 가입자)
WITH u AS (
  SELECT user_id, os, signup_at
  FROM walk_reward.users_clean
  WHERE DATE(signup_at, 'Asia/Seoul') < '2026-08-10'
),
f AS (
  SELECT
    u.user_id, u.os,
    LOGICAL_OR(e.event_name = 'onboarding_step' AND JSON_VALUE(e.properties, '$.step') = '4') AS s1_onboarding_done,
    LOGICAL_OR(e.event_name = 'health_permission' AND JSON_VALUE(e.properties, '$.granted') = 'true') AS s2_permission,
    LOGICAL_OR(e.event_name = 'step_sync' AND e.event_ts < TIMESTAMP_ADD(u.signup_at, INTERVAL 1 DAY)) AS s3_first_sync_d1,
    LOGICAL_OR(e.event_name = 'reward_claim' AND e.event_ts < TIMESTAMP_ADD(u.signup_at, INTERVAL 1 DAY)) AS s4_first_claim_d1,
    LOGICAL_OR(e.event_name IN ('app_open', 'step_sync')
               AND DATE(e.event_ts, 'Asia/Seoul') = DATE_ADD(DATE(u.signup_at, 'Asia/Seoul'), INTERVAL 7 DAY)) AS s5_d7_active
  FROM u
  LEFT JOIN walk_reward.events_clean e USING (user_id)
  GROUP BY 1, 2
)
SELECT
  os,
  COUNT(*) AS signups,
  ROUND(AVG(CAST(s1_onboarding_done AS INT64)) * 100, 1) AS onboarding_done_pct,
  ROUND(AVG(CAST(s2_permission AS INT64)) * 100, 1) AS permission_pct,
  ROUND(AVG(CAST(s3_first_sync_d1 AS INT64)) * 100, 1) AS first_sync_d1_pct,
  ROUND(AVG(CAST(s4_first_claim_d1 AS INT64)) * 100, 1) AS first_claim_d1_pct,
  ROUND(AVG(CAST(s5_d7_active AS INT64)) * 100, 1) AS d7_active_pct
FROM f
GROUP BY os
ORDER BY os;

-- iOS의 걸음 권한 허용률이 Android보다 26%p 낮고(53.7% vs 79.9%), 이 차이가 D7 리텐션 격차(25.7% vs 36.0%)의 주원인이다. 권한 허용 이후 단계는 두 OS 모두 손실이 거의 없다.

-- [M2-2] 주차별 가입 코호트 리텐션: 전체 vs reward_network 제외
WITH u AS (
  SELECT user_id, channel, DATE(signup_at, 'Asia/Seoul') AS sdate
  FROM walk_reward.users_clean
),
act AS (
  SELECT DISTINCT user_id, event_date
  FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
r AS (
  SELECT
    u.user_id, u.channel, u.sdate,
    EXISTS(SELECT 1 FROM act a WHERE a.user_id = u.user_id AND a.event_date = DATE_ADD(u.sdate, INTERVAL 7 DAY)) AS d7,
    EXISTS(SELECT 1 FROM act a WHERE a.user_id = u.user_id AND a.event_date = DATE_ADD(u.sdate, INTERVAL 30 DAY)) AS d30
  FROM u
)
SELECT
  DATE_TRUNC(sdate, WEEK(MONDAY)) AS cohort_wk,
  COUNT(*) AS users_all,
  ROUND(AVG(CAST(d7 AS INT64)) * 100, 1) AS d7_all,
  IF(MAX(sdate) <= '2026-09-04', ROUND(AVG(CAST(d30 AS INT64)) * 100, 1), NULL) AS d30_all,
  COUNTIF(channel != 'reward_network') AS users_excl_rn,
  ROUND(AVG(IF(channel != 'reward_network', CAST(d7 AS INT64), NULL)) * 100, 1) AS d7_excl_rn,
  IF(MAX(sdate) <= '2026-09-04', ROUND(AVG(IF(channel != 'reward_network', CAST(d30 AS INT64), NULL)) * 100, 1), NULL) AS d30_excl_rn
FROM r
GROUP BY 1
ORDER BY 1;

-- [M2-3] 일별 리텐션 곡선: 8월 reward_network vs 8월 일반 유저 vs 7월 reward_network
WITH u AS (
  SELECT
    user_id,
    DATE(signup_at, 'Asia/Seoul') AS sdate,
    CASE
      WHEN channel = 'reward_network' AND DATE(signup_at, 'Asia/Seoul') BETWEEN '2026-08-10' AND '2026-08-30' THEN 'A. 8월 reward_network'
      WHEN channel != 'reward_network' AND DATE(signup_at, 'Asia/Seoul') BETWEEN '2026-08-10' AND '2026-08-30' THEN 'B. 8월 일반 유저'
      WHEN channel = 'reward_network' AND DATE(signup_at, 'Asia/Seoul') BETWEEN '2026-07-06' AND '2026-08-02' THEN 'C. 7월 reward_network'
    END AS grp
  FROM walk_reward.users_clean
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
)
SELECT
  u.grp,
  DATE_DIFF(a.event_date, u.sdate, DAY) AS day_n,
  ROUND(COUNT(DISTINCT a.user_id) / ANY_VALUE(g.n) * 100, 1) AS retention_pct
FROM u
JOIN act a USING (user_id)
JOIN (SELECT grp, COUNT(*) AS n FROM u WHERE grp IS NOT NULL GROUP BY grp) g USING (grp)
WHERE u.grp IS NOT NULL
  AND DATE_DIFF(a.event_date, u.sdate, DAY) BETWEEN 0 AND 30
GROUP BY 1, 2
ORDER BY 1, 2;

-- 전체 기준 8월 코호트의 D7은 +17%p, D30은 −5%p로 상반되게 움직였다. 하지만 reward_network를 제외하면 두 지표 모두 변화가 없다. 8월 reward_network 유저는 일주일간 77~84%가 매일 접속하다 8~20일 사이 직선적으로 이탈해 D7은 부풀리고 D30은 깎았다. 같은 채널의 7월 유저와 곡선 모양 자체가 달라, 비정상 계정 유입이 의심된다.

-- [M2-4] 연령대·성별 리텐션과 걸음 수 (reward_network 제외, 9/4까지 가입) - 수정
WITH u AS (
  SELECT
    user_id, gender, DATE(signup_at, 'Asia/Seoul') AS sdate,
    LEAST(GREATEST(DIV(2026 - birth_year, 10) * 10, 20), 70) AS age_group
  FROM walk_reward.users_clean
  WHERE channel != 'reward_network'
    AND DATE(signup_at, 'Asia/Seoul') <= '2026-09-04'
    AND birth_year IS NOT NULL
    AND gender != 'unknown'
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
-- ① 유저별 D7, D30 활동 여부
ret AS (
  SELECT
    u.user_id,
    LOGICAL_OR(a.event_date = DATE_ADD(u.sdate, INTERVAL 7 DAY))  AS d7,
    LOGICAL_OR(a.event_date = DATE_ADD(u.sdate, INTERVAL 30 DAY)) AS d30
  FROM u
  LEFT JOIN act a USING (user_id)
  GROUP BY u.user_id
),
-- ② 연령·성별 그룹별 일 걸음 수 중앙값
steps AS (
  SELECT
    u.age_group, u.gender,
    APPROX_QUANTILES(s.steps, 2)[OFFSET(1)] AS median_daily_steps
  FROM (
    SELECT user_id, event_date, MAX(daily_steps) AS steps
    FROM walk_reward.events_clean
    WHERE event_name = 'step_sync' AND daily_steps IS NOT NULL
    GROUP BY 1, 2
  ) s
  JOIN u USING (user_id)
  GROUP BY 1, 2
)
SELECT
  u.age_group,
  u.gender,
  COUNT(*) AS users,
  ROUND(AVG(CAST(IFNULL(r.d7, FALSE) AS INT64)) * 100, 1)  AS d7_pct,
  ROUND(AVG(CAST(IFNULL(r.d30, FALSE) AS INT64)) * 100, 1) AS d30_pct,
  ANY_VALUE(st.median_daily_steps) AS median_daily_steps
FROM u
LEFT JOIN ret r USING (user_id)
LEFT JOIN steps st USING (age_group, gender)
GROUP BY 1, 2
ORDER BY 1, 2;


--결론
-- 퍼널: iOS 걸음 권한 허용률이 Android보다 26%p 낮고(53.7% vs 79.9%), 이게 D7 격차(25.7% vs 36.0%)의 주원인이다.
-- 코호트: 'D7↑ D30↓'는 8월 reward_network 유저 때문이다. 이들은 일주일간 77~84%가 매일 접속하다 8~20일 사이 직선적으로 이탈했다. 이들을 빼면 리텐션은 변화가 없다.
-- 세그먼트: 나이가 많을수록 리텐션이 높고(60대 D30 22% vs 20대 6~8%), 30~40대 여성의 걸음 수가 가장 적다(약 4,100보).