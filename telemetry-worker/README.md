# Plana Windows 可选统计

## 怎么看反馈

在 Cloudflare 控制台打开 D1 数据库 `plana-telemetry-db`，进入 Console，执行下面的查询。未授权的调用方只能提交数据。维护者使用的本机诊断中心单独管理，不随桌面程序分发。

```sql
SELECT * FROM plana_help_daily_v1 ORDER BY day DESC, build DESC LIMIT 30;
```

按天、构建或处理路线排查问题时，可以直接使用 [queries.sql](queries.sql)。日期按服务器收到数据时的 UTC 日期统计。构建号来自客户端内置的 `kAppBuild`，可与版本记录对照。发布新版时，保持构建号唯一。当前手册随客户端一起分发。

| 字段 | 含义 |
| --- | --- |
| queries | 完整命中、部分回答、未命中、失败四项之和 |
| hit_percent | 完整命中次数除以 queries，按百分比显示。只有追问时留空 |
| hits / partials | 找到带有功能、设置、区域或手册依据的回答 / 明确标为部分回答 |
| misses / failures | 没有找到依据 / 出错且没有查到依据 |
| clarifications | 有候选项，等待用户选择的次数，单独计算 |
| limited / timeouts / network_errors / other_errors | 最终出现限流、超时、网络及其他错误的次数。出错后如有本机依据，仍按最终答案记命中或部分回答，额外记录错误一次 |

这是已上报的应用帮助查询结果。用户主动选择参加，短会话、离线、限流和异常退出会造成漏计。没有身份验证的公开写入接口也可能收到伪造的计数。用趋势定位值得复测的版本，无法据此统计独立用户、推算真实崩溃率或断言回答正确。没有完整问答，无法从计数复原错题。具体案例请查看用户主动提供的反馈。

## 客户端边界

「我的 → 关于 Plana → 帮助改进 Plana（可选）」有三个独立开关。默认全关。设置保存在本机诊断目录的同级目录 `telemetry-v1`，不随账号或云备份迁移。关闭时清除此项待发计数，尝试中止在途请求。已经抵达服务器的计数无法按人撤回。用户可随时通过「查看发送内容」检查当前待发快照。

- 崩溃报告仅统计 Windows 未处理异常的类别。access、stack、memory、other 依次表示访问冲突、栈溢出、内存不足及其他。崩溃时只改已授权标记的一字节，重启后读取至多一次。强制结束进程、断电及未经过异常处理器的退出可能没有记录。flutter、unhandled 为本次运行时的框架错误和未处理错误，单独列出，不能当作闪退次数。
- 性能统计记录启动至首帧结束回调的耗时，分界为 1、3、8 秒。帧耗时取构建和栅格化耗时的较大值，按 16.667 毫秒和 100 毫秒分组。只有开启后才注册帧监听器。
- 帮助统计在用户本轮收到应用帮助答复时计一次，区分本机和 AI 辅助流程。AI 辅助包含请求失败后由本机补答的情况。耗时区间分界为 1、5、15 秒。临时对话、取消的轮次、带修改建议的偏好操作、普通聊天、绘图和反推不作为应用帮助统计。内部重试不重复累计。
- 除原生崩溃类别外，待发计数只在内存中。首批通常等 1 分钟，之后有数据时约每 15 分钟一次。绘图队列忙时推迟。每类单独发出，5 秒超时，不跟随重定向、不阻塞退出、不重发已尝试过的批次。失败可能漏计。不会切换至上游 Plana、订阅或自定义 API。
- 每次发送前会重新检查该项授权标记。若标记消失、损坏或无法读取，本次运行停用该项并丢弃其待发计数，不阻塞其他已授权项。

## 服务边界

