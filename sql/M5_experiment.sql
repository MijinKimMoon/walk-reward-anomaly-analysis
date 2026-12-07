CREATE TEMP FUNCTION two_sided_p(z FLOAT64) AS (
  2 * 0.3989423 * EXP(-ABS(z) * ABS(z) / 2)
    * (1 / (1 + 0.2316419 * ABS(z)))
    * (0.3193815 + (1 / (1 + 0.2316419 * ABS(z)))
      * (-0.3565638 + (1 / (1 + 0.2316419 * ABS(z)))
        * (1.781478 + (1 / (1 + 0.2316419 * ABS(z)))
          * (-1.821256 + (1 / (1 + 0.2316419 * ABS(z))) * 1.330274))))
);


-- [M5-1] SRM 점검: 배정 기준 vs 노출 로그 기준
WITH asg AS (
  SELECT variant, COUNT(*) AS n
  FROM walk_reward.experiment_clean
  GROUP BY 1
),
expo AS (
  SELECT JSON_VALUE(properties, '$.variant') AS variant, COUNT(DISTINCT user_id) AS n
  FROM walk_reward.events_clean
  WHERE event_name = 'experiment_exposure'
  GROUP BY 1
)
SELECT
  'A. 배정 기준' AS basis,
  SUM(IF(variant = 'control', n, 0)) AS control,
  SUM(IF(variant = 'treatment', n, 0)) AS treatment,
  ROUND(SUM(IF(variant = 'treatment', n, 0)) / SUM(n) * 100, 1) AS treatment_pct,
  -- 카이제곱 통계량(50:50 기준). 3.84보다 크면 p < 0.05로 SRM 의심
  ROUND(POW(SUM(IF(variant = 'control', n, 0)) - SUM(n) / 2, 2) / (SUM(n) / 2) * 2, 2) AS chi_sq
FROM asg
UNION ALL
SELECT
  'B. 노출 로그 기준',
  SUM(IF(variant = 'control', n, 0)),
  SUM(IF(variant = 'treatment', n, 0)),
  ROUND(SUM(IF(variant = 'treatment', n, 0)) / SUM(n) * 100, 1),
  ROUND(POW(SUM(IF(variant = 'control', n, 0)) - SUM(n) / 2, 2) / (SUM(n) / 2) * 2, 2)
FROM expo;


-- [M5-2] 노출 로그를 OS·앱 버전별로 쪼개 보기
SELECT
  os,
  app_version,
  COUNT(DISTINCT IF(JSON_VALUE(properties, '$.variant') = 'control', user_id, NULL)) AS control,
  COUNT(DISTINCT IF(JSON_VALUE(properties, '$.variant') = 'treatment', user_id, NULL)) AS treatment
FROM walk_reward.events_clean
WHERE event_name = 'experiment_exposure'
GROUP BY 1, 2
ORDER BY 1, 2;


-- [M5-3] 성공·보조·가드레일 지표 (배정 기준, 어뷰징 제외)
WITH base AS (
  SELECT x.user_id, x.variant, u.os, DATE(u.signup_at, 'Asia/Seoul') AS sdate, u.signup_at
  FROM walk_reward.experiment_clean x
  JOIN walk_reward.users_clean u USING (user_id)
  JOIN walk_reward.user_behavior b USING (user_id)
  WHERE NOT b.r4_frequent_and_regular                       -- 어뷰징 의심 제외
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
ret AS (
  SELECT
    b.user_id,
    LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 1 DAY)) AS d1,
    LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 7 DAY)) AS d7
  FROM base b LEFT JOIN act a USING (user_id)
  GROUP BY 1
),
cost AS (
  SELECT b.user_id, SUM(l.amount) AS cost_d0_7
  FROM base b
  JOIN walk_reward.ledger_clean l USING (user_id)
  WHERE l.status = 'paid'
    AND l.claimed_date BETWEEN b.sdate AND DATE_ADD(b.sdate, INTERVAL 7 DAY)
  GROUP BY 1
),
m AS (
  SELECT
    b.variant,
    CAST(IFNULL(r.d1, FALSE) AS INT64) AS d1,
    CAST(IFNULL(r.d7, FALSE) AS INT64) AS d7,
    IFNULL(c.cost_d0_7, 0) AS cost
  FROM base b
  LEFT JOIN ret r USING (user_id)
  LEFT JOIN cost c USING (user_id)
)
SELECT
  variant,
  COUNT(*) AS n,
  ROUND(AVG(d1) * 100, 2) AS d1_pct,
  ROUND(AVG(d7) * 100, 2) AS d7_pct,
  ROUND(AVG(cost), 1) AS cost_d0_7_avg,
  ROUND(STDDEV_SAMP(cost), 1) AS cost_d0_7_sd
