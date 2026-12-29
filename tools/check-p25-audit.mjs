// p25 regression checks: offline only; no real service access or user secrets.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import crypto from 'node:crypto';
const read = file => fs.readFileSync(file, 'utf8');
const app = read('MarvelChecklist/MarvelChecklistApp.swift');
const theme = read('MarvelChecklist/Theme.swift');
const engine = read('MarvelChecklist/VodDrpyEngine.swift');
const sources = read('MarvelChecklist/VodSourcesView.swift');
const client = read('MarvelChecklist/VodClient.swift');
const dan = read('MarvelChecklist/VodDanmaku.swift');
const mine = read('MarvelChecklist/MineView.swift');
const player = read('MarvelChecklist/VodPlayback.swift');

assert.equal((app.match(/toolbarBackground\(\.visible, for: \.tabBar\)/g) || []).length, 5);
assert.ok(app.includes('standardAppearance = tabAppearance') && app.includes('scrollEdgeAppearance = tabAppearance'));
assert.ok(app.includes('(7..<19).contains(hour)') && app.includes('significantTimeChangeNotification') && mine.includes('appearance_mode'));
assert.ok(theme.includes('userInterfaceStyle == .dark ? dark : light'));
const lin = x => x <= .04045 ? x/12.92 : ((x+.055)/1.055)**2.4;
const lum = rgb => rgb.reduce((n,x,i)=>n+lin(x)*[.2126,.7152,.0722][i],0);
const contrast = (a,b) => (Math.max(lum(a),lum(b))+.05)/(Math.min(lum(a),lum(b))+.05);
for (const bg of [[.949,.957,.973],[1,1,1],[.9,.92,.95]]) {
    for (const fg of [[.1,.1,.1],[.29,.29,.29],[.35,.35,.35],[.69,.09,.12]]) assert.ok(contrast(fg,bg)>=4.5);
}
assert.ok(sources.includes('fileImporter(isPresented: $showJSONPicker') && sources.includes('maxFeedBytes + 1') && sources.includes('远程订阅（可选）'));
assert.ok(client.includes('远程订阅要求 HTTPS') && client.includes('mergeDeviceBackup'));
assert.ok(engine.includes('runtimes[$0]?.busy == 0') && engine.includes('rt.busy == 0') && engine.includes('guard !rt.retired, runtimes[source.id] === rt'));
assert.ok(mine.includes('ios-playback-backup') && mine.includes('导出 iOS 播放备份') && mine.includes('pendingDeviceBackup == nil'));
assert.ok(dan.includes('appId + timestamp + path.lowercased() + secret') && dan.includes('Data(digest).base64EncodedString()'));
assert.equal(crypto.createHash('sha256').update('test-app1700000000/api/v2/comment/123test-secret').digest('base64'), 'wGPnkNHaPYwCHPZ6DkNzg5hmMNIGyE+o5jT2ZefQiJg=');
assert.ok(dan.includes('SecItemCopyMatching') && dan.includes('publicSettings.appSecret = ""'));
assert.ok(dan.includes('requireHTTPS: true') && dan.includes('maxBytes: 8 * 1024 * 1024'));
assert.ok(read('.github/workflows/screenshots.yml').includes('-skip-testing:MarvelChecklistUITests/ScreenshotTests/testIpadLayout'));
assert.ok(read('MarvelChecklistUITests/ScreenshotTests.swift').includes('XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad'));
assert.ok(player.includes('vc.showsPlaybackControls = true') && player.includes('player-close') && player.includes('player-fullscreen-toggle'));
console.log('p25 audit checks passed (structural + independent signature and color-contrast vectors)');
