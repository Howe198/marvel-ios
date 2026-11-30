# iOS 云编译 + 免费签名装机全流程

> 本流程已在 Howe198/ios-outfit-app（穿搭 App）完整实测跑通（2026-11），本仓库直接套用。
> 一句话：**Windows 写代码 → GitHub Actions 的 macOS 机器云编译出未签名 IPA → 首次用 iloader 线装、日常用 SideStore 无线装 → 每 7 天刷新一次免费签名。** 全程 0 费用，不买 Apple 开发者账号（99 美元/年），不上架 App Store。

## 0. 约束与免费签名规则（先看，决定了后面所有做法）

- 开发机是 Windows，**没有 Mac**；编译只能靠 GitHub Actions 的 macOS runner。
- **仓库必须公开**：私有仓库在本账号上 Actions 会被直接拦下，报 `The job was not started because recent account payments have failed or your spending limit needs to be increased`。公开仓库的 macOS runner 走免费额度。改公开前先确认仓库里没有任何凭据、密钥、私有数据。
- 免费签名规则（Apple 免费开发者证书）：
  - 签名 **7 天**到期，到期后 App 打不开（闪退），**不是数据丢失**：重新签名/覆盖安装即恢复。
  - 同一个 Apple ID 最多同时装 **3 个**侧载 App。
  - **安装和刷新必须用同一个 Apple ID**；iPhone 上的 iCloud / App Store 可以继续用主 ID，不受影响。
  - 覆盖安装（同 bundle id）数据保留；**卸载会删数据**——本项目数据存在 WKWebView 的 localStorage 里，卸载即丢，重装前先在小程序或网页版导出一次片单。

## 1. 云编译（已就位，不要乱改）

- workflow 文件：`.github/workflows/ios-build.yml`
  - 只手动触发（`workflow_dispatch`），推代码不自动编译，省 macOS 分钟。
  - runner 用 `macos-15`，`timeout-minutes: 20` 防卡死烧额度。
  - 编译关签名：`CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""`，产物是未签名 IPA，签名在装机时做。
- 触发：GitHub → Actions → `iOS Build (unsigned IPA)` → Run workflow。本仓库一次构建约 1 分钟。
- 产物：artifact **`MarvelChecklist-unsigned-ipa`**，在运行页面下载（zip，解压得 `.ipa`），**保留 14 天**，过期重新 Run 一次即可。
- ⚠️ 注意：通过 Muse 的 GitHub 连接推送 `.github/workflows/` 下的文件会被 403 拒绝（缺 Workflows 权限）。要改 workflow，走 GitHub 网页端或 agent 自己的推送通道；普通代码和文档文件不受此限。

### 1.1 发布节奏（2026-11-30 约定）

源码仓库平时是**私有**的。每次改动按这个循环走，顺序不能颠倒：

```
1. 改代码（私有状态下正常提交推送）
2. 改公开   gh repo edit Howe198/marvel-ios --visibility public
3. 触发编译 gh workflow run ios-build.yml
4. 出包后把 IPA 发到产物仓库：gh release create <tag> <ipa> --repo Howe198/marvel-ios-dist
5. 把下载链接给用户
6. 改回私有 gh repo edit Howe198/marvel-ios --visibility private
```

为什么第 6 步不能提前：私有仓库的 Release 资产**不能匿名下载**，先私有化会让刚发出去的链接在手机上打不开。

为什么产物要单独放：私有仓库的 release 链接需要登录才能下，手机上体验很差。`Howe198/marvel-ios-dist` 是公开的**产物仓库**，只放 IPA，源码与数据不在里面。下载链接形如：

```
https://github.com/Howe198/marvel-ios-dist/releases/download/<tag>/MarvelChecklist-unsigned.ipa
```

公开窗口只有编译那 2–3 分钟（构建约 40 秒 + 操作时间），可接受。

## 2. 首次安装：iloader（Windows + 数据线，只做一次）

