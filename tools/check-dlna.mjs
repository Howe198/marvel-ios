/* DLNA 投屏 + 播放音频类别自测（p15）。
 *
 * 本机没有 Swift / ObjC 工具链，DLNA 真实投屏也需要同一局域网里的真实电视，
 * 所以这里只钉**静态结构**：文件齐全、工程接线完整、权限只加该加的、
 * 入口与回调挂在正确的位置、投屏状态机三态正确、没有引入 Pod / SPM、
 * 第三方源码没被改动（SHA256 基线）。
 *
 * 用法：node tools/check-dlna.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');
const exists = (p) => fs.existsSync(path.join(root, p));

let bad = 0;
let passed = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (ok) passed++; else bad++;
};

/// 取出 Swift / ObjC 函数体（从签名后的第一个 '{' 起按大括号配平）。
/// 只用于静态断言，不解析字符串里的括号（本文件里没有会破坏配平的字符串）。
const bodyOf = (src, sig) => {
  const i = src.indexOf(sig);
  if (i < 0) return '';
  const start = src.indexOf('{', i);
  if (start < 0) return '';
  let depth = 0;
  for (let j = start; j < src.length; j++) {
    if (src[j] === '{') depth++;
    else if (src[j] === '}') {
      depth--;
      if (depth === 0) return src.slice(start, j + 1);
    }
  }
  return src.slice(start);
};

say('\nDLNA 文件与许可');
// 上游 MRDLNA/Classes/ARC：MRDLNA.h/.m（1+1）+ DLNA/ 下 10 个 .h + 8 个 .m（共 20 个）
const mrRoot = ['MRDLNA.h', 'MRDLNA.m'];
const mrLib = [
  'CLUPnP.h', 'CLUPnPAVPositionInfo.h', 'CLUPnPAVPositionInfo.m',
  'CLUPnPAction.h', 'CLUPnPAction.m', 'CLUPnPDevice.h', 'CLUPnPDevice.m',
  'CLUPnPRenderer.h', 'CLUPnPRenderer.m', 'CLUPnPResponseDelegate.h',
  'CLUPnPServer.h', 'CLUPnPServer.m', 'CLXMLDocument.h', 'CLXMLDocument.m',
  'CLXMLParser.h', 'CLXMLParser.m', 'StopAction.h', 'StopAction.m',
];
const missing = [...mrRoot, ...mrLib]
  .filter((n) => !exists('MarvelChecklist/DLNA/' + (mrRoot.includes(n) ? n : 'DLNA/' + n)));
check('MRDLNA 源码齐全（2 个根文件 + DLNA/ 下 18 个）', missing.length === 0,
  missing.length ? '缺：' + missing.join(', ') : '');
check('CocoaAsyncSocket UDP 两文件齐全',
  exists('MarvelChecklist/DLNA/GCDAsyncUdpSocket.h') &&
  exists('MarvelChecklist/DLNA/GCDAsyncUdpSocket.m'));
check('保留 MRDLNA 的 MIT LICENSE', exists('MarvelChecklist/DLNA/LICENSE-MRDLNA'));
check('保留 CocoaAsyncSocket 的 LICENSE', exists('MarvelChecklist/DLNA/LICENSE-CocoaAsyncSocket.txt'));
check('未带入 MRC/GData 旧 XML 库',
  !exists('MarvelChecklist/DLNA/MRC') &&
  !exists('MarvelChecklist/DLNA/GData') &&
  !exists('MarvelChecklist/DLNA/DLNA/GData'));
check('未带入运行时根本不读的 Device.xml / SetUrl.xml',
  !exists('MarvelChecklist/DLNA/DLNA/Device.xml') &&
  !exists('MarvelChecklist/DLNA/DLNA/SetUrl.xml'));

say('\n第三方源码 SHA256 基线（改库即失败）');
const baseline = {
  'MRDLNA.h': '0b535825f8c2880c4c4ee5a2631c83035c91862c7929c338b1f132e917038f13',
  'MRDLNA.m': 'b4cdcfeb391af4845751997f6b8721c1906de5f7189126628968489d364b35e0',
  'GCDAsyncUdpSocket.h': 'b8d566e726748c18460d766e0329cf5ef7a6d6a701bc055d59701ec107496e1f',
  'GCDAsyncUdpSocket.m': 'b8943892794085a6e8a450cec69cae1540d200bee178c497b908b8c47f8ac371',
  'LICENSE-MRDLNA': 'd0b383d8bc2fbb9eca254035ac7c2ca08b67b083baa43b7d33148ee551264ccc',
  'LICENSE-CocoaAsyncSocket.txt': 'a591e14acf21833e30d4dc8206bbbeaa36bc29e0447c6d05e544ea2f3ae4581d',
  'DLNA/CLUPnP.h': '200fc23c53016b26ac94166e42f414c43830b1f5110103bc6ccfd78b407241d9',
  'DLNA/CLUPnPAVPositionInfo.h': 'eeb0600bc50bbbacf86a36683e703ee904889c97b213293ded997efaa6dd6a78',
  'DLNA/CLUPnPAction.h': 'd57fccdc4b7528bccf8620d6ffe3eaf401020cbcefcbfdffed0674bec8bcddc7',
  'DLNA/CLUPnPDevice.h': '7b0d61f11f0e348a4ab4d3f8b4464dc5339456cb7b48bba291ef5a0ec2e03928',
  'DLNA/CLUPnPRenderer.h': 'b010dc7a10031c5326ec417c552498b0cc9ebc40b72cf6a16a67c2025011b97e',
  'DLNA/CLUPnPResponseDelegate.h': '07ddbfc37e46671c76da715acd6f17f1f596deffef362d0d9f436139c7ee2b48',
  'DLNA/CLUPnPServer.h': '2052e222f3b3db3060e8928de4c8a76e6091cc43bb5ebdf61c0a4b4c44997ec2',
  'DLNA/CLXMLDocument.h': '136e9e3b3c7839fe7825af2a2774e012064f5ca2a56943d2acca3f8f789c8834',
  'DLNA/CLXMLParser.h': 'a1e980f938aceaa38a73ab3618d0c6bd9918f377d2a24d9e580606e597470b02',
  'DLNA/StopAction.h': '02fcf7ec0705de87ad1014020fecdefd40ebabb37869d446f841b18a6b66d021',
  'DLNA/CLUPnPAVPositionInfo.m': '95dbe7a8df7bf4506744bfe5e5af38260dfd9829f142cd3dfe078642b477b34a',
  'DLNA/CLUPnPAction.m': '5d114d77d0ce198f7862de34e4d5f3056630665faaa1b292d198a8e7fe166ffc',
  'DLNA/CLUPnPDevice.m': '2d1f20e0e03110925dd15dd1c3544a06cb23fa90bf3e15580044f2684de64dd0',
  'DLNA/CLUPnPRenderer.m': '095eb122ca33d6ae70509c43b38205be0f7833b5fe3c72e8f842c903d2c15368',
  'DLNA/CLUPnPServer.m': 'a08408f49cc6bd88e02cda11928614486c183b6a2570ba6d0b4ed281b76b45be',
  'DLNA/CLXMLDocument.m': 'f3e17c1714969983e16a3859499786296707f14f6200f8e6fccca0d5a2cd9559',
  'DLNA/CLXMLParser.m': 'f1a0d48c1510de58468155df021105017c651ac4ccf9f20bd9eae43b3cf4ab90',
  'DLNA/StopAction.m': 'c7374833b4aa8ea525c5285b411f563d19d3b5c2b84b990687ecfdbc4e9668f5',
};
const hashOf = (rel) => crypto.createHash('sha256')
  .update(fs.readFileSync(path.join(root, 'MarvelChecklist/DLNA', rel)))
  .digest('hex');
const tampered = Object.keys(baseline).filter((rel) => hashOf(rel) !== baseline[rel]);
check(`第三方源码 ${Object.keys(baseline).length} 个文件哈希与基线一致`,
  tampered.length === 0, tampered.length ? '被改：' + tampered.join(', ') : '');

say('\n工程接线');
const pbx = read('MarvelChecklist.xcodeproj/project.pbxproj');
check('桥接头文件存在', exists('MarvelChecklist/MarvelChecklist-Bridging-Header.h'));
const bridgeHeader = read('MarvelChecklist/MarvelChecklist-Bridging-Header.h');
check('桥接头 import 了 DLNABridge（间接引入 MRDLNA.h）',
  /#import\s+"DLNA\/DLNABridge\.h"/.test(bridgeHeader) ||
  /#import\s+"DLNA\/MRDLNA\.h"/.test(bridgeHeader));
check('工程设置了两份 SWIFT_OBJC_BRIDGING_HEADER（Debug / Release）',
  (pbx.match(/SWIFT_OBJC_BRIDGING_HEADER = MarvelChecklist\/MarvelChecklist-Bridging-Header\.h;/g) || []).length === 2);

const compiled = [
  'MRDLNA.m', 'CLUPnPAVPositionInfo.m', 'CLUPnPAction.m', 'CLUPnPDevice.m',
  'CLUPnPRenderer.m', 'CLUPnPServer.m', 'CLXMLDocument.m', 'CLXMLParser.m',
  'StopAction.m', 'GCDAsyncUdpSocket.m', 'DLNABridge.m',
];
const notCompiled = compiled.filter((n) => !pbx.includes(`/* ${n} in Sources */`));
check('11 个 Objective-C 实现都进了 App target 的 Compile Sources',
  notCompiled.length === 0, notCompiled.length ? '缺：' + notCompiled.join(', ') : '');
check('DLNACast.swift 进了 Compile Sources', pbx.includes('/* DLNACast.swift in Sources */'));
check('工程设置了 DLNA 头文件搜索路径', pbx.includes('$(SRCROOT)/MarvelChecklist/DLNA/DLNA'));
check('CLUPnPServer 仍直接 import GCDAsyncUdpSocket',
  read('MarvelChecklist/DLNA/DLNA/CLUPnPServer.m').includes('#import "GCDAsyncUdpSocket.h"'));
check('未引入 CocoaPods', !exists('Podfile') && !exists('Podfile.lock') && !exists('MarvelChecklist.xcworkspace'));
check('未引入 SPM 依赖', !exists('Package.swift') &&
  !exists('MarvelChecklist.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved') &&
  !pbx.includes('XCRemoteSwiftPackageReference'));
check('未引入 libxml2 / GData 依赖',
  !/libxml2|GData|CLGDataXML/.test(pbx) &&
  !fs.readdirSync(path.join(root, 'MarvelChecklist/DLNA')).some((n) => /xml2|GData/i.test(n)));

say('\nInfo.plist 权限');
const plist = read('MarvelChecklist/Info.plist');
check('有 NSLocalNetworkUsageDescription',
  plist.includes('<key>NSLocalNetworkUsageDescription</key>') &&
  plist.includes('用于发现同一 Wi-Fi 下的电视并投屏播放'));
check('没有 NSBonjourServices（MRDLNA 走裸 UDP SSDP，不走 Bonjour）',
  !plist.includes('NSBonjourServices'));
check('没有 UIBackgroundModes（本批不加后台音频）', !plist.includes('UIBackgroundModes'));
check('没有改 ATS（仍放行任意加载）', plist.includes('<key>NSAllowsArbitraryLoads</key>'));

say('\n播放页入口与投屏行为');
const play = read('MarvelChecklist/VodPlayback.swift');
const cast = read('MarvelChecklist/DLNACast.swift');
check('播放页有「投屏」chip 并挂到设备列表',
  play.includes('playerChip("投屏", icon:') && play.includes('player-cast-toggle') &&
  play.includes('showCastPicker = true') && play.includes('DLNADevicePicker(model: cast, url: target.url)'));
check('设备列表显示 friendlyName + modelName + IP（location.host）',
  cast.includes('device.friendlyName') && cast.includes('device.modelName') &&
  cast.includes('device.location?.host'));
check('搜索用 MRDLNA 单例、delegate、searchTime = 5',
  cast.includes('DLNABridge.manager') && cast.includes('dlna.delegate = self') &&
  cast.includes('dlna.searchTime = Int(Self.searchWindow)') &&
  cast.includes('static let searchWindow: TimeInterval = 5'));
check('搜索超时用自己的定时器（库的错误回调是空实现）',
  cast.includes('DispatchWorkItem') && cast.includes('asyncAfter') &&
  read('MarvelChecklist/DLNA/MRDLNA.m').includes('upnpSearchErrorWithError:(NSError *)error'));
check('searchDLNAResult 每次整表刷新（不只在第一次处理）',
  cast.includes('@objc(searchDLNAResult:)') && cast.includes('devices = list'));
check('searchDLNAResult 用 [Any]? 而非 [Any]!（ObjC 无 nullability 注解）',
  cast.includes('func searchDLNAResult(_ devicesArray: [Any]?)') &&
  !cast.includes('func searchDLNAResult(_ devicesArray: [Any]!)'));
check('选中设备后 URL 原样交给电视（absoluteString，不转码 / 不加参数）',
  cast.includes('dlna.playUrl = url.absoluteString') &&
  !/playUrl\s*=\s*.*(replacingOccurrences|appendingPathComponent|stringByAdding)/.test(cast));
/* ObjC 侧名是 `startDLNAAfterStop` / `endDLNA`，Swift 侧被 importer 改成
 * `startAfterStop()` / `end()`（`DLNA` 被当类型名词后缀剔除）。统计用新名字。 */
check('投屏用 startAfterStop，停止用 end',
  cast.includes('dlna.startAfterStop()') && /\bmanager\.end\(\)/.test(cast) &&
  !/endDLNA\(\)/.test(cast) && !/startDLNAAfterStop\(\)/.test(cast));
check('退出播放页调 finish() 断开（内部 end）',
  play.includes('cast.finish()') && bodyOf(cast, 'func finish()').includes('manager.end()'));
check('播放页常驻「正在投屏到：名字（IP）」与「停止投屏」',
  play.includes('正在投屏到：') && play.includes('cast.castingHost') && play.includes('停止投屏'));
check('空闲时状态行对 VoiceOver 隐藏（opacity 0 / allowsHitTesting 挡不住读屏）',
  /accessibilityHidden\(!\(cast\.isCasting \|\| cast\.castError != nil\)\)/.test(play));
check('搜不到设备有明确提示',
  cast.includes('未发现设备，请确认电视与手机在同一 Wi-Fi，且电视已开启 DLNA / 无线投屏'));

say('\n投屏状态机（p15 修正）');
check('播放页 paused 绑定 cast.phoneShouldPause（不是 cast.isCasting）',
  play.includes('paused: cast.phoneShouldPause') && !play.includes('paused: cast.isCasting'));
check('存在 enum CastPhase 与 .connecting / .playing，且没有 phonePlaybackStopped',
  cast.includes('enum CastPhase') && cast.includes('case connecting') &&
  cast.includes('case playing') && !cast.includes('phonePlaybackStopped'));
check('phoneShouldPause 只在 phase == .playing 时为 true',
  /var phoneShouldPause: Bool \{ phase == \.playing \}/.test(cast));
check('存在 12 秒投屏超时常量与可取消的 DispatchWorkItem',
  cast.includes('static let castTimeout: TimeInterval = 12') &&
  cast.includes('castTimer = work') && (cast.match(/castTimer\?\.cancel\(\)/g) || []).length >= 4);
/// 取出 Swift / ObjC 代码（去掉行注释与块注释），只用于「不做某事」类断言。
const codeOf = (src) => src.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');

const timeoutBody = bodyOf(cast, 'func cast(url: URL, to device: CLUPnPDevice)');
check('超时分支里调了 end() 并给 castError 赋值',
  timeoutBody.includes('DispatchWorkItem') &&
  timeoutBody.includes('self.manager.end()') && /self\.castError\s*=/.test(timeoutBody));
check('castError 在 cast() 开始时清空',
  bodyOf(cast, 'func cast(url: URL, to device: CLUPnPDevice)').includes('castError = nil'));
check('stopCasting() 不写 castError（用户主动停止不算失败）',
  !/castError\s*=/.test(bodyOf(cast, 'func stopCasting()')));
check('dlnaStartPlay 回调才把 phase 置 .playing 并取消超时',
  bodyOf(cast, 'func dlnaStartPlay()').includes('phase = .playing') &&
  bodyOf(cast, 'func dlnaStartPlay()').includes('castTimer?.cancel()'));
check('dlnaStartPlay 只在 phase == .connecting 时生效（丢弃迟到的响应）',
  /guard\s+model\.phase\s*==\s*\.connecting/.test(bodyOf(cast, 'func dlnaStartPlay()')));
check('播放页有「正在连接」与失败提示两种文案',
  play.includes('正在连接：') && play.includes('cast.castError'));
const errorBlock = (() => {
  const i = play.indexOf('if let error = cast.castError');
  if (i < 0) return '';
  return play.slice(i, play.indexOf('dlna-dismiss-error', i));
})();
check('失败提示没有复用打卡确认的 alertText（语义不同）', !errorBlock.includes('alertText'));
check('finish() 里没有把 phase 复位成 .idle（避免 teardown 闪一声）',
  !/phase\s*=\s*\.idle/.test(bodyOf(cast, 'func finish()')));

say('\n音频类别补丁（A）');
const idxCategory = play.indexOf('setCategory(.playback, mode: .moviePlayback)');
const idxPlayer = play.indexOf('let player = AVPlayer(url: url)');
check('在创建 AVPlayer 之前设置 .playback / .moviePlayback',
  idxCategory > 0 && idxPlayer > 0 && idxCategory < idxPlayer);
check('用 try? 配置，失败不影响播放',
  play.includes('try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)') &&
  play.includes('try? AVAudioSession.sharedInstance().setActive(true)'));
check('只配置了播放会话这一处（未在 App 启动处全局配置）',
  (play.match(/AVAudioSession\.sharedInstance\(\)\.setCategory/g) || []).length === 1 &&
  !read('MarvelChecklist/MarvelChecklistApp.swift').includes('AVAudioSession'));
check('没有动 allowsExternalPlayback（保持默认 true）', !/\.allowsExternalPlayback\s*=/.test(play + cast));
check('没有加第二套 AVRoutePickerView', !/AVRoutePickerView\s*\(/.test(play + cast));

say('\n最小实现边界');
check('没有投屏后的播放控制 / 进度同步 / 连播 / 轮询',
  !/dlnaPause|dlnaPlay|volumeChanged|seekChanged|playTheURL|GetTransportInfo/.test(codeOf(cast)));
check('没有新增 UserDefaults 键或改 sources.json 格式',
  !/UserDefaults/.test(cast) && !/sources\.json/.test(cast + play));
check('设备列表没有直接拿 \.uuid 当 ID（改用自己的唯一 ID）',
  cast.includes('struct DeviceRow: Identifiable') &&
  cast.includes('devices.enumerated().map') &&
  !/ForEach\(model\.devices, id: \\\.uuid\)/.test(cast));
check('设备行 ID 拼了 uuid + 设备 URL + 序号（uuid 重复也不会撞 ID）',
  cast.includes('struct DeviceRow: Identifiable') &&
  /id:\s*"\\\(uuid\)\|\\\(ip\)\|\\\(index\)"/.test(cast));

say(`\n结果：${passed} 通过，${bad} 失败`);
process.exit(bad === 0 ? 0 : 1);