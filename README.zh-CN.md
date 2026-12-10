# Hesti（中文说明）

[![PyPI](https://img.shields.io/pypi/v/photo-tidy)](https://pypi.org/project/photo-tidy/)
[![Python CI](https://github.com/WuXiang31/hesti/actions/workflows/ci.yml/badge.svg)](https://github.com/WuXiang31/hesti/actions/workflows/ci.yml)
[![Apple apps](https://github.com/WuXiang31/hesti/actions/workflows/apple.yml/badge.svg)](https://github.com/WuXiang31/hesti/actions/workflows/apple.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](https://github.com/WuXiang31/hesti/blob/main/LICENSE)
[![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20iOS-lightgrey)](#download)

**几分钟清掉几千张废片，不用一张一张挑。**

*名字来自希腊神话里守护炉火的女神 Hestia：古希腊人迁去新家时，只从旧炉里带走一缕火种。Hesti 也一样，在一堆相似照片里只留下最值得带走的那张。（原名 Photo Tidy；命令行工具仍叫 `photo-tidy`。）*

Hesti 有 Mac 版和 iPhone 版，会找出模糊、太暗、误拍的照片，连拍和相似照片，还有没用的截图。每组相似照片会自动留下拍得最好的那张，其余的让你快速看一眼再删。全部在你自己的设备上运行。

在我自己 17,000 张照片的图库里，它找出了 500 组相似照片；我清掉了 7,000 张，腾出了 50 GB。

**网站：** [wuxiang31.github.io/hesti](https://wuxiang31.github.io/hesti/) · [English](https://github.com/WuXiang31/hesti/blob/main/README.md)

## 下载

- **Mac**（macOS 15 或更新）：到 [Releases](https://github.com/WuXiang31/hesti/releases/tag/mac-v1.0.0) 下载 `.dmg`，把 Hesti 拖进「应用程序」。App 还没经过苹果公证，第一次打开会被拦下：打开 **系统设置 › 隐私与安全性**，点 **仍要打开**。
- **iPhone**（iOS 18 或更新）：还没上 App Store，可以用 Xcode 从源码装到自己手机上，见 [macos/README.md](macos/README.md)。
- **命令行**（Python，Mac）：`pip install "photo-tidy[mac]"`，见下面的 [命令行工具](#命令行工具)。

## 它能找出什么

| | |
|---|---|
| **相似照片** | 用感知哈希加苹果 Vision 的图像向量，把连拍和相似照片分组，按清晰度、曝光和人脸留下最好的一到三张。点任意一张可以改。 |
| **模糊或太暗** | 口袋里误拍、全黑、手指挡镜头。 |
| **没用的截图** | 超过三周的订单号、验证码、外卖和付款页面，用设备上的文字识别（中英文）和二维码识别来判断。 |
| **不确定** | 拿不准的照片：左滑保留，右滑删除。 |
| **像你删过的** | 从你保留和删除的照片里学习。在我的图库上平均精度 0.41，大约是随机的 10 倍。 |

**安全**

- 你不确认就不会删；删掉的照片会在「最近删除」里留 30 天。
- 只读小预览图，不下载原图，照片也不会离开你的设备。
- 视频一律跳过。支持 English 和简体中文，可以在 App 里切换。

**Mac 快捷键：** <kbd>空格</kbd> 放大查看鼠标所指的照片，<kbd>←</kbd> <kbd>→</kbd> 切换照片（在「不确定」里是保留／删除），<kbd>回车</kbd> 切换保留／删除，<kbd>⌘Z</kbd> 撤销。

## 怎么做的

- Swift 和 SwiftUI，只用苹果自带的框架（PhotoKit、Vision、ImageIO），App 只有几 MB。Mac 和 iPhone 共用同一套分析、规则和学习的代码。
- 测试用 Swift Testing，会画假截图来端到端检查截图规则。编译方法见 [macos/README.md](macos/README.md)。
- 用 Claude Code 开发：功能由我设计、每个改动由我检查，大部分代码由 Claude 写。

## 命令行工具

最早的 Python 版本，适合习惯用终端的人。它通过「照片」里的相册来工作，并使用 CLIP 模型。

### 快速开始

```bash
python3 -m venv ~/.photo-tidy-venv && source ~/.photo-tidy-venv/bin/activate
pip install "photo-tidy[mac]"    # 第一次运行还会下载 CLIP 模型（约 600MB）
```

（从源码安装：`git clone https://github.com/WuXiang31/hesti.git && cd hesti && pip install -e ".[mac]"`）

1. 给你用的终端 App 打开 **完全磁盘访问权限**（系统设置 → 隐私与安全性），然后重启终端。
2. （可选）想改相册名、阈值或保留规则，把 [`examples/config.toml`](https://github.com/WuXiang31/hesti/blob/main/examples/config.toml) 复制到 `~/.photo-tidy/config.toml` 再修改。默认相册名是 **To Delete** 和 **To Review**。
3. 在「照片」里建一个 **To Delete** 相册，把一段你认真整理过的时间里不要的照片拖进去（几百张就够），这是它学习的材料。
4. 运行：

```bash
photo-tidy run --since 2025-01-01     # 填你**还没整理过**的第一天
```

它会学习你的相册、给之后的照片打分，把可能的废片放进 **To Review**。你在「照片」里把真正的废片从 To Review 拖进 To Delete 就行。

**以后每次（比如每个月）只要一行：**

```bash
photo-tidy run
```

它会自动：删掉上次的 To Review 相册（照片还在图库里）→ 学习你这次的选择 → 把上次之后新拍的照片放进新的 To Review。To Delete 里的照片你随时可以 ⌘A → ⌘⌫ 删掉。

### 安全机制

- **保留规则**：收藏、编辑过、有标题/说明、在其他相册里、有已命名人物、保存的图片（非相机拍摄、非截图）一律不会被推荐。每条都能关掉；`train` 会提示哪条规则和你以前的做法冲突。
- **连拍保底**：一组几乎一样的照片里，最好的那张一定保留。
- **删了也不会忘**：「最近删除」里的照片算作废片，所有废片都会记在 `~/.photo-tidy/history.sqlite`，清空废纸篓后模型照样记得。
- **防止用旧结果**：模型重新训练过、或者这次预测已经加过相册时，`apply` 会拒绝执行。
- **异常提醒**：如果准确度高得不正常（≥ 0.98），`train` 会警告——那通常说明有照片内容以外的信息泄露了答案。

### 命令一览

| 命令 | 作用 |
|---|---|
| `photo-tidy run` | 日常流程：收尾上次 → 学习 → 给新照片打分 → 放进 To Review |
| `photo-tidy train` | 训练并输出报告（准确度、规则冲突、每月准确度） |
| `photo-tidy predict [--since 日期] [--until 日期]` | 给一段时间打分，生成 `~/.photo-tidy/report.html`，不改动任何东西 |
| `photo-tidy apply [--review-only] [--min-prob 0.7]` | 把最近一次预测加进相册 |
| `photo-tidy suspects` | 把模型认为你**漏掉**的废片放进 To Review——提升准确度最快的办法 |

### 怎么看训练报告

- **average precision（平均精度）**：越接近 1 越好。要和每月的废片比例比——瞎猜的分数大约等于废片比例。
- **某个月分数特别低**：通常是那个月的删除标准不一样（比如删了很多画质正常、只是不想要的照片），或者那个月其实没仔细整理过。
- **规则冲突**（`← conflicts with your past choices`）：你经常删除被这条规则保护的照片，可以考虑关掉它。
- `train_errors.html`：模型和你判断不一致的照片。“模型说是废片但你留下了”的那一栏里，很多其实是你漏掉的，用 `photo-tidy suspects` 可以直接在「照片」里处理。

### 常见问题

| 现象 | 解决 |
|---|---|
| `Could not get path to photo library database` | 给终端开「完全磁盘访问权限」并重启终端；或在配置里写 `library = "…/X.photoslibrary"` |
| `Not authorised to send Apple events to Photos (-1743)` | 在同一个终端里运行 `tccutil reset AppleEvents "$__CFBundleIdentifier"`，再运行 `osascript -e 'tell application "Photos" to count albums'`，弹窗点「好」 |
| 照片 App 弹窗问是否添加 | 正常现象，每次 `apply` 只会弹一次，点 Apply |
| 拍的电影画面、屏幕照片总被推荐 | 把它们放进一个单独的相册（在其他相册里的照片会被保留） |
| 想清理某个旅行相册里的废片 | `photo-tidy predict --since … --until … --disable-rule in_other_album` |

## 路线图

- [x] 原生 Mac App（SwiftUI + PhotoKit + Vision）
- [x] 命令行工具发布到 PyPI
- [x] iPhone App，朋友测试中
- [ ] TestFlight / App Store
- [ ] 视频
- [ ] 学习你在一组相似照片里更喜欢哪一张
- [ ] 可选的本地视觉语言模型，处理拿不准的照片

## 许可证

[MIT](https://github.com/WuXiang31/hesti/blob/main/LICENSE)
