-- 在专用 D1 库的控制台中选择单条语句执行。日期按 UTC 计。
-- 1. AI 助手应用帮助的每日完整命中率与错误分布
SELECT * FROM plana_help_daily_v1 ORDER BY day DESC, build DESC LIMIT 60;

-- 2. 近七天，按构建和处理路线比较命中率。按次数加权。
WITH routes AS (
  SELECT build, CASE WHEN metric LIKE 'local_%' THEN 'local' ELSE 'assist' END AS route,
    SUM(CASE WHEN metric IN ('assist_hit','local_hit') THEN total ELSE 0 END) AS hits,
    SUM(CASE WHEN metric IN ('assist_partial','local_partial') THEN total ELSE 0 END) AS partials,
    SUM(total) AS queries
  FROM plana_counts_v1
  WHERE day >= date('now','-6 days') AND kind='help'
    AND metric IN ('local_hit','assist_hit','local_partial','assist_partial',
                   'local_miss','assist_miss','local_failed','assist_failed')
  GROUP BY build, route
)
SELECT build,route,queries,hits,partials,round(100.0*hits/queries,1) AS hit_percent
FROM routes ORDER BY build DESC, route;

-- 3. 原生崩溃与框架异常分开看。这里是次数，无法推算受影响的人数。
SELECT day,build,metric,total FROM plana_counts_v1
WHERE kind='crash' ORDER BY day DESC, build DESC, metric;

-- 4. 每日界面慢帧和严重停顿比例
SELECT day,build,SUM(total) AS frames,
  round(100.0*SUM(CASE WHEN metric!='frame_ok' THEN total ELSE 0 END)/SUM(total),2) AS slow_percent,
  round(100.0*SUM(CASE WHEN metric='frame_stall' THEN total ELSE 0 END)/SUM(total),2) AS stall_percent
FROM plana_counts_v1
WHERE kind='performance' AND metric IN ('frame_ok','frame_slow','frame_stall')
GROUP BY day,build ORDER BY day DESC,build DESC;

-- 5. 启动耗时与应用帮助查询耗时的区间分布
SELECT day,build,kind,metric,total FROM plana_counts_v1
WHERE (kind='performance' AND metric LIKE 'start_%') OR (kind='help' AND metric LIKE 't_%')
ORDER BY day DESC,build DESC,kind,metric;