FROM m
GROUP BY variant
ORDER BY variant;


-- [M5-4] OS별 D7 효과 + 1~14일 인당 활성일 (비용 회수 계산용)
WITH base AS (
  SELECT x.user_id, x.variant, u.os, DATE(u.signup_at, 'Asia/Seoul') AS sdate
  FROM walk_reward.experiment_clean x
  JOIN walk_reward.users_clean u USING (user_id)
  JOIN walk_reward.user_behavior b USING (user_id)
  WHERE NOT b.r4_frequent_and_regular
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
per_user AS (
  SELECT
    b.user_id, b.variant, b.os,
    LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 7 DAY)) AS d7,
    COUNTIF(a.event_date BETWEEN DATE_ADD(b.sdate, INTERVAL 1 DAY) AND DATE_ADD(b.sdate, INTERVAL 14 DAY)) AS active_days_1_14
  FROM base b LEFT JOIN act a USING (user_id)
  GROUP BY 1, 2, 3
)
SELECT
  IFNULL(os, '전체') AS os,
  variant,
  COUNT(*) AS n,
  ROUND(AVG(CAST(IFNULL(d7, FALSE) AS INT64)) * 100, 1) AS d7_pct,
  ROUND(AVG(active_days_1_14), 2) AS avg_active_days_1_14
FROM per_user
GROUP BY ROLLUP(variant, os)
HAVING variant IS NOT NULL
ORDER BY os, variant;


-- [M5-5] iOS 2.3.0 treatment도 목표 카드를 봤는가 (온보딩 보너스 수령 여부)
-- 노출 로그가 0명이어도 보너스 수령자가 있으면 '화면은 떴고 기록만 빠짐'의 근거
WITH first_ver AS (
  SELECT user_id, ARRAY_AGG(app_version ORDER BY event_ts LIMIT 1)[OFFSET(0)] AS ver
  FROM walk_reward.events_clean
  GROUP BY 1
),
bonus AS (
  SELECT DISTINCT user_id FROM walk_reward.ledger_clean
  WHERE reward_type = 'onboarding_bonus' AND status = 'paid'
)
SELECT
  u.os, f.ver AS app_version, x.variant,
  COUNT(*) AS users,
  COUNTIF(b.user_id IS NOT NULL) AS got_bonus,
  ROUND(COUNTIF(b.user_id IS NOT NULL) / COUNT(*) * 100, 1) AS bonus_pct
FROM walk_reward.experiment_clean x
JOIN walk_reward.users_clean u USING (user_id)
JOIN first_ver f USING (user_id)
LEFT JOIN bonus b USING (user_id)
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;


