/* 点播「常规 / TVBox」双渠道自测（2026-12-18）。
 *
 * 本机没有 Swift 工具链，CI 只编 Swift、不跑 XCTest；这里对源码做静态断言，
 * 把「渠道字段 / 旧数据归类 / 重新导入迁移 / 点播页渠道状态存哪 / 两个渠道不串」钉住。
 * 全部只读仓库文件，不联网。
 *
 * 用法：node tools/check-vod-channel.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, 'MarvelChecklist', p), 'utf8').replace(/\r\n/g, '\n');
const readRel = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8').replace(/\r\n/g, '\n');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const ok = (name, cond, extra = '') => {
  say((cond ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!cond) bad++;
};

const client = read('VodClient.swift');
const tvbox = read('VodTVBox.swift');
const sources = read('VodSourcesView.swift');
const tab = read('VodTabView.swift');
const detail = read('HomeDetailView.swift');
const progress = read('PlayProgress.swift');
const app = read('MarvelChecklistApp.swift');
const shots = readRel('MarvelChecklistUITests/ScreenshotTests.swift');

say('');
say('① 渠道字段与旧数据归类');
ok('有 VodChannel 枚举（regular / tvbox）',
  /enum VodChannel: String, Codable, CaseIterable, Identifiable \{/.test(client)
  && /case regular\n\s*case tvbox/.test(client));
ok('未知 rawValue 降级为 regular（不 throw）',
  /VodChannel\(rawValue: raw\) \?\? \.regular/.test(client));
ok('VodSource 有 channel 字段', /var channel: VodChannel/.test(client));
ok('解码旧 JSON 缺字段 → regular',
  /channel = try c\.decodeIfPresent\(VodChannel\.self, forKey: \.channel\) \?\? \.regular/.test(client));
ok('CodingKeys 带上 channel', /case id, name, base, status, checkedAt, origin, channel,/.test(client));
ok('存储键不变（不靠换 key 做迁移）', /static let storageKey = "native_vod_sources_v1"/.test(client));

say('');
say('② 存储层：渠道过滤与迁移');
ok('管理列表按渠道过滤', /func sources\(in channel: VodChannel\) -> \[VodSource\]/.test(client));
ok('查询只认当前渠道启用的源', /func activeSources\(in channel: VodChannel\) -> \[VodSource\]/.test(client));
ok('add 默认常规', /func add\(name: String, base: String, channel: VodChannel = \.regular\)/.test(client));
ok('addJS 固定 TVBox', /origin: \.manual, channel: \.tvbox/.test(client));
ok('upsertJS 命中已有源也归 TVBox', /sources\[i\]\.channel = \.tvbox/.test(client));
ok('upsertMacCMS 由调用方指定渠道',
  /func upsertMacCMS\(name: String, base: String,\n\s*channel: VodChannel\)/.test(client));
ok('upsertMacCMS 命中只改渠道（同 URL 或同名）',
  /VodImport\.normalize\(s\.base\) == key \{ return true \}/.test(client)
  && /s\.name\.trimmingCharacters\(in: \.whitespacesAndNewlines\)\.lowercased\(\) == nameKey/.test(client));
ok('订阅合并命中的源归常规',
  /merged\[i\]\.channel = \.regular/.test(client));
ok('新增订阅源渠道是常规',
  /origin: \.subscription, channel: \.regular/.test(client));

say('');
say('③ TVBox 配置导入：已存源交给 upsert 迁移');
ok('parse 不再接收 existing', !/existing: \[VodSource\]/.test(tvbox) && !/existing\.filter/.test(tvbox));
ok('parse 签名只剩配置文本 + 配置链接',
  /static func parse\(_ text: String, configBase: URL\? = nil\) -> Outcome/.test(tvbox));
ok('seenBase 只做配置内部去重', /var seenBase = Set<String>\(\)/.test(tvbox));
ok('导入页解析调用不再传 existing', /VodTVBox\.parse\(raw, configBase: base\)/.test(sources));
ok('TVBox MacCMS 走 upsert 且渠道 tvbox',
  /store\.upsertMacCMS\(name: entry\.name, base: entry\.base, channel: \.tvbox\)/.test(sources));
ok('源清单导入走 upsert 且渠道 regular',
  /store\.upsertMacCMS\(name: entry\.name, base: entry\.base, channel: \.regular\)/.test(sources));

say('');
say('④ 点播源管理页：分段 / 计数 / 空态 / 订阅 / + / 重检 / 导入页签');
ok('有渠道 state', /@State private var channel: VodChannel/.test(sources));
ok('支持从点播页带渠道进入', /init\(initialChannel: VodChannel = \.regular\)/.test(sources));
ok('分段显示两个列表计数',
  /Text\("常规（\\\(store\.sources\(in: \.regular\)\.count\)）"\)\.tag\(VodChannel\.regular\)/.test(sources)
  && /Text\("TVBox（\\\(store\.sources\(in: \.tvbox\)\.count\)）"\)\.tag\(VodChannel\.tvbox\)/.test(sources));
ok('列表只显示当前渠道', /ForEach\(currentSources\)/.test(sources));
ok('订阅卡片只在常规列表',
  /if channel == \.regular \{\s*DisclosureGroup\("远程订阅（可选）"\) \{ subscriptionCard \}/.test(sources));
ok('「+」只在常规列表', /if channel == \.regular \{\n\s*Button \{\n\s*route = \.editor\(nil\)/.test(sources));
ok('全部重检只重检当前列表', /let targets = currentActive/.test(sources));
ok('导入页按渠道自动停在对应页签',
  /VodImportSheet\(store: store, initialChannel: channel\)/.test(sources)
  && /_mode = State\(initialValue: initialChannel == \.tvbox \? \.tvbox : \.list\)/.test(sources));
ok('空状态按渠道给提示', /TVBox 列表还没有点播源/.test(sources) && /常规列表还没有点播源/.test(sources));

say('');
say('⑤ 点播页：渠道记忆 / 只查当前渠道 / 切换刷新 / 空态跳转');
ok('渠道存本机 @AppStorage("vod_last_channel")',
  /@AppStorage\("vod_last_channel"\) private var channel: VodChannel = \.regular/.test(tab));
ok('本页查询只用当前渠道启用的源',
  /store\.activeSources\(in: channel\)/.test(tab));
ok('搜索只用当前渠道', /model\.search\(q, sources: currentSources\)/.test(tab));
ok('切换渠道整页刷新', /func switchChannel\(\) \{\n\s*model\.invalidate\(\)/.test(tab)
  && /\.onChange\(of: channel\) \{ _, _ in\n(?:\s*\/\/.*\n)?\s*switchChannel\(\)/.test(tab));
ok('切换时清搜索词与分类', /query = ""\n\s*mode = 0\n\s*pickedCategory = nil/.test(tab));
ok('空态提供跳转到对应列表',
  /VodSourcesView\(initialChannel: channel\)/.test(tab)
  && /去 TVBox 列表添加源/.test(tab) && /去常规列表添加源/.test(tab));

say('');
say('⑥ 影片与播放隔离（详情 / 我的片单例外 / 继续观看）');
ok('片单播放按常规 / TVBox 分组', /VodChannel\.allCases\.compactMap/.test(detail)
  && /group\.channel\.title/.test(detail));
ok('分组不合并：逐渠道过滤', /usable\.filter \{ \$0\.source\.channel == ch \}/.test(detail));
ok('续播优先回记录里的渠道', /mark\.channel\.flatMap \{ ch in/.test(detail)
  && /\$0\.source\.channel == ch/.test(detail));
ok('记录播放位置时写入渠道', /channel: playingChannel/.test(detail) && /channel: currentSource\?\.channel/.test(tab));
ok('PlayMark 新增可选 channel', /var channel: VodChannel\?/.test(progress));
ok('旧记录缺 channel 不 throw',
  /channel = try c\.decodeIfPresent\(VodChannel\.self, forKey: \.channel\)/.test(progress));
ok('点播详情只列当前渠道源（合并项来自单渠道）',
  /ForEach\(merged\.items\)/.test(tab) && /vodSources\.source\(id: current\.sourceId\)/.test(tab));

say('');
say('⑦ 截图基建：只种假域名，两个渠道都拍');
ok('seed 写入点播源',
  /seedVodSources\(\)/.test(app) && /forKey: VodSourceStore\.storageKey/.test(app));
ok('seed 只用 example.test 假域名', /example\.test/.test(app) && !/https?:\/\/(?!.*example\.test)[^\s"]+\.(com|net|cn|org|tv)/.test(app));
ok('seed 两个渠道都有源', /channel: \.regular/.test(app) && /channel: \.tvbox/.test(app));
ok('截图覆盖点播 TVBox 渠道', /"09b-vod-tvbox"/.test(shots));
ok('截图覆盖源管理两个列表', /"09c-vod-sources-regular"/.test(shots) && /"09d-vod-sources-tvbox"/.test(shots));

say('');
if (bad) {
  say(`✗ 双渠道静态检查失败：${bad} 项`);
  process.exit(1);
}
say('✓ 点播双渠道静态检查通过');
