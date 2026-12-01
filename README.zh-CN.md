# photo-tidy（中文说明）

**让 Mac 学会你眼中的“废片”，然后帮你整理剩下的照片。**

photo-tidy 会看你已经放进“待删除”相册的照片，学习你自己的标准（模糊、全黑、口袋/地板/手指挡镜头之类的误拍、连拍重复、没用的截图），再把新照片分到两个相册：

- **待删除相册**：很有把握的废片
- **待确认相册**：少数拿不准的，留给你看一眼

**它从不删除任何东西**，只是把照片“添加”到相册，删不删由你自己决定。视频一律跳过。所有计算都在本地完成，照片不会离开你的 Mac。

## 安装

```bash
cd photo-tidy
python3 -m venv .venv && source .venv/bin/activate
pip install -e ".[mac]"
```

终端需要开启 **完全磁盘访问权限**（系统设置 → 隐私与安全性），开启后重启终端。

### 配置相册名

把 [`examples/config.toml`](examples/config.toml) 复制到 `~/.photo-tidy/config.toml`。示例里已经填好了：

- `delete_album = "待删除照片 2"`
- `delete_prefix = "待删除照片"`（所有以这个开头的相册都会用来训练）
- `review_album = "待确认"`

## 使用

```bash
source .venv/bin/activate

# 1. 训练，并打印准确率、各条保留规则有没有冲突
photo-tidy train

# 2. 试运行（不改任何东西），生成预览页面
photo-tidy predict --since 2024-08-25 --until 2024-11-01
open ~/.photo-tidy/report.html

# 3. 满意后真正加进相册（第一次会问是否允许控制“照片”）
photo-tidy apply
```

训练后也建议打开 `~/.photo-tidy/train_errors.html`，里面是模型和你以前判断不一致的照片，调规则时最有用。

## 越用越准

1. 看完「待确认」：真正要删的拖进「待删除照片 2」，然后删除「待确认」这个相册（只删相册，不删照片）。
2. 「待删除照片 2」里有误判的，直接从相册里移除。
3. 把新整理好的时间段也纳入训练：`photo-tidy train --train-until 2024-11-01`

## 常用参数

- `train --precision 0.98`：更保守，自动加入的更少但更准
- `train --disable-rule saved_image`：不再一律保留“保存的图片”（如果训练报告提示这条规则和你以前的做法冲突）
- `predict --threshold 0.9`：这一次手动指定自动加入的阈值
- `apply --no-review`：只添加有把握的，不建「待确认」
