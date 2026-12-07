/* DLNA 投屏 + 播放音频类别自测（p15）。
 *
 * 本机没有 Swift / ObjC 工具链，DLNA 真实投屏也需要同一局域网里的真实电视，
 * 所以这里只钉**静态结构**：文件齐全、工程接线完整、权限只加该加的、
 * 入口与回调挂在正确的位置、没有引入 Pod / SPM、没有把 MRC/GData 带进来。
 *
 * 用法：node tools/check-dlna.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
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

say('\nDLNA 文件与许可');
// 上游 MRDLNA/Classes/ARC：MRDLNA.h/.m（1+1）+ DLNA/ 下 10 个 .h + 8 个 .m（共 20 个）
// 提示词里写的「9+9」是拆分估算；实际 upstream 目录就是 11 个头 + 9 个实现，按实际核对。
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
check('未引入 SPM 依赖', !exists('Package.swift') && !exists('MarvelChecklist.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved') &&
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
  play.includes('playerChip("投屏")') && play.includes('player-cast-toggle') &&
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
  read('MarvelChecklist/DLNA/MRDLNA.m').includes('- (void)upnpSearchErrorWithError:(NSError *)error{\n//    NSLog'));
check('searchDLNAResult 每次整表刷新（不只在第一次处理）',
  cast.includes('@objc(searchDLNAResult:)') && cast.includes('devices = list'));
check('选中设备后 URL 原样交给电视（absoluteString，不转码 / 不加参数）',
  cast.includes('m.playUrl = url.absoluteString') || cast.includes('dlna.playUrl = url.absoluteString'));
check('投屏用 startDLNAAfterStop，停止用 endDLNA',
  cast.includes('startDLNAAfterStop()') && cast.includes('endDLNA()'));
check('投屏开始回调 dlnaStartPlay 会暂停手机端',
  cast.includes('@objc(dlnaStartPlay)') && play.includes('paused: cast.isCasting') &&
  play.includes('applyPause(paused, to: uiViewController.player)'));
check('播放页常驻「正在投屏到：名字（IP）」与「停止投屏」',
  play.includes('正在投屏到：') && play.includes('cast.castingHost') && play.includes('停止投屏'));
check('退出播放页调 finish() 断开（内部 endDLNA）',
  play.includes('cast.finish()') && cast.includes('if isCasting { manager.endDLNA() }'));
check('搜不到设备有明确提示',
  cast.includes('未发现设备，请确认电视与手机在同一 Wi-Fi，且电视已开启 DLNA / 无线投屏'));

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
check('没有投屏后的播放控制 / 进度同步 / 连播',
  !/dlnaPause|dlnaPlay|volumeChanged|seekChanged|playTheURL/.test(cast));
check('没有新增 UserDefaults 键或改 sources.json 格式',
  !/UserDefaults/.test(cast) && !/sources\.json/.test(cast + play));

say(`\n结果：${passed} 通过，${bad} 失败`);
process.exit(bad === 0 ? 0 : 1);