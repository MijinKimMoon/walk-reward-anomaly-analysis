-- [M3-1] 의심 그룹 vs 정상 그룹 행동 비교
WITH u AS (
  SELECT
    user_id,
    IF(channel = 'reward_network', 'A. 8월 reward_network', 'B. 8월 일반 유저') AS grp
  FROM walk_reward.users_clean
  WHERE DATE(signup_at, 'Asia/Seoul') BETWEEN '2026-08-10' AND '2026-09-06'
),
sync AS (
  SELECT
    e.user_id, e.event_date,
    COUNT(*) AS syncs_per_day,
    COUNTIF(EXTRACT(HOUR FROM e.event_ts AT TIME ZONE 'Asia/Seoul') BETWEEN 2 AND 4) AS night_syncs,
    STDDEV_POP(EXTRACT(MINUTE FROM e.event_ts)) AS minute_sd,
    MAX(e.daily_steps) AS daily_steps
  FROM walk_reward.events_clean e
  WHERE e.event_name = 'step_sync'
  GROUP BY 1, 2
)
SELECT
  u.grp,
  COUNT(DISTINCT u.user_id) AS users,
  ROUND(AVG(s.syncs_per_day), 1) AS avg_syncs_per_day,
  ROUND(SUM(s.night_syncs) / SUM(s.syncs_per_day) * 100, 1) AS night_sync_pct,
  ROUND(AVG(s.minute_sd), 1) AS avg_minute_sd,
  ROUND(AVG(s.daily_steps)) AS avg_daily_steps,
  ROUND(COUNTIF(s.daily_steps BETWEEN 10000 AND 10300) / COUNT(*) * 100, 1) AS cap_day_pct
FROM u
JOIN sync s USING (user_id)
GROUP BY 1
ORDER BY 1;

-- [M3-2] 유저별 행동 특징 테이블 생성
CREATE OR REPLACE TABLE walk_reward.user_behavior AS
WITH sync_day AS (
  SELECT
    user_id, event_date,
    COUNT(*) AS syncs,
    COUNTIF(EXTRACT(HOUR FROM event_ts AT TIME ZONE 'Asia/Seoul') BETWEEN 2 AND 4) AS night_syncs,
    STDDEV_POP(EXTRACT(MINUTE FROM event_ts)) AS minute_sd,
    MAX(daily_steps) AS steps
  FROM walk_reward.events_clean
  WHERE event_name = 'step_sync'
  GROUP BY 1, 2
),
feat AS (
  SELECT
    user_id,
    COUNT(*) AS active_sync_days,
    AVG(syncs) AS avg_syncs_per_day,
    SAFE_DIVIDE(SUM(night_syncs), SUM(syncs)) AS night_share,
    AVG(minute_sd) AS avg_minute_sd,
    COUNTIF(steps BETWEEN 10000 AND 10300) AS cap_days
  FROM sync_day
  GROUP BY 1
),
rev AS (
  SELECT user_id, SUM(amount) AS reversed_amt
  FROM walk_reward.ledger_clean
  WHERE status = 'reversed'
  GROUP BY 1
)
SELECT
  u.user_id, u.channel, u.os, u.signup_at, u.accounts_per_device,
  f.active_sync_days, f.avg_syncs_per_day, f.night_share, f.avg_minute_sd, f.cap_days,
  IFNULL(r.reversed_amt, 0) > 0 AS was_reversed,
  -- 룰 후보
  u.accounts_per_device >= 6                                    AS r1_shared_device,
  IFNULL(f.night_share >= 0.05 AND f.cap_days >= 3, FALSE)      AS r2_night_and_cap,
  IFNULL(f.avg_syncs_per_day >= 12, FALSE)                      AS r3_frequent_sync,
  IFNULL(f.avg_syncs_per_day >= 12 AND f.avg_minute_sd < 3, FALSE) AS r4_frequent_and_regular
FROM walk_reward.users_clean u
LEFT JOIN feat f USING (user_id)
LEFT JOIN rev r USING (user_id);

-- [M3-3] 룰별 성능 비교
WITH b AS (
  SELECT
    *,
    -- 비교 기준 그룹
    channel != 'reward_network'
      AND DATE(signup_at, 'Asia/Seoul') < '2026-08-10' AS ref_normal,      -- 어뷰징 이전, 정상 채널 = '정상 기준 그룹'
    channel = 'reward_network'
      AND DATE(signup_at, 'Asia/Seoul') BETWEEN '2026-08-10' AND '2026-09-06' AS rn_aug  -- 의심 그룹
  FROM walk_reward.user_behavior
),
rules AS (
  SELECT 'R1 기기 공유' AS rule_name, user_id, r1_shared_device AS flag, was_reversed, ref_normal, rn_aug FROM b
  UNION ALL SELECT 'R2 새벽+최대치', user_id, r2_night_and_cap, was_reversed, ref_normal, rn_aug FROM b
  UNION ALL SELECT 'R3 잦은 동기화', user_id, r3_frequent_sync, was_reversed, ref_normal, rn_aug FROM b
  UNION ALL SELECT 'R4 잦고 규칙적', user_id, r4_frequent_and_regular, was_reversed, ref_normal, rn_aug FROM b
)
SELECT
  rule_name,
  COUNTIF(flag) AS flagged,
  -- ① 회사가 이미 회수한 계정을 얼마나 잡았나 (부분 정답 기준 재현율)
  ROUND(COUNTIF(flag AND was_reversed) / COUNTIF(was_reversed) * 100, 1) AS reversed_caught_pct,
  -- ② 정상 기준 그룹에서 잘못 잡은 비율 (오탐률 대리 지표)
  ROUND(COUNTIF(flag AND ref_normal) / COUNTIF(ref_normal) * 100, 2) AS ref_normal_flag_pct,
  COUNTIF(flag AND ref_normal) AS ref_normal_flagged,
  -- ③ 잡힌 계정 중 8월 reward_network 비중
  ROUND(COUNTIF(flag AND rn_aug) / NULLIF(COUNTIF(flag), 0) * 100, 1) AS rn_aug_share_pct
