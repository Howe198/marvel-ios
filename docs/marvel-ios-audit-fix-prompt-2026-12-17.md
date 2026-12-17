# Marvel iOS 硬伤修复任务书（2026-12-17，p19 之后）

依据：2026-12-17 对 master bc4fdf2 的只读审查报告（Muse 持有全文）。按下面波次顺序修，每波一个 PR，不要一锅烩。行号以 bc4fdf2 为准，动手前先核对现状，行号漂移以代码语义为准。

## 红线（全程）

- 不内置/不预置任何点播源、TVBox 配置、订阅链接；配置永远用户自己填，同步只在点「立即同步」。
- 播放联动：必须弹窗确认、绝不静默标记；源集数与本地总集数严格相等才允许映射。
- 源地址/订阅链接不进归档导出；日志不打源地址、规则 URL、JS 异常原文。
- drpy 只用 MIT drpy-core，csp_ JAR 站跳过计数；不加网关、不做转换层。
- 代码走 feature 分支 + PR，不直推 master；不改仓库可见性（出包由 Muse 按定版流程处理：改代码私有 → 出包时改公开 → 编译 → IPA 传 dist 发 Release → IPA 直接发 wan → 改回私有）。

## 第一波：数据安全 + 一行级硬伤（先做这个 PR）

1. **F1 解码失败静默变空→save 覆盖**（致命）：ProgressStore（Library.swift:434-451）、WatchlistStore（WatchlistStore.swift:105-114，Entry 除 seasons 外全必填 26-44）、VodSourceStore（VodClient.swift:348-350）、订阅设置（538-551）。修法：load 失败把 raw 隔离存 `<key>_corrupt_backup`、界面报错、拒绝 save 直到用户处理；数组逐条 lossy 解码（坏一条丢一条不灭整表）；新字段一律 decodeIfPresent+默认值；未知枚举 rawValue 不 throw、降级为未知值保留。
2. **H-a 僵尸 JS 无限发 req**：discard 清 deadline=nil（VodDrpyEngine.swift:406），performRequest nil 即放行（583），取消路径同样（268-272、293）。修法：discard/取消把 deadline 设为过去时间或 retired 检查直接失败；req 超时取 min(配置, 剩余预算)；等待超时取消底层 fetch。验收：`while(true){req()}` 规则超时后不再发出任何请求。
3. **H-j 烟花 60fps 永不停转**：Fireworks.swift:30 paused:false 常驻根视图。修法：paused 条件加 generation==0||已超时，或动画结束移除 overlay；reduceMotion 不挂。
4. **H-k/H-l 崩溃点**：Archive.swift:202-203 Int(1e100) trap 改 Int(exactly:)/范围判+时间戳上限；items seasons 套 cleanSeasons 上限（Archive.swift:241-245、WatchlistStore.swift:156-164），SeasonMath total 饱和加法、stats 按 map 计数不逐集循环（Models.swift:198-228）；HotView.swift:950 热评入池按 id 去重 + uniquingKeysWith:。
5. **H-m/H-n 备份诚实性**：MineView.swift:458-475 加载失败/lists 空禁止导出并报错；537-553 覆盖导入两边都校验落盘、回滚后复查、失败如实提示并保留快照。

## 第二波：联动错记三条 + 播放错误可见

6. **H-f 整部已打卡被撤销**：isEpisodeDone 不查整条 done（Library.swift:324-326），writeEpisodes 撤销整条 done（390-394）。修法：已标记判断用 isDone||isEpisodeDone；writeEpisodes 不得撤销既有整条 done。
7. **H-g sanitize 丢集序号平移**：VodPlayback.swift:58-77 丢集压缩，调用方用过滤后集数做严格相等。修法：PlayTarget 带原始序号/原始集数参与门控；或 dropped>0 时禁用联动（只播不弹）。二选一并在 PR 说明。
8. **H-h 续播降级播错集**：HomeDetailView.swift:962-998 多候选取 first/线路降级/集号钳制且不查 lineCount。修法：候选多条、线路对不上、集数不等时不自动续播，退回手动选集；至少禁用本次联动。
9. **H-i 播放错误监听**：VodPlayback.swift 观察 AVPlayerItem.status，.failed 显示错误+换线路提示；mediaExtensions 收敛到 AVPlayer 真支持集合（去掉 mkv/flv 等播不了的）。

