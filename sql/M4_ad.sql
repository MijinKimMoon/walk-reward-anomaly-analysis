-- [M4-1] 지면·네트워크별 Fill Rate, eCPM, IVT: 어뷰징 전 / 중 / 후
SELECT
  placement,
  network,
  ANY_VALUE(waterfall_position) AS pos,
  CASE
    WHEN report_date < '2026-08-10' THEN '1. 이전(~8/9)'
    WHEN report_date <= '2026-09-06' THEN '2. 어뷰징(8/10~9/6)'
    ELSE '3. 이후(9/7~)'
  END AS period,
  ROUND(SUM(filled) / SUM(ad_requests) * 100, 1) AS fill_rate_pct,
  ROUND(SUM(ivt_impressions) / SUM(impressions) * 100, 1) AS ivt_pct,
  ROUND(SUM(revenue_krw) / SUM(impressions) * 1000) AS ecpm_all,
  ROUND(SUM(revenue_krw) / SUM(impressions - ivt_impressions) * 1000) AS ecpm_valid
FROM walk_reward.ad_clean
GROUP BY placement, network, period
ORDER BY placement, pos, period;

-- 결론
-- 광고팀이 본 eCPM 하락은 두 겹이다. 어뷰징 트래픽으로 IVT가 최대 40%까지 올라 모든 네트워크의 정산 단가가 희석됐고, 1순위였던 network_A는 유효 단가 자체도 22~38% 떨어졌다.
-- Fill Rate는 변화가 없어 광고 수요가 아닌 트래픽 품질 문제다.
-- 요청당 기대 매출은 B가 A보다 높아, B를 1순위로 올리는 워터폴 실험을 제안한다.