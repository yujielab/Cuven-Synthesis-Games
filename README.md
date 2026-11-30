# 吉伊卡哇大合成

原生 iOS 物理合成游戏（SwiftUI + SpriteKit，iOS 26+，用 Xcode 27.2 / iOS 27.2 SDK 构建），支持普通 iPhone 与 iPhone Duo（内屏横屏、折叠/展开不中断）。

- **单人经典**：同色合成，连锁越长分越高，一直玩到罐子满；中途退出会自动存档。
- **每日挑战**：每天全员同一副牌，记录当日最高分和连续挑战天数。
- **人机对战 / 联机对战「合成占领」**：两人轮流往同一个罐子投放（当前和下一只二选一），你回合里的合成都归你，投满 30 次后分数高的赢。
- 九个角色技能、彩虹泡泡、主角救场能量条、除草检定段位、图鉴与战利品、联机表情。
- **3D 图鉴**：收录的每只角色都能在图鉴里拖动转一转、轻点让它跳起来。其中 9 只是随游戏提供的精雕模型，另外 27 只由 `tools/rebuild_models.py` 根据角色图片重建成毛绒公仔风格；主页的三位主角和胜利结算卡上的主角也是 3D 的。
- **AR 摆件**：点「放到桌上看看」，用 AR 把收录的角色按真实大小（约 18 cm）放到你的桌上。
- 每套角色专属的程序合成音色与循环背景音乐（合成音永远和背景音乐同调），可分别开关音效、音乐、震动。
- 色弱友好的等级数字、温柔模式、新手引导。

完整规则见 [docs/GAME_DESIGN.md](docs/GAME_DESIGN.md)。

## 安装测试版

1. 打开仓库的 **Releases**，下载最新 `build-N` 里的 `MergeParty.ipa`（未签名）。
2. 在电脑上用 [Sideloadly](https://sideloadly.io) 登录你的 Apple ID，把 IPA 装到 iPhone。
3. iPhone 上：设置 → 隐私与安全性 → 开发者模式 打开；设置 → 通用 → VPN 与设备管理 中信任你的 Apple ID。
4. 免费 Apple ID 安装的 App 7 天后过期，用 Sideloadly 重新安装即可（存档会保留）。

联机对战时，两台手机都需要装上 App，一人创建房间、把 4 位房间码发给对方。

## 目录

| 路径 | 内容 |
|---|---|
| `MergeCore/` | 纯 Swift 游戏核心：物理、合成、技能、单人/对战规则、电脑对手、联机协议（Linux 可测） |
| `App/` | iOS App（XcodeGen 生成工程），角色图在 `App/Resources/Characters`，3D 模型（USDZ）在 `App/Resources/Models` |
| `server/` | Cloudflare Worker + Durable Object 联机房间服务器 |
| `tools/` | 角色表生成（自动计算包住整张图的碰撞圆）、3D 模型重建、图标生成脚本 |
| `.github/workflows/ci.yml` | 测试 + 在 Xcode 27.2 上打包未签名 IPA 并发布到 Releases；提交信息含 `[shots]` 时再跑 iPhone / iPhone Duo 模拟器截图 |
| `tools/ci_screenshots.sh` | CI 截图脚本（启动参数 `-uiScreen solo -uiAutoplay YES` 等） |

## 开发

```bash
# 游戏核心测试（macOS 或 Linux，Swift 6.2+）
swift test --package-path MergeCore

# 平衡性模拟（电脑对电脑）
SIM=1 swift test -c release --package-path MergeCore --filter BalanceSimulation
SIM=1 swift test -c release --package-path MergeCore --filter SkillExpression

# 联机服务器
cd server && npm ci && npx wrangler dev   # 本地
BASE=http://127.0.0.1:8787 node test/e2e.mjs
npx wrangler deploy                        # 部署

# iOS 工程（macOS + Xcode 27.2）
brew install xcodegen && cd App && xcodegen generate && open MergeParty.xcodeproj
```

角色图片由玩家提供，仅供个人娱乐，不用于商业发行。音乐、音效与特效均为程序生成。
