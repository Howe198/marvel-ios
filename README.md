# 我的片单 · iOS 壳

把已经做完的网页版（`www/index.html` + 501 张剧照）装进 WKWebView，产出可在 iPhone 上安装的 App。
不上架 App Store，个人自用。

## 为什么是壳

网页版已覆盖原小程序全部功能（8 清单、5 专题、打卡、徽章、导出、搜索、热门、热评、解析）。
原生重写等于把同一套逻辑在 Swift 里再实现一遍；而当前没有 Mac，编译验证只能靠 CI 日志。
所以先确认“能装、能跑”，再逐页换成原生——替换是渐进的，不用一次赌完。

## 目录

```
MarvelChecklist/MarvelChecklistApp.swift   App 入口 + WKWebView 壳（约 80 行）
www/                                       网页版产物：index.html + img/（501 张，14MB）
MarvelChecklist.xcodeproj/                 Xcode 工程（由 Windows 生成，未经 Mac 验证）
.github/workflows/ios-build.yml            云端编译 → 未签名 IPA
```

## 打包时改了两处（不改会在手机上白屏）

| 项 | 原值 | 打包值 | 原因 |
|---|---|---|---|
| 剧照路径 | `/img/p123.jpg` | `img/p123.jpg` | `file://` 下 `/` 是磁盘根，绝对路径必然 404 |
| 接口基址 | `/api/...` | `https://marvel-checklist-miniprogram.pages.dev/api/...` | 打包后没有同源后端 |

接口三个（热门 / 热评 / 解析）**需要联网**；断网时与网页版表现一致：提示没取到，不会演成“本来就没有”。

## 怎么拿到 App

1. GitHub → Actions → `iOS Build (unsigned IPA)` → Run workflow
2. 跑完下载 artifact `MarvelChecklist-unsigned-ipa`（约 11 MB）
3. Windows 上用 SideStore（或 Sideloadly）+ 免费 Apple ID 签名装机

**免费签名 7 天失效**，到期 App 打不开（不是数据丢失）。重装前先在小程序或网页版导出一次片单。

### 为什么这个仓库是公开的

私有仓库下第一次运行直接被拦：

```
The job was not started because recent account payments have failed
or your spending limit needs to be increased.
```

GitHub Free 的私有仓库额度（2000 分钟/月，macOS 按 10 倍折算）在本账号上已经不可用，
改成公开仓库后 macOS runner 走公共仓库的免费额度，36 秒编完。

仓库里只有 App 源码与已公开发布的网页资源（页面本身在 pages.dev 上公开可访问），
不含任何凭据、记忆库或私有数据。**如果以后要放敏感内容，必须重新评估这一点。**

## 已知限制

- 工程由 Windows 手写生成，**首次编译很可能报错**，需按 CI 日志修
- WebView 滚动与手势不如原生，长列表尤其明显
- 打卡数据存在 WKWebView 的 localStorage，卸载 App 即丢，与浏览器同源策略一致

## 下一步

按页面替换：首屏（`推荐`）与 `片单` 详情优先，它们是使用频次最高的两处；
其余先留 WebView。每换一页都应能在 CI 编过并装机验证后再删旧的 HTML 片段。
