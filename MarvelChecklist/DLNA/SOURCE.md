# DLNA 源码来源（p15）

手动集成，不走 CocoaPods / SPM，因为本工程没有 Podfile，构建走 GitHub Actions 云编译。

## MRDLNA

- 仓库：https://github.com/MQL9011/MRDLNA
- 取用目录：`MRDLNA/Classes/ARC/`
- 本轮 HEAD：`160c41e036ec4c6abbc06d8f51792ad769552b91`
- 文件：`MRDLNA.h/.m` + `DLNA/` 下 10 个 `.h` + 8 个 `.m`
- 许可：MIT（见 `LICENSE-MRDLNA`）

不取：

- `MRDLNA/Classes/MRC/GData/`：旧 XML 库，ARC 版已不用；podspec 也只收 `ARC/**/*`
- `DLNA/Device.xml`、`DLNA/SetUrl.xml`：运行时没有读取；DIDL 模板在 `CLUPnPRenderer.m` 里是 `#define`
- podspec 里的 `libraries = icucore, c++, z, xml2` 与 libxml2 header search path：历史残留，ARC 版已改用 `CLXMLParser`（基于 `NSXMLParser`）

## CocoaAsyncSocket（只取 UDP）

- 仓库：https://github.com/robbiehanson/CocoaAsyncSocket
- 取用文件：`Source/GCD/GCDAsyncUdpSocket.h/.m`
- 许可：Public Domain / BSD 双许可（见 `LICENSE-CocoaAsyncSocket.txt`）

为什么必须带：`CLUPnPServer.m` 第 11 行 `#import "GCDAsyncUdpSocket.h"`，裸 UDP socket 发 SSDP 到 `239.255.255.250:1900`，不走 Bonjour/mDNS。

不需要：

- `GCDAsyncSocket.h/.m`（TCP 版）：UDP 头文件里对它的引用都在注释里
- CocoaLumberjack / DDLog：`#import "DDLog.h"` 在 `#if 0` 区块内
- Security 框架：UDP 版只 import Foundation + 系统 socket 头