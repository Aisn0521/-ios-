# DataBridge — iOS 侧载数据采集 App

在 iPhone 本机采集健康、运动、相册、通讯录、日历/提醒、设备状态与位置数据，
生成一个 JSON 文件，通过系统分享面板发给 WorkBuddy 对话，由 AI 读取分析。

- 纯本地生成，**不联网上传**，除定位反查地址外无网络请求
- 不依赖任何第三方库，只用系统框架：HealthKit / CoreMotion / Photos / Contacts / EventKit / CoreLocation / Network

## 目录

```
DataBridge.xcodeproj/        Xcode 工程（含共享 scheme）
DataBridge/
  DataBridgeApp.swift        入口
  ContentView.swift          界面
  AppModel.swift             采集编排 + JSON 导出
  Util.swift                 ResumeGuard / ISO 时间 / 舍入
  HealthCollector.swift      HealthKit：步数、心率、HRV、睡眠、训练、体重等
  MotionCollector.swift      CoreMotion：步数、活动类型
  PhotoCollector.swift       Photos：元数据 + EXIF + 可选缩略图
  ContactCollector.swift     Contacts：姓名/电话/邮箱
  CalendarCollector.swift    EventKit：日程 + 未完成提醒
  DeviceCollector.swift      设备状态：电量、存储、网络、屏幕、热状态
  LocationCollector.swift    CoreLocation：坐标 + 逆地理编码
  Info.plist                 权限说明（所有 UsageDescription 已填）
  DataBridge.entitlements    com.apple.developer.healthkit
.github/workflows/build.yml  macOS 云端构建 → 未签名 ipa（Artifact）
```

## 一、云端构建（无需 Mac）

推送到 GitHub 的 `main` 分支后自动触发，也可在 Actions 页手动 `Run workflow`。

1. 打开仓库 `Aisn0521/-ios-` 的 **Actions** → `Build unsigned IPA` → 最近一次运行
2. 页面底部 **Artifacts** 下载 `DataBridge-unsigned-ipa-macos-15-intel`（zip；arm64 runner 排队紧张时用 intel 这个）
3. 解压得到 `DataBridge-unsigned.ipa`

> workflow 同时跑 `macos-15-intel` 和 `macos-latest` 两个 runner，任一成功即可；
> macOS runner 免费额度排队可能较久，失败时先看注解是不是 `not acquired by Runner`（排队超时），重跑即可。

若构建失败：下载 `build-log` artifact，把里面的报错贴回对话即可修。

## 二、自行签名安装

任选其一，都需要你自己的 Apple ID（免费 Personal Team 即可）：

### 方式 A：Sideloadly / Feather / ESign（无需 Mac）

1. 把 `DataBridge-unsigned.ipa` 和 iPhone 连到电脑（或用设备端签名工具）
2. 填入 Apple ID，开始签名安装
3. 手机上「设置 → 通用 → VPN 与设备管理」信任开发者证书
4. 首次打开后按提示逐项授权

> 注意：免费账号签名 **7 天过期**，到期重新签一次即可，已导出的数据不受影响。
> HealthKit 依赖 `com.apple.developer.healthkit` entitlement。若签名工具没有把它注入进去，
> 健康页会返回空；此时请用方式 B，或在签名工具里手动开启 HealthKit 能力，或确认所选描述文件包含 HealthKit。

### 方式 B：Xcode 直接跑（最稳，需 Mac）

1. 用 Xcode 打开 `DataBridge.xcodeproj`
2. Target → Signing & Capabilities → Team 选你的 Apple ID（Personal Team）
3. 如果 `Signing & Capabilities` 里没有 HealthKit，点 `+ Capability` 加上
4. Bundle Identifier 改成你自己的唯一值，例如 `com.yourname.databridge`
5. 数据线连 iPhone，选真机运行；首次需在手机上打开「开发者模式」

## 三、使用流程

1. 选时间范围（7 / 30 / 90 天），需要图片就打开「附带相册缩略图」
2. 点「采集全部」→ 依次弹权限（健康、运动、相册、通讯录、日历、提醒、定位），逐项允许
3. 点「导出并分享 JSON」→ 分享面板选 **WorkBuddy**，或「存储到文件」再拖进对话
4. 回到对话，让我读这份 JSON 即可

JSON 顶层结构：

```json
{
  "schema": "databridge.v1",
  "generatedAt": "2026-12-29T01:30:00Z",
  "rangeDays": 7,
  "timeZone": "Asia/Shanghai",
  "health": { "metrics": { "HKQuantityTypeIdentifierStepCount": { "count": 0, "sum": 0, "avg": 0, "daily": [] }, "sleep": {}, "workouts": {} } },
  "motion": { "steps": 0, "dailySteps": [], "activitySegments": {} },
  "photos": { "items": [{ "createdAt": "", "exif": {} }], "thumbnails": [] },
  "contacts": { "total": 0, "contacts": [] },
  "calendar": { "events": [], "reminders": [] },
  "device": { "model": "", "batteryLevel": 0, "network": "" },
  "location": { "latitude": 0, "longitude": 0, "locality": "" }
}
```

某一项失败时该节点为 `{ "error": "原因" }`，不影响其他项。

## 四、已知边界

- 屏幕时间 / App 使用明细：需付费账号的 FamilyControls 能力，未接入
- 短信、邮件、通话记录、其他 App 数据：iOS 不开放
- 健康数据为「只读」；部分类型健康内无数据时该节点直接缺省
- 免费签名限制：7 天过期、单机最多 3 个 App、10 个 App ID
