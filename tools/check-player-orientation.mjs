import fs from "node:fs";
import path from "node:path";

/* 第七批第 2 步自测：点播播放能全屏、能横屏。
 * 本机没有 iPhone，方向这件事只能靠「配置 + 闸门逻辑」的静态断言，
 * 真正转不转得动必须真机验；这里把根因和改法钉住，避免以后被 plist 改回去。 */

let fails = 0;
const ok = (c, n) => { if (c) console.log("  ok   " + n); else { fails++; console.log("  FAIL " + n); } };
const root = process.cwd();
const plist = fs.readFileSync(path.join(root, "MarvelChecklist/Info.plist"), "utf8");
const app = fs.readFileSync(path.join(root, "MarvelChecklist/MarvelChecklistApp.swift"), "utf8");
const orient = fs.readFileSync(path.join(root, "MarvelChecklist/PlayerOrientation.swift"), "utf8");
const play = fs.readFileSync(path.join(root, "MarvelChecklist/VodPlayback.swift"), "utf8");
const count = (s, n) => s.split(n).length - 1;

console.log("Info.plist（根因）");
ok(/<key>UISupportedInterfaceOrientations<\/key>/.test(plist), "有 UISupportedInterfaceOrientations");
const phoneStart = plist.indexOf("<key>UISupportedInterfaceOrientations</key>");
const block = plist.slice(phoneStart, plist.indexOf("</array>", phoneStart));
const orients = [...block.matchAll(/UIInterfaceOrientation(\w+)/g)].map(m => m[1]).slice(0, 4);
ok(orients[0] === "Portrait", "第一项仍是 Portrait（默认竖屏）");
ok(orients.includes("LandscapeLeft") && orients.includes("LandscapeRight"), "已加入左右横屏（原来只有 Portrait，= 根因）");
ok(!/UIInterfaceOrientationPortraitUpsideDown/.test(block), "iPhone 没有放开倒置竖屏（iPad 独立）");

console.log("AppDelegate 闸门");
ok(/final class AppDelegate: NSObject, UIApplicationDelegate/.test(app), "有 AppDelegate");
ok(/@UIApplicationDelegateAdaptor\(AppDelegate\.self\)/.test(app), "App 入口挂上了 adaptor");
ok(/supportedInterfaceOrientationsFor window: UIWindow\?\) -> UIInterfaceOrientationMask/.test(app), "实现了方向掩码回调");
ok(/PlayerOrientation\.allowLandscape \? \.allButUpsideDown : \.portrait/.test(app), "默认竖屏、播放时才放开横屏");

console.log("PlayerOrientation");
ok(/static var allowLandscape = false/.test(orient), "默认 false（App 平时不横屏）");
ok(/static func setPlaying\(_ playing: Bool\)/.test(orient), "有 setPlaying 开关");
ok(/requestGeometryUpdate\(\.iOS\(interfaceOrientations: \.portrait\)\)/.test(orient), "退出播放时用公开 API 转回竖屏");
const orientCode = orient.split("\n").filter(l => !l.trim().startsWith("*") && !l.trim().startsWith("//")).join("\n");
ok(!/UIDevice\.current\.setValue\(/.test(orientCode), "没有用 UIDevice.setValue 私有 KVC");
ok(/topMost\(scene\.keyWindow\?\.rootViewController\)\?\.setNeedsUpdateOfSupportedInterfaceOrientations\(\)/.test(orient), "通知最上层 VC 重问方向（fullScreenCover 才生效）");

console.log("播放页接线");
ok(/\.onAppear \{ PlayerOrientation\.setPlaying\(true\) \}/.test(play), "播放页出现即放开横屏");
ok(/\.onDisappear \{ PlayerOrientation\.setPlaying\(false\) \}/.test(play), "播放页消失即收回并转回竖屏");
ok(count(play, "PlayerOrientation.setPlaying") === 2, "只有播放页这一处开关（实际 " + count(play, "PlayerOrientation.setPlaying") + "）");
ok(/struct VodPlayerView: UIViewControllerRepresentable/.test(play) && /AVPlayerViewController\(\)/.test(play), "仍是系统 AVPlayerViewController（全屏按钮来自系统）");

console.log("不影响别处");
const others = fs.readdirSync(path.join(root, "MarvelChecklist")).filter(f => f.endsWith(".swift") && f !== "PlayerOrientation.swift" && f !== "VodPlayback.swift" && f !== "MarvelChecklistApp.swift");
const offenders = others.filter(f => fs.readFileSync(path.join(root, "MarvelChecklist", f), "utf8").includes("allowLandscape"));
ok(offenders.length === 0, "其他页面没有碰方向开关");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