## 第三波：护栏补齐（工作量最大，单独 PR）

10. **H-b 导入/订阅私网分级**：四处 blockPrivateHosts:false（VodClient.swift:508、699；VodSourcesView.swift:854、954）。修法：手填允许私网但明确警告；导入/订阅的私网条目默认跳过计数或集中确认；清单导入不再无警告 add+checkAll；改 TVBox 警告文案（NSAllowsLocalNetworking=true 不拦局域网，别写 ATS 会拦截）。
11. **H-c 私网判定真解析**：VodJSSource.swift:119-153 IPv6 展开形式（[0:0:0:0:0:0:0:1]、[::ffff:7f00:1] 等）与 IPv4 非规范形式（127.1、2130706433、0x7f000001）一律拒；inet_pton 解析后按网段判。DNS rebinding 短期在 README 明示，长期解析后校验。
12. **H-d 海报图走护栏**：ShelfView.swift:203-209、HotView.swift:1065/1103 改走 VodHTTP（限额 5MB、blockPrivateHosts、超时 10s），ImageIO 降采样，NSCache 设 totalCostLimit（Library.swift:616、621）。
13. **H-e 导入上限+批量落盘**：解析层统一上限（条数 500、名称 200 字、URL 2KB、粘贴 8MB）截断计数（VodImport.swift:57-109、VodTVBox.swift:93-218）；批量一次落盘消 O(n²)（VodSourcesView.swift:888-1005）；解析移出 MainActor。

## 第四波：中项正确性→性能（可拆多个 PR）

正确性优先：detail vodId 不一致静默回落（VodClient.swift:818-831）；分类加载更多替换非追加+失败推进页码（VodBrowseModel.swift:345-402）；linkEntry 匹配过宽+不查 localHit（VodTabView.swift:467-475、HomeDetailView.swift:192-198）；detail 未返回集已可播；解析直链竞态加 generation（HomeDetailView.swift:926-941）；确认弹窗被投屏 sheet 吞；TVBox 解析误判（sites 非字典整份失败、ext 字典回落执行引擎 js、type 布尔）；B2 补齐（sanitize 保留 .php、parse/jx 字符串绕过、直链查私网/userinfo）；JS 预算三段叠加与排队取消、H7 并发/LRU 真落地（maxConcurrentCalls 用上、淘汰不看 busy、retired 真读）；规则缓存单飞复活；解析后条目/集数/JS 返回值限额。
性能其次：封面主线程同步解码/HotCard 缓存/PosterView 串图；行滚动每帧自刷新；MatchKey 正则复用+避免全量扫描；详情 body 反复 sanitize；搜索结果懒加载；HotView 刷新守卫与防抖回填。
低项顺手：VodPerf 发布版不 print、日志脱敏、版本号跟 p 号走、死代码清理。CI verify-data 接 workflow 需要 workflow 权限，做不了就在 PR 说明，不要硬闯。

## 验收

- 每波 PR：screenshots + screenshots-ax3 两检查绿；PR 描述逐条对应上面编号写清修法与自测（静态检查脚本照跑，编译以 CI 为准，不伪造）。
- 第一波额外验收：构造坏数据（截断 JSON、未知枚举值、少字段 Entry）启动 app，原始数据不被覆盖、界面报错、隔离备份存在。
- 全部波次完成后 Muse 按定版流程出包（p20 起），IPA 直接发 wan，真机重点验：导入配置同步、多源搜索速度、联动弹窗、坏源错误提示。