1. Windows 上装 iloader，数据线连 iPhone，登录 Apple ID。
2. iPhone 打开开发者模式：设置 → 隐私与安全性 → 开发者模式 → 打开 → 按提示重启。
3. 在 iloader 里选下载好的 IPA 安装。
4. 装完后到 设置 → 通用 → VPN 与设备管理，信任该 Apple ID 的开发者证书，App 才能打开。
5. Apple ID 注意：iloader 登录时主 ID 可能报短信双重验证 403，可以换**另一个自己的 Apple ID** 来签名；但之后每次安装/刷新都固定用这个 ID，不要换来换去。

## 3. 无线安装 / 更新：SideStore（日常用这个，不用线、不用电脑）

前置（只做一次）：

- 用 iloader 的 Install SideStore 把 SideStore 装进 iPhone。
- 从 App Store 装 **LocalDevVPN**（插头图标）。

每次装新版 / 刷新签名：

1. 先把 IPA 弄到手机上：手机浏览器打开 Actions 运行页下载 artifact zip，在「文件」App 里解压出 `.ipa`；或电脑下载后传到手机。
2. 打开 LocalDevVPN，点连接。
3. 打开 SideStore，点右上角 **+**，选那个 `.ipa`，等它签名安装完。
4. 直接打开就是新版，覆盖安装，数据不丢。
5. 只刷新签名不开新版时：在 SideStore 里对 App 点刷新即可（同样先连 LocalDevVPN）。

## 4. SideStore 登录失败修复（实测有效，2026-11-27）

症状：登录反复交替报 **ADI 错误 -45063** 和 **HTTP 401**，换密码也没用。
原因：苹果自约 2026-10-22 起拒绝 SideStore 的旧 anisette 服务器。按顺序做：

1. 设置 → User Customizations → **On-Device Anisette 关掉**（提示重启 App 就重启）。
2. 设置 → **Anisette Servers** → 选 **SideStore (New)**（`new.ani.sidestore.io`），或 **jkcoxson**（`mac-ani.jkcoxson.com`）；拉到最底把 **Auto Rotation 关掉**。
3. 设置 → User Customizations → **Anisette Client Configuration** → **Remote Server Sync** → **Fetch** → **Save as Overrides**（必须真的点保存）。
4. User Customizations → **Reset adi.pb** → Reset & Sign Out。
5. 连上 LocalDevVPN，再登录一次，耐心等它走完，不要连点。

## 5. 短信验证码总被拒（已知问题，未完全解决）

登录能过之后，可能卡在短信双重验证码：输对了也说不对。排查顺序：

1. **只用最新一条验证码**：每发起一次新登录，之前收到的码全部作废。
2. 如果 iPhone 本机弹出受信任设备验证码，用弹窗那个，不要用短信的。
3. 设置 → 通用 → 日期与时间 → **自动设置打开**（时钟有偏差时，对的码也会被判错）。
4. 6 位数字**手动输入**，不粘贴、不带空格。
5. 不要连续反复试，有锁号风险。

现状：穿搭 App 那次按上面处理后仍未完全解决，已先搁置。**兜底办法**：用 iloader 重新线装一次 IPA，同样能刷新 7 天签名，不依赖 SideStore 登录。

## 6. 时间节点

- 签名到期日 = 安装日 + 7 天；**提前 1 天**提醒刷新（SideStore 刷新或重装新版都行，重装新版从安装日起重新算 7 天）。
- artifact 保留 14 天；下载不到就重新 Run workflow。

## 7. 故障速查

| 现象 | 处理 |
|---|---|
| 构建不启动，报 payments failed / spending limit | 私有仓库额度问题 → 仓库改公开（先确认无敏感内容） |
| App 点开闪退 / 打不开 | 大概率签名过期 → SideStore 刷新或重装 IPA，不要卸载 |
| SideStore 登录 -45063 / 401 | 按第 4 节重置 anisette |
| 短信验证码一直不对 | 按第 5 节；仍不行用 iloader 线装兜底 |
| iloader 登录 403 | 换另一个自己的 Apple ID 签名，之后固定用它 |
| 装完提示「未受信任的开发者」 | 设置 → 通用 → VPN 与设备管理 → 信任该证书 |
| 找不到开发者模式开关 | 先用 iloader 线装一次 App，该选项就会出现在 设置 → 隐私与安全性 里 |
