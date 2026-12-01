# photo-tidy（中文说明）

[![PyPI](https://img.shields.io/pypi/v/photo-tidy)](https://pypi.org/project/photo-tidy/)
[![CI](https://github.com/WuXiang31/photo-tidy/actions/workflows/ci.yml/badge.svg)](https://github.com/WuXiang31/photo-tidy/actions/workflows/ci.yml)
[![Python](https://img.shields.io/pypi/pyversions/photo-tidy)](https://pypi.org/project/photo-tidy/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](https://github.com/WuXiang31/photo-tidy/blob/main/LICENSE)
[![macOS](https://img.shields.io/badge/platform-macOS-lightgrey)](#)

**让 Mac 学会你眼中的“废片”，然后帮你整理剩下的照片。**

photo-tidy 会看你已经放进 **To Delete** 相册的照片，学习你自己的标准（模糊、全黑、口袋/地板/手指挡镜头之类的误拍、连拍重复、没用的截图），再把新照片里可能是废片的挑出来给你确认。

- **从不删除任何照片**，只往相册里“添加”，删不删由你决定
- **视频一律跳过**
- **全部在本地运行**，照片不会离开你的 Mac

## 快速开始

```bash
python3 -m venv ~/.photo-tidy-venv && source ~/.photo-tidy-venv/bin/activate
pip install "photo-tidy[mac]"    # 第一次运行还会下载 CLIP 模型（约 600MB）
```

（从源码安装：`git clone https://github.com/WuXiang31/photo-tidy.git && cd photo-tidy && pip install -e ".[mac]"`）

1. 给你用的终端 App 打开 **完全磁盘访问权限**（系统设置 → 隐私与安全性），然后重启终端。
2. （可选）想改相册名、阈值或保留规则，把 [`examples/config.toml`](https://github.com/WuXiang31/photo-tidy/blob/main/examples/config.toml) 复制到 `~/.photo-tidy/config.toml` 再修改。默认相册名是 **To Delete** 和 **To Review**。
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

## 安全机制

- **保留规则**：收藏、编辑过、有标题/说明、在其他相册里、有已命名人物、保存的图片（非相机拍摄、非截图）一律不会被推荐。每条都能关掉；`train` 会提示哪条规则和你以前的做法冲突。
- **连拍保底**：一组几乎一样的照片里，最好的那张一定保留。
- **删了也不会忘**：「最近删除」里的照片算作废片，所有废片都会记在 `~/.photo-tidy/history.sqlite`，清空废纸篓后模型照样记得。
- **防止用旧结果**：模型重新训练过、或者这次预测已经加过相册时，`apply` 会拒绝执行。
- **异常提醒**：如果准确度高得不正常（≥ 0.98），`train` 会警告——那通常说明有照片内容以外的信息泄露了答案。

## 命令一览

| 命令 | 作用 |
|---|---|
| `photo-tidy run` | 日常流程：收尾上次 → 学习 → 给新照片打分 → 放进 To Review |
| `photo-tidy train` | 训练并输出报告（准确度、规则冲突、每月准确度） |
| `photo-tidy predict [--since 日期] [--until 日期]` | 给一段时间打分，生成 `~/.photo-tidy/report.html`，不改动任何东西 |
| `photo-tidy apply [--review-only] [--min-prob 0.7]` | 把最近一次预测加进相册 |
| `photo-tidy suspects` | 把模型认为你**漏掉**的废片放进 To Review——提升准确度最快的办法 |

## 怎么看训练报告

- **average precision（平均精度）**：越接近 1 越好。要和每月的废片比例比——瞎猜的分数大约等于废片比例。
- **某个月分数特别低**：通常是那个月的删除标准不一样（比如删了很多画质正常、只是不想要的照片），或者那个月其实没仔细整理过。
- **规则冲突**（`← conflicts with your past choices`）：你经常删除被这条规则保护的照片，可以考虑关掉它。
- `train_errors.html`：模型和你判断不一致的照片。“模型说是废片但你留下了”的那一栏里，很多其实是你漏掉的，用 `photo-tidy suspects` 可以直接在「照片」里处理。

## 常见问题

| 现象 | 解决 |
|---|---|
| `Could not get path to photo library database` | 给终端开「完全磁盘访问权限」并重启终端；或在配置里写 `library = "…/X.photoslibrary"` |
| `Not authorised to send Apple events to Photos (-1743)` | 在同一个终端里运行 `tccutil reset AppleEvents "$__CFBundleIdentifier"`，再运行 `osascript -e 'tell application "Photos" to count albums'`，弹窗点「好」 |
| 照片 App 弹窗问是否添加 | 正常现象，每次 `apply` 只会弹一次，点 Apply |
| 拍的电影画面、屏幕照片总被推荐 | 把它们放进一个单独的相册（在其他相册里的照片会被保留） |
| 想清理某个旅行相册里的废片 | `photo-tidy predict --since … --until … --disable-rule in_other_album` |