诊断服务通过 HTTPS 提供。浏览器打开[健康检查](https://telemetry.liangxia.dpdns.org/health)或根路径，看到 `status` 为 `ok` 表示 Worker 正在响应。两个路径仅支持 GET 和 HEAD，不访问数据库、不触发统计、不展示凭据或反馈。确认数据可用性时还要用诊断中心刷新。直接用浏览器访问提交接口会收到 405。

自动统计接口 `/v1/telemetry` 只接受 POST JSON。只允许版本、数字构建号、类别和有限枚举的正整数计数。请求体上限 1024 字节。拒绝未知字段、Cookie、Authorization 和 URL 查询参数。成功返回 204。每个 Cloudflare 节点按固定键近似限流，不使用 IP 作为键。客户端没有管理密钥。

D1 统计表只保存 UTC 日期、构建号、类别、计数名和总数。每日 00:17 UTC 清理，只留当天和此前 29 天。Cloudflare 的 [D1 Time Travel](https://developers.cloudflare.com/d1/reference/time-travel/) 有独立的恢复窗口。自动统计不读取或写入来源 IP、用户代理、账号、设备标识、提示词、问题、回答、日志、转储和图片。Cloudflare 在处理网络连接时仍可见来源 IP。部署配置关闭 [Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/)、调用日志及跟踪。排障时不要开启请求内容日志。

## 主动反馈与私有查看

用户明确确认后，单独的 POST `/v1/feedback` 接收版本、构建号、来源、分类、可选说明和可选的一对问答文本。默认不含问答。独立表 `plana_feedback_v1` 只留最近 14 个 UTC 日期的反馈，清理时间和恢复窗口同上。每个 UTC 日最多 200 条。客户端和服务端拦截一部分常见凭据格式，不能识别所有私人信息。开发者应将文字一律视为不可信的私人输入。

只读的 `/v1/admin/overview` 和 `/v1/admin/detail` 要求单独的 Bearer 凭据，缺少校验值时拒绝访问。前者只返回计数和反馈目录，后者只接受一条记录的数字 ID。没有任意 SQL 接口。查看凭据由根目录的本机管理工具生成并用 Windows DPAPI 保护，Worker Secret `ADMIN_HASH` 仅持有其校验值。桌面应用不分发查看凭据。持有 Cloudflare 账户或数据库管理权限的人仍能直接访问 D1。

## 维护

本目录用于独立部署，不打入桌面端。使用 Node.js 24 运行 `node --test test/*.test.mjs`。本地 SQL 测试用内存数据库，覆盖字段校验、计数合并、报表和清理。Worker 和 Flutter 共用 [密钥误贴样例](../test/fixtures/assistant_credential_samples.json)。只使用编造的文本。助手发送、重试和回传旧对话时检查常见文本密钥，反馈还会在预览、序列化和服务端校验。不能检出所有格式或图中内容。

### 更换域名

1. 在 Cloudflare 为现有 `plana-windows` Worker 添加新自定义域名，保持同一 D1 绑定、后台校验值、限流和清理定时器。域名由 Cloudflare 控制台管理。先验证证书、健康检查和模拟提交能写到预期数据库，再使用后台凭据。
2. 在 [diagnostic_service.dart](../lib/core/platform/diagnostic_service.dart) 只修改 `diagnosticHost` 的主机名。客户端和 `tool/Plana-Admin/Build.ps1` 都从这里编译地址。重新构建两者，更新说明链接并用模拟数据验证。运行中不接受远程地址覆盖，不跟随跳转。
3. 旧版本仍使用原地址。过渡期要保留对旧域名的控制和有效证书，避免旧版本向失去控制的域名发送数据。忘记续期或怀疑授权暴露时，应先排查旧客户端并更换受影响的查看凭据。

重新部署时使用官方 Wrangler 登录，核对目标 Worker 和 D1 绑定。若缺少本地配置，复制 `wrangler.toml.example` 为 `wrangler.toml` 并填入专用 D1 的 ID。不要提交本地配置或认证材料。在本目录执行以下命令。

```powershell
wrangler d1 info plana-telemetry-db
wrangler deploy --dry-run
wrangler d1 execute plana-telemetry-db --remote --file schema.sql
wrangler deploy
```

表和视图使用 IF NOT EXISTS。修改现有视图定义时需单独迁移。回退时使用 Cloudflare 控制台的部署历史，并检查定时任务和日志配置。需要停用接收时可先将接口改为返回 503。
