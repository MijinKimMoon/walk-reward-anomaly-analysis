-- [M1-1] 주차별 핵심 KPI
WITH signups AS (
  SELECT DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY)) AS wk, COUNT(*) AS new_users
  FROM walk_reward.users_clean
  GROUP BY 1
),
daily_active AS (
  SELECT event_date, COUNT(DISTINCT user_id) AS dau
  FROM walk_reward.events_clean
  WHERE event_name IN ('app_open', 'step_sync')
  GROUP BY 1
),
active AS (
  SELECT DATE_TRUNC(event_date, WEEK(MONDAY)) AS wk, ROUND(AVG(dau)) AS avg_dau
  FROM daily_active
  GROUP BY 1
),
cost AS (
  SELECT DATE_TRUNC(claimed_date, WEEK(MONDAY)) AS wk,
         SUM(IF(status = 'paid', amount, 0)) AS reward_cost,
         SUM(IF(status = 'reversed', amount, 0)) AS reversed_amt
  FROM walk_reward.ledger_clean
  GROUP BY 1
),
ad AS (
  SELECT DATE_TRUNC(report_date, WEEK(MONDAY)) AS wk, ROUND(SUM(revenue_krw)) AS ad_revenue
  FROM walk_reward.ad_clean
  GROUP BY 1
)
SELECT
  wk,
  s.new_users,
  a.avg_dau,
  c.reward_cost,
  d.ad_revenue,
  ROUND(d.ad_revenue / c.reward_cost, 2) AS ad_to_cost,
  ROUND(c.reward_cost / a.avg_dau / 7, 1) AS cost_per_dau,
  c.reversed_amt
FROM active a
LEFT JOIN signups s USING (wk)
LEFT JOIN cost c USING (wk)
LEFT JOIN ad d USING (wk)
ORDER BY wk;

-- [M1-2] 주차별 · 채널별 신규 가입
SELECT
  DATE_TRUNC(DATE(signup_at, 'Asia/Seoul'), WEEK(MONDAY)) AS wk,
  COUNTIF(channel = 'organic') AS organic,
  COUNTIF(channel = 'paid_social') AS paid_social,
  COUNTIF(channel = 'referral') AS referral,
  COUNTIF(channel = 'reward_network') AS reward_network,
  COUNT(*) AS total
FROM walk_reward.users_clean
GROUP BY 1
ORDER BY 1;

-- 8월 가입 증가는 reward_network 단일 채널에서 발생했고, 해당 채널은 9/7부터 유입이 끊겼다. 9월 증가는 다른 세 채널이 동시에 늘어난 별개의 현상이다.


-- 결론
-- 8월 가입 증가는 reward_network 단일 채널에서 발생했고, 9/7부터 해당 채널 유입이 끊겼다.
-- 같은 기간 **인당 리워드 비용 +25%, DAU당 광고 매출 −42%**로, 늘어난 유저가 비용만 늘리고 매출은 만들지 못했다.
-- 그 결과 **광고 매출 ÷ 리워드 비용이 4주간 1 미만(최저 0.69)**으로 떨어졌다. 회수 금액도 같은 시기에 처음 발생했다.