FROM rules
GROUP BY rule_name
ORDER BY rule_name;

-- [M3-4] ① R3에만 걸리고 R4에는 안 걸린 사람들은 누구인가 (오탐 정체 확인)
SELECT
  'R3만 해당(R4 아님)' AS grp,
  COUNT(*) AS users,
  ROUND(AVG(avg_syncs_per_day), 1) AS avg_syncs,
  ROUND(AVG(avg_minute_sd), 1) AS avg_minute_sd,
  ROUND(AVG(night_share) * 100, 1) AS night_pct,
  ROUND(AVG(cap_days), 1) AS avg_cap_days,
  COUNTIF(was_reversed) AS reversed
FROM walk_reward.user_behavior
WHERE r3_frequent_sync AND NOT r4_frequent_and_regular;

-- [M3-6] 주차별 KPI: 전체 vs 어뷰징 의심 제외
WITH flag AS (
  SELECT user_id, r4_frequent_and_regular AS is_abuse
  FROM walk_reward.user_behavior
),
dau AS (
  SELECT
    DATE_TRUNC(e.event_date, WEEK(MONDAY)) AS wk,
    e.event_date,
    COUNT(DISTINCT e.user_id) AS dau_all,
    COUNT(DISTINCT IF(NOT f.is_abuse, e.user_id, NULL)) AS dau_clean
  FROM walk_reward.events_clean e
  JOIN flag f USING (user_id)
  WHERE e.event_name IN ('app_open', 'step_sync')
  GROUP BY 1, 2
),
dau_wk AS (
  SELECT wk, AVG(dau_all) AS avg_dau_all, AVG(dau_clean) AS avg_dau_clean
  FROM dau GROUP BY 1
),
cost AS (
  SELECT
    DATE_TRUNC(l.claimed_date, WEEK(MONDAY)) AS wk,
    SUM(IF(l.status = 'paid', l.amount, 0)) AS cost_all,
    SUM(IF(l.status = 'paid' AND NOT f.is_abuse, l.amount, 0)) AS cost_clean,
    SUM(IF(l.status = 'paid' AND f.is_abuse, l.amount, 0)) AS cost_abuse
  FROM walk_reward.ledger_clean l
  JOIN flag f USING (user_id)
  GROUP BY 1
),
ad AS (
  SELECT DATE_TRUNC(report_date, WEEK(MONDAY)) AS wk, SUM(revenue_krw) AS ad_revenue
  FROM walk_reward.ad_clean GROUP BY 1
)
SELECT
  wk,
  ROUND(d.avg_dau_all) AS dau_all,
  ROUND(d.avg_dau_clean) AS dau_clean,
  c.cost_all,
  c.cost_abuse,
  ROUND(c.cost_abuse / c.cost_all * 100, 1) AS abuse_cost_pct,
  ROUND(c.cost_all / d.avg_dau_all / 7, 1) AS cost_per_dau_all,
  ROUND(c.cost_clean / d.avg_dau_clean / 7, 1) AS cost_per_dau_clean
FROM dau_wk d
JOIN cost c USING (wk)
LEFT JOIN ad a USING (wk)
ORDER BY wk;

-- 결론
-- 탐지 룰: 단일 특징 룰은 한계가 있었다. 기기 공유는 재현율 59%(기기 ID 위조로 회피), 잦은 동기화는 웨어러블 유저 420명을 오탐했다. '잦은 동기화 + 동기화 시각의 규칙성'을 조합한 룰이 회수 계정 100% 포착, 정상 기준 그룹 오탐 1명으로 가장 우수했다.
-- 규모: 어뷰징 의심 계정은 2,306개(reward_network 2,228 + 실험 기간 organic 78)이고, 수동 검토 1건은 따로 분리했다. 8/10~9/6 reward_network 가입자(3,161명)의 약 70%이며, 9/7부터 이 채널 가입이 0명이 된 시기에 organic에서 같은 패턴의 계정 78개가 나왔다.
-- 영향: 13주간 리워드 비용의 **21.5%(약 267만 캐시)**를 가져갔고, 최고 주에는 45.8%였다. 이들을 빼면 인당 리워드 비용은 49~53원으로 안정적이었고, 광고 매출 ÷ 비용은 최저 주에도 1.28로 흑자였다.
