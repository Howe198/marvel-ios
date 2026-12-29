/* 2026-12-18 点播搜源修复的静态检查。
 *
 * 本机没有 Swift 工具链，这里只做**可静态判定**的部分：
 *   A. JS 规则源根因：规则在全局作用域求值，不再包函数作用域；
 *   B. 四类规则错误可区分 + 规则文件仍强制 HTTPS + 缓存结构版本；
 *   C. ATS：放行用户 http 源，规则文件代码层仍 HTTPS；
 *   D. 导入分类：链接不当 MacCMS、http 规则跳过、存量误导入标记；
 *   E. 找源结果：失败折叠汇总 + 中文分类 + 全失败文案；
 *   F. 并发 / 单源超时 / 总预算；
 *   G. 播放器功能栏：安全区、44×44 热区、填充/全屏状态反馈、自动隐藏。
 *
 * 全部只读仓库文件，不联网。用法：node tools/check-vod-sources-fix.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

const engine = read('MarvelChecklist/VodDrpyEngine.swift');
const source = read('MarvelChecklist/VodJSSource.swift');
const cache = read('MarvelChecklist/VodJSRuleCache.swift');
const tvbox = read('MarvelChecklist/VodTVBox.swift');
const client = read('MarvelChecklist/VodClient.swift');
const detail = read('MarvelChecklist/HomeDetailView.swift');
const play = read('MarvelChecklist/VodPlayback.swift');
const tab = read('MarvelChecklist/VodTabView.swift');
const plist = read('MarvelChecklist/Info.plist');

say('A. JS 规则源根因（规则求值作用域）');
check('规则求值先清空旧 rule（没有 rule 时不会读到上一次的旧对象）',
  engine.includes('try { rule = undefined; }') &&
  engine.includes('try { globalThis.rule = undefined; }'));
check('兼容 var/let/const 与 globalThis.rule 写法',
  engine.includes('typeof g.rule !== "undefined"') &&
  engine.includes('if (typeof rule !== "undefined" && rule !== null) return rule;'));
check('不会直接全局求值规则源码（drpy2 顶层 let rule 会冲突，check-drpy 有回归用例）',
  !engine.includes('context.evaluateScript(ruleText'));
check('取不到 rule 时报独立错误（不再是统一文案）',
  engine.includes('VodJSError.ruleMissing('));
check('四类错误可区分：下载 / HTTP / 求值异常 / 无 rule',
  source.includes('case ruleDownload') &&
  source.includes('case ruleHTTP') &&
  engine.includes('VodJSError.js(') &&
  engine.includes('VodJSError.ruleMissing('));

say('\nB. 规则文件 HTTPS-only 与缓存版本');
check('规则下载仍强制 HTTPS（VodJSRuleCache requireHTTPS: true）',
  cache.includes('requireHTTPS: true') && cache.includes('VodNetGuard.rejection(for: url, requireHTTPS: true)'));
check('导入时 http 规则跳过并单独计数',
  tvbox.includes('skippedInsecureRule') && tvbox.includes('ruleURL.scheme?.lowercased() != "https"'));
check('规则缓存有结构版本，旧缓存自动失效',
  cache.includes('static let cacheVersion') &&
  cache.includes('(meta.version ?? 1) == Self.cacheVersion') &&
  cache.includes('version: Self.cacheVersion'));

say('\nC. ATS（修复二）');
check('NSAllowsArbitraryLoads = true（放行用户 http 源）',
  /<key>NSAllowsArbitraryLoads<\/key>\s*<true\/>/.test(plist));
check('不再用 NSAllowsArbitraryLoadsForMedia 覆盖任意加载',
  !plist.includes('<key>NSAllowsArbitraryLoadsForMedia</key>'));
check('保留 NSAllowsLocalNetworking（DLNA）',
  /<key>NSAllowsLocalNetworking<\/key>\s*<true\/>/.test(plist));
check('界面文案不再写「大概率会被拦截」',
  !read('MarvelChecklist/VodSourcesView.swift').includes('大概率会被拦截'));

say('\nD. 导入分类（修复三）');
check('type=1 先排除配置 / 规则 / 页面链接',
  tvbox.includes('static func isLinkLike') && tvbox.includes('out.skippedLink += 1'));
check('type=3 ext 非 .js 单独计数',
  tvbox.includes('skippedNonJS'));
check('存量误导入链接可标无效（不删除）',
  client.includes('func disableMisimportedLinks') && client.includes('VodTVBox.isLinkLike'));
check('upsertJS 按同名 + 引擎地址命中，补正 ext 不产生重复',
  client.includes('let stored = VodImport.normalize(s.jsRule ?? s.base)') &&
  client.includes('stored == engineKey'));

say('\nE. 找源结果页（修复四）');
check('失败源有中文分类（超时 / 404 / 证书 / 明文 / 规则 / 格式）',
  ['超时', '源站 404', '证书问题', '明文被拦', '规则不可用', '返回格式不对']
    .every((t) => source.includes(t)));
check('失败折叠汇总（VodFailureSummary + 明细开关）',
  detail.includes('VodFailureSummary(') && detail.includes('showFailureDetail') &&
  detail.includes('playback-failure-summary'));
check('全失败显示「没有找到可用线路」',
  detail.includes('没有找到可用线路'));
check('不再逐条铺系统英文报错原文',
  !detail.includes('sp.error ?? "查询失败"'));

say('\nF. 搜源并发与超时（修复五）');
check('并发上限 8 / 单源 8s / 总预算 20s',
  client.includes('fanoutConcurrency = 8') &&
  client.includes('fanoutTimeout: TimeInterval = 8') &&
  client.includes('fanoutBudget: TimeInterval = 20'));
check('预算用尽取消剩余源并记入失败汇总',
  client.includes('budgetExhausted') && client.includes('超时（本轮'));
check('取消 / 预算用尽不写 5 分钟结果缓存',
  client.includes('!Task.isCancelled && !budgetExhausted'));

say('\nG. 播放器功能栏（修复六）');
check('功能栏在安全区以内（播放页不再整体 ignoresSafeArea）',
  play.includes('修复六') &&
  !/onProgress: \{ pos, dur in recordProgress\(target, pos, dur\) \}\)\s*\.ignoresSafeArea\(\)/.test(detail) &&
  !/onProgress: \{ pos, dur in recordProgress\(target, pos, dur\) \}\)\s*\.ignoresSafeArea\(\)/.test(tab));
check('原生 AVKit 控件与应用工具栏分开，画面不被按钮覆盖',
  play.includes('if controlsVisible {') && play.includes('playerToolbar(wide: wide)') &&
  play.indexOf('playerToolbar(wide: wide)') < play.indexOf('VodPlayerView(url: target.url') &&
  play.includes('vc.showsPlaybackControls = true'));
check('按钮热区至少 44×44pt',
  play.includes('frame(minWidth: 44, minHeight: 44)'));
check('填充与方向有独立、准确的可见状态反馈',
  play.includes('active: fillMode') && play.includes('active: wide') &&
  play.includes('旋转到横屏') && play.includes('userInterfaceIdiom == .phone'));
check('应用工具栏自动隐藏 / 唤出（5 秒）',
  play.includes('chromeAutoHideSeconds: Double = 5') &&
  play.includes('if controlsVisible {') && play.includes('toggleChrome()'));

say('');
if (bad) {
  say(`✗ ${bad} 项不通过`);
  process.exit(1);
}
say('✓ 搜源修复静态检查通过');