-- [M5-6] (추가) 성공·보조·가드레일 지표의 차이, 95% 신뢰구간, p값
-- - D7·D1 리텐션(비율): 두 비율 z-검정. SE = √(p₁(1−p₁)/n₁ + p₂(1−p₂)/n₂)
-- - 인당 리워드(평균): Welch t-검정. SE = √(s₁²/n₁ + s₂²/n₂)
--   (그룹당 약 2,000명이라 t분포 대신 정규분포 1.96과 근사식 p값을 써도 결과가 같음)
-- - 95% 신뢰구간 = 차이 ± 1.96 × SE,  z = 차이 ÷ SE,  p = two_sided_p(z)
WITH base AS (
  SELECT x.user_id, x.variant, DATE(u.signup_at, 'Asia/Seoul') AS sdate
  FROM walk_reward.experiment_clean x
  JOIN walk_reward.users_clean u USING (user_id)
  JOIN walk_reward.user_behavior b USING (user_id)
  WHERE NOT b.r4_frequent_and_regular
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
ret AS (
  SELECT
    b.user_id,
    LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 1 DAY)) AS d1,
    LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 7 DAY)) AS d7
  FROM base b LEFT JOIN act a USING (user_id)
  GROUP BY 1
),
cost AS (
  SELECT b.user_id, SUM(l.amount) AS cost_d0_7
  FROM base b
  JOIN walk_reward.ledger_clean l USING (user_id)
  WHERE l.status = 'paid'
    AND l.claimed_date BETWEEN b.sdate AND DATE_ADD(b.sdate, INTERVAL 7 DAY)
  GROUP BY 1
),
m AS (
  SELECT
    b.variant,
    CAST(IFNULL(r.d1, FALSE) AS INT64) AS d1,
    CAST(IFNULL(r.d7, FALSE) AS INT64) AS d7,
    IFNULL(c.cost_d0_7, 0) AS cost
  FROM base b
  LEFT JOIN ret r USING (user_id)
  LEFT JOIN cost c USING (user_id)
),
g AS (   -- 그룹별 요약을 한 줄로 펼치기
  SELECT
    COUNTIF(variant = 'control')   AS n_c,
    COUNTIF(variant = 'treatment') AS n_t,
    AVG(IF(variant = 'control',   d7, NULL)) AS d7_c,
    AVG(IF(variant = 'treatment', d7, NULL)) AS d7_t,
    AVG(IF(variant = 'control',   d1, NULL)) AS d1_c,
    AVG(IF(variant = 'treatment', d1, NULL)) AS d1_t,
    AVG(IF(variant = 'control',   cost, NULL)) AS cost_c,
    AVG(IF(variant = 'treatment', cost, NULL)) AS cost_t,
    VAR_SAMP(IF(variant = 'control',   cost, NULL)) AS var_c,
    VAR_SAMP(IF(variant = 'treatment', cost, NULL)) AS var_t
  FROM m
),
t AS (   -- 지표별 차이와 표준오차
  SELECT 1 AS ord, 'D7 리텐션(성공, %p)' AS metric,
         (d7_t - d7_c) * 100 AS diff,
         SQRT(d7_c * (1 - d7_c) / n_c + d7_t * (1 - d7_t) / n_t) * 100 AS se
  FROM g
  UNION ALL
  SELECT 2, 'D1 리텐션(보조, %p)',
         (d1_t - d1_c) * 100,
         SQRT(d1_c * (1 - d1_c) / n_c + d1_t * (1 - d1_t) / n_t) * 100
  FROM g
  UNION ALL
  SELECT 3, '0~7일 인당 리워드(가드레일, 캐시)',
         cost_t - cost_c,
         SQRT(var_c / n_c + var_t / n_t)
  FROM g
)
SELECT
  metric,
  ROUND(diff, 2) AS diff,
  ROUND(diff - 1.96 * se, 2) AS ci_low,
  ROUND(diff + 1.96 * se, 2) AS ci_high,
  ROUND(diff / se, 2) AS z,
  ROUND(two_sided_p(diff / se), 4) AS p_value
FROM t
ORDER BY ord;


