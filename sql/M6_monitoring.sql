-- [M6-1] 주간 모니터링 쿼리 (처음 설계안): 알림 기준을 넘으면 🚨 표시
-- 한계: 가장 큰 채널 비중은 늘 1위인 organic에 가려 급증을 못 잡았고, DAU당 비용 1주 기준은 9/28 주에 오탐이 났다. → [M6-2]에서 수정
WITH dau AS (
  SELECT DATE_TRUNC(event_date, WEEK(MONDAY)) AS wk, AVG(dau) AS avg_dau
  FROM (
    SELECT event_date, COUNT(DISTINCT user_id) AS dau
    FROM walk_reward.events_clean
    WHERE event_name IN ('app_open', 'step_sync')
    GROUP BY 1
  )
  GROUP BY 1
),
cost AS (
  SELECT DATE_TRUNC(claimed_date, WEEK(MONDAY)) AS wk, SUM(IF(status = 'paid', amount, 0)) AS cost
  FROM walk_reward.ledger_clean GROUP BY 1
),
ad AS (
  SELECT DATE_TRUNC(report_date, WEEK(MONDAY)) AS wk,
         SUM(revenue_krw) AS revenue,
         SAFE_DIVIDE(SUM(ivt_impressions), SUM(impressions)) AS ivt_rate
  FROM walk_reward.ad_clean GROUP BY 1
),
ch AS (
  SELECT DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY)) AS wk,
         MAX(share) AS top_channel_share
  FROM (
    SELECT signup_at, channel,
           COUNT(*) OVER (PARTITION BY DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY)), channel)
           / COUNT(*) OVER (PARTITION BY DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY))) AS share
    FROM walk_reward.users_clean
  )
  GROUP BY 1
)
SELECT
  wk,
  ROUND(a.revenue / c.cost, 2) AS ad_to_cost,
  IF(a.revenue / c.cost < 1.0, '🚨', '') AS alert_ad_to_cost,
  ROUND(c.cost / d.avg_dau / 7, 1) AS cost_per_dau,
  IF(c.cost / d.avg_dau / 7 > 55, '🚨', '') AS alert_cost_per_dau,
  ROUND(a.ivt_rate * 100, 1) AS ivt_pct,
  IF(a.ivt_rate > 0.05, '🚨', '') AS alert_ivt,
  ROUND(ch.top_channel_share * 100, 1) AS top_channel_share_pct
FROM dau d
JOIN cost c USING (wk)
JOIN ad a USING (wk)
LEFT JOIN ch USING (wk)
ORDER BY wk;

