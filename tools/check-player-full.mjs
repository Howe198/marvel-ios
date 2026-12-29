/* 2026-12-04 第八批返工自检：播放页全屏按钮 + 填充模式（p11）。
 *
 * 播放行为没法在 CI 里跑（模拟器无可用源，也没有方向锁），这里只守结构：
 *   · 画面重力两种模式都由 SwiftUI 侧显式下发，且 make/update 都设（切模式即时生效）；
 *   · 全屏按钮走 requestGeometryUpdate（公开 API），不许出现私有 KVC 改方向；
 *   · 播放联动打卡（90% / 播完）与续播起点一行业没动。
 *
 * 用法：node tools/check-player-full.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

let failed = 0;
const ok = (c, msg) => {
  console.log((c ? '✓ ' : '✗ ') + msg);
  if (!c) failed++;
};

const pb = fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist/VodPlayback.swift'), 'utf8');
const orient = fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist/PlayerOrientation.swift'), 'utf8');
const app = fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist/MarvelChecklistApp.swift'), 'utf8');
/* 注释里会写「不用 setValue(forKey: "orientation") 那套私有 KVC」，判私有 API 时只看代码 */
const code = (s) => s.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/[^\n]*/g, '');

/* 1. 画面重力：两种模式、make + update 都下发 */
ok(/var gravity: AVLayerVideoGravity = \.resizeAspect/.test(pb), '播放器暴露 gravity，默认 resizeAspect');
ok(/fillMode \? \.resizeAspectFill : \.resizeAspect/.test(pb), '填充模式用 resizeAspectFill 裁切铺满');
ok(/vc\.videoGravity = gravity/.test(pb), 'make 时下发 videoGravity');
ok(/uiViewController\.videoGravity = gravity/.test(pb), 'update 时下发 videoGravity（切模式即时生效）');

/* 2. 全屏按钮：强制方向、公开 API */
ok(/player-fullscreen-toggle/.test(pb), '全屏按钮有稳定标识');
ok(/player-fill-toggle/.test(pb), '填充/适配切换有稳定标识');
ok(/PlayerOrientation\.request\(wide \? \.portrait : \.landscapeRight\)/.test(pb), '全屏按钮按当前宽高请求横屏/竖屏');
ok(/static func request\(_ mask: UIInterfaceOrientationMask\)/.test(orient), 'PlayerOrientation 提供 request(mask)');
ok(/requestGeometryUpdate\(\.iOS\(interfaceOrientations: mask\)\)/.test(orient), '用公开的 requestGeometryUpdate 切方向');
ok(!/setValue\([^)]*forKey: "orientation"/.test(code(orient) + code(pb)), '没有私有 KVC 改方向');
ok(!/UIDevice\.current\.orientation/.test(code(orient) + code(pb)), '没有写 UIDevice.orientation');

/* 3. 退出播放仍回竖屏（第七批行为不回退） */
ok(/if !playing && UIDevice\.current\.userInterfaceIdiom == \.phone \{\s*\n\s*scene\.requestGeometryUpdate\(\.iOS\(interfaceOrientations: \.portrait\)\)/.test(orient), 'iPhone 退出播放转回竖屏（iPad 保留方向）');
ok(/\.onDisappear \{ PlayerOrientation\.setPlaying\(false\) \}/.test(pb), '播放页消失时收横屏许可');
ok(/allowLandscape \? \.allButUpsideDown : \.portrait/.test(app), 'App 平时仍锁竖屏，只有播放页放开');

/* 4. 播放联动打卡 / 续播不回退 */
ok(/secs \/ total >= 0\.9/.test(pb), '90% 节点判断未动');
ok(/AVPlayerItemDidPlayToEndTime/.test(pb), '播完事件仍在');
ok(/startAt > 5/.test(pb) && /player\?\.seek\(to: CMTime\(seconds: startAt/.test(pb), '续播起点逻辑未动');
ok(/onProgress\?\(position, duration\)/.test(pb), '进度回调未动');

/* 5. 不新增本地 key */
ok(!/UserDefaults/.test(pb), '播放层不碰 UserDefaults（填充模式不持久化）');

if (failed) {
  console.error('自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('\nALL PASS');