-- [M5-7] (추가) OS별 D7 효과의 차이, 95% 신뢰구간, p값 (두 비율 z-검정)
WITH base AS (
  SELECT x.user_id, x.variant, u.os, DATE(u.signup_at, 'Asia/Seoul') AS sdate
  FROM walk_reward.experiment_clean x
  JOIN walk_reward.users_clean u USING (user_id)
  JOIN walk_reward.user_behavior b USING (user_id)
  WHERE NOT b.r4_frequent_and_regular
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
per_user AS (
  SELECT
    b.user_id, b.variant, b.os,
    CAST(IFNULL(LOGICAL_OR(a.event_date = DATE_ADD(b.sdate, INTERVAL 7 DAY)), FALSE) AS INT64) AS d7
  FROM base b LEFT JOIN act a USING (user_id)
  GROUP BY 1, 2, 3
),
g AS (
  SELECT
    os,
    COUNTIF(variant = 'control')   AS n_c,
    COUNTIF(variant = 'treatment') AS n_t,
    AVG(IF(variant = 'control',   d7, NULL)) AS p_c,
    AVG(IF(variant = 'treatment', d7, NULL)) AS p_t
  FROM per_user
  GROUP BY os
),
t AS (
  SELECT
    os, n_c, n_t, p_c, p_t,
    (p_t - p_c) * 100 AS diff,
    SQRT(p_c * (1 - p_c) / n_c + p_t * (1 - p_t) / n_t) * 100 AS se
  FROM g
)
SELECT
  os,
  n_c, n_t,
  ROUND(p_c * 100, 1) AS d7_control_pct,
  ROUND(p_t * 100, 1) AS d7_treatment_pct,
  ROUND(diff, 1) AS diff_pp,
  ROUND(diff - 1.96 * se, 1) AS ci_low,
  ROUND(diff + 1.96 * se, 1) AS ci_high,
  ROUND(two_sided_p(diff / se), 4) AS p_value
FROM t
ORDER BY os;


-- [M5-8] (추가) 비용 대비 효과: 늘어난 활성일로 광고 매출이 리워드 증가분을 얼마나 회수하나
-- - 활성일 증가 = treatment와 control의 가입 후 1~14일 인당 활성일 차이 ([M5-4]와 같은 정의)
-- - DAU당 광고 매출 = 어뷰징 이전 기준 주(8/3 주)의 광고 매출 ÷ (주 평균 DAU × 7)  ([M1-1]과 같은 정의)
-- - 리워드 증가분 = [M5-6]의 0~7일 인당 리워드 차이
WITH base AS (
  SELECT x.user_id, x.variant, DATE(u.signup_at, 'Asia/Seoul') AS sdate
  FROM walk_reward.experiment_clean x
  JOIN walk_reward.users_clean u USING (user_id)
  JOIN walk_reward.user_behavior b USING (user_id)
  WHERE NOT b.r4_frequent_and_regular
),
act AS (
  SELECT DISTINCT user_id, event_date FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
),
days AS (
  SELECT
    b.variant,
    COUNTIF(a.event_date BETWEEN DATE_ADD(b.sdate, INTERVAL 1 DAY) AND DATE_ADD(b.sdate, INTERVAL 14 DAY)) AS active_days
  FROM base b LEFT JOIN act a USING (user_id)
  GROUP BY b.user_id, b.variant
),
active_gain AS (
  SELECT AVG(IF(variant = 'treatment', active_days, NULL))
       - AVG(IF(variant = 'control',   active_days, NULL)) AS extra_days
  FROM days
),
cost AS (
  SELECT b.user_id, b.variant, IFNULL(SUM(IF(l.status = 'paid', l.amount, 0)), 0) AS cost_d0_7
  FROM base b
  LEFT JOIN walk_reward.ledger_clean l
    ON l.user_id = b.user_id
   AND l.claimed_date BETWEEN b.sdate AND DATE_ADD(b.sdate, INTERVAL 7 DAY)
  GROUP BY 1, 2
),
cost_gain AS (
  SELECT AVG(IF(variant = 'treatment', cost_d0_7, NULL))
       - AVG(IF(variant = 'control',   cost_d0_7, NULL)) AS extra_cost
  FROM cost
),
daily_dau AS (
  SELECT event_date, COUNT(DISTINCT user_id) AS dau_cnt
  FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
    AND event_date BETWEEN '2026-08-03' AND '2026-08-09'
  GROUP BY 1
),
rev AS (
  SELECT SUM(revenue_krw) AS ad_revenue
  FROM walk_reward.ad_clean
  WHERE report_date BETWEEN '2026-08-03' AND '2026-08-09'
),
rev_per_dau AS (
  SELECT (SELECT ad_revenue FROM rev) / (AVG(dau_cnt) * 7) AS rev_per_dau
  FROM daily_dau
)
SELECT
  ROUND(a.extra_days, 2) AS extra_active_days_1_14,
  ROUND(r.rev_per_dau, 1) AS ad_rev_per_dau_krw,
  ROUND(a.extra_days * r.rev_per_dau, 1) AS extra_ad_rev_per_user,
  ROUND(c.extra_cost, 1) AS extra_reward_per_user,
  ROUND(a.extra_days * r.rev_per_dau / c.extra_cost * 100, 1) AS recovery_pct
FROM active_gain a, rev_per_dau r, cost_gain c;


-- 결론
-- SRM([M5-1]): 배정은 50:50으로 정상(카이제곱 0.0), 노출 로그 기준은 treatment 45%(카이제곱 32.5).
--      원인은 iOS 2.3.0 treatment의 노출 로그 누락([M5-2]). 이 그룹도 37%가 목표 카드 보너스를 받아
--      화면은 떴고 기록만 빠졌다. 그래서 배정 기준(ITT)으로 분석했다.
-- 결과([M5-6]): D7 +4.88%p(95% CI +1.91 ~ +7.86, p = 0.0013)로 유의. D1 +2.57%p는 유의하지 않음(p = 0.10).
--      가드레일인 0~7일 인당 리워드는 +60.2캐시(+37%, 95% CI +48.7 ~ +71.6, p < 0.001)로 크게 늘었다.
-- OS별([M5-7]): Android +6.5%p(95% CI +2.8 ~ +10.2, p = 0.0006), iOS +1.6%p(95% CI −3.3 ~ +6.5, p = 0.52).
--      iOS는 걸음 권한 거부가 많아 목표 달성률이 낮았다(보너스 수령 iOS 32~37% vs Android 47~51%, [M5-5]).
-- 비용([M5-8]): treatment는 가입 후 14일 중 0.57일 더 접속했다. 8/3 주 DAU당 광고 매출 72.9원을 곱하면
--      인당 광고 매출이 약 41.8원 늘어, 늘어난 리워드 60.2원의 69.4%만 2주 안에 회수된다.
-- 권고: Android 단계적 배포, iOS는 권한 화면 개선 후 재검토, 보너스 50캐시 버전 후속 실험,
--      D30 관찰 뒤 최종 결정.