-- [M6-2] 주간 모니터링 쿼리 (수정안)
-- 바꾼 점
--   ① 채널: 가장 큰 채널 비중 → 채널마다 '이번 주 가입 비중 ÷ 직전 4주 평균 비중'을 구해 가장 큰 배수를 본다 (2배 이상 알림)
--   ② DAU당 비용: 1주 55원 초과 → 2주 연속 55원 초과일 때 알림
--   ③ 광고 매출 ÷ 리워드 비용 1.0 미만, IVT 5% 초과는 그대로
-- 포트폴리오 기준 기대 결과: 첫 알림 채널 8/10 주(2.2배), 나머지 세 지표 8/17 주(0.77 · 59.4원 · 10.3%)
WITH weeks AS (
  SELECT DISTINCT DATE_TRUNC(event_date, WEEK(MONDAY)) AS wk
  FROM walk_reward.events_clean
),
dau AS (
  SELECT DATE_TRUNC(event_date, WEEK(MONDAY)) AS wk, AVG(dau) AS avg_dau
  FROM (
    SELECT event_date, COUNT(DISTINCT user_id) AS dau
    FROM walk_reward.events_clean
    WHERE event_name IN ('app_open', 'step_sync')
    GROUP BY 1
  )
  GROUP BY 1
),
cost AS (
  SELECT DATE_TRUNC(claimed_date, WEEK(MONDAY)) AS wk, SUM(IF(status = 'paid', amount, 0)) AS cost
  FROM walk_reward.ledger_clean GROUP BY 1
),
ad AS (
  SELECT DATE_TRUNC(report_date, WEEK(MONDAY)) AS wk,
         SUM(revenue_krw) AS revenue,
         SAFE_DIVIDE(SUM(ivt_impressions), SUM(impressions)) AS ivt_rate
  FROM walk_reward.ad_clean GROUP BY 1
),
-- 주 × 채널 조합을 모두 만든다 (가입이 0명인 주도 0으로 남겨야 직전 4주 평균이 밀리지 않음)
ch_grid AS (
  SELECT w.wk, c.channel
  FROM weeks w
  CROSS JOIN (SELECT DISTINCT channel FROM walk_reward.users_clean) c
),
ch_cnt AS (
  SELECT DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY)) AS wk, channel, COUNT(*) AS n
  FROM walk_reward.users_clean
  GROUP BY 1, 2
),
ch_share AS (
  SELECT
    g.wk, g.channel,
    SAFE_DIVIDE(IFNULL(c.n, 0), SUM(IFNULL(c.n, 0)) OVER (PARTITION BY g.wk)) AS share
  FROM ch_grid g
  LEFT JOIN ch_cnt c USING (wk, channel)
),
ch_ratio AS (
  SELECT
    wk, channel, share,
    AVG(share)   OVER (PARTITION BY channel ORDER BY wk ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING) AS prev4_share,
    COUNT(share) OVER (PARTITION BY channel ORDER BY wk ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING) AS prev_weeks
  FROM ch_share
),
ch_top AS (   -- 주마다 배수가 가장 큰 채널 하나
  SELECT
    wk,
    ARRAY_AGG(STRUCT(channel, SAFE_DIVIDE(share, prev4_share) AS ratio)
              ORDER BY SAFE_DIVIDE(share, prev4_share) DESC NULLS LAST LIMIT 1)[OFFSET(0)] AS top
  FROM ch_ratio
  WHERE prev_weeks = 4          -- 직전 4주가 다 있는 주만 비교
  GROUP BY wk
),
kpi AS (
  SELECT
    d.wk,
    a.revenue / c.cost AS ad_to_cost,
    c.cost / d.avg_dau / 7 AS cost_per_dau,
    a.ivt_rate
  FROM dau d
  JOIN cost c USING (wk)
  JOIN ad a USING (wk)
)
SELECT
  k.wk,
  ROUND(k.ad_to_cost, 2) AS ad_to_cost,
  IF(k.ad_to_cost < 1.0, '🚨', '') AS alert_ad_to_cost,
  ROUND(k.cost_per_dau, 1) AS cost_per_dau,
  IF(k.cost_per_dau > 55
     AND LAG(k.cost_per_dau) OVER (ORDER BY k.wk) > 55, '🚨', '') AS alert_cost_per_dau_2wk,
  ROUND(k.ivt_rate * 100, 1) AS ivt_pct,
  IF(k.ivt_rate > 0.05, '🚨', '') AS alert_ivt,
  t.top.channel AS top_ratio_channel,
  ROUND(t.top.ratio, 1) AS top_channel_ratio,
  IF(t.top.ratio >= 2, '🚨', '') AS alert_channel
FROM kpi k
LEFT JOIN ch_top t USING (wk)
ORDER BY k.wk;

-- 결론 ([M6-1] → [M6-2] 실행 결과)
-- 채널: 8/10 주 reward_network 2.2배로 첫 알림(8/17 발송). [M6-1]의 최대 채널 비중은 이 주에 35.8%로 오히려 낮아 급증을 못 잡았다.
-- 광고 매출 ÷ 비용 8/17 주 0.77, IVT 8/17 주 10.3%로 알림.
-- DAU당 비용: 8/17 주(59.4원)부터 55원을 넘어 2주 연속 조건은 8/24 주(61.0원)에 첫 알림. 9/28 주(55.7원) 1주 오탐은 사라졌다.
-- 경영진 인지(9/29)보다 첫 알림이 5~6주 빠르다.
