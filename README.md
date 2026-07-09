# Hammerspoon Quick Notes

一个用 Hammerspoon 实现的 macOS 快捷悬浮笔记面板。按下快捷键后，会在当前鼠标所在显示器中央弹出深色悬浮框，支持查看 Apple Notes 中指定标题的备忘录，也支持切换到 `~/Documents/today.md`。

## 功能

- `⌥⌘N` 显示 / 隐藏悬浮框
- `⌥⌘1` 切换到 Apple Notes
- `⌥⌘2` 切换到 `~/Documents/today.md`
- `⌥⌘A` 向当前来源追加内容
- `⌥⌘H` 开关鼠标悬停保持显示
- `ESC` 关闭悬浮框
- 默认 2 秒自动关闭
- 鼠标在悬浮框内时可保持显示，移出后 2 秒自动关闭
- 自动读取 `~/Documents/today.md`
- `today.md` 修改后自动刷新
- Apple Notes 支持按标题关键词读取指定备忘录
- 支持写入 Apple Notes 或 `today.md`
- 支持多显示器居中显示
- 深色主题、圆角、阴影、淡入效果
- 基于 Hammerspoon Canvas，配置简单，后续方便扩展搜索、更多来源同步等能力

## 安装

1. 安装 [Hammerspoon](https://www.hammerspoon.org/)。
2. 克隆仓库：

```bash
git clone https://github.com/coderjbw/Hammerspoon-Quick-Notes.git
cd Hammerspoon-Quick-Notes
```

3. 复制配置到 Hammerspoon：

```bash
cp init.lua ~/.hammerspoon/init.lua
```

4. 打开 Hammerspoon，点击菜单栏图标，选择 `Reload Config`。

加载成功后会看到提示：`Quick Notes Loaded`。

## Apple Notes 权限

首次读取或写入备忘录时，macOS 可能会弹出自动化权限请求，请允许 Hammerspoon 控制“备忘录”。

如果没有弹窗，或读取失败，可以手动检查：

`系统设置 > 隐私与安全性 > 自动化 > Hammerspoon > 备忘录`

确保“备忘录”已勾选。

## 使用方式

默认会读取标题包含 `未来` 的 Apple Notes 备忘录。例如标题可以是：

```text
未来两周的安排
```

如果想改成别的标题关键词，编辑 `init.lua`：

```lua
local NOTE_TITLE_KEYWORD = "未来"
```

比如只读取标题包含“工作计划”的备忘录：

```lua
local NOTE_TITLE_KEYWORD = "工作计划"
```

保存后在 Hammerspoon 中 `Reload Config`。

## 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌥⌘N` | 显示 / 隐藏悬浮框 |
| `⌥⌘1` | 切换到 Apple Notes |
| `⌥⌘2` | 切换到 `~/Documents/today.md` |
| `⌥⌘A` | 向当前展示来源追加内容 |
| `⌥⌘H` | 开关鼠标悬停保持显示 |
| `ESC` | 关闭悬浮框 |

## 自定义

常用配置都在 `init.lua` 顶部：

```lua
local TODAY_FILE = HOME .. "/Documents/today.md"
local AUTO_CLOSE_TIME = 2
local NOTE_TITLE_KEYWORD = "未来"
local hoverHoldEnabled = true
```

可以修改：

- `TODAY_FILE`：Markdown 文件路径
- `AUTO_CLOSE_TIME`：自动关闭时间
- `NOTE_TITLE_KEYWORD`：Apple Notes 标题关键词
- `hoverHoldEnabled`：是否默认开启鼠标悬停保持

## 常见问题

### 读取 Apple Notes 一直失败

优先检查 macOS 自动化权限：

`系统设置 > 隐私与安全性 > 自动化 > Hammerspoon > 备忘录`

如果看不到 Hammerspoon，可以先触发一次 `⌥⌘1` 或 `⌥⌘N`，让 Hammerspoon 尝试访问备忘录，再回到系统设置里查看。

### 找不到备忘录

默认只读取标题包含 `未来` 的备忘录。请确认备忘录标题包含该关键词，或修改：

```lua
local NOTE_TITLE_KEYWORD = "未来"
```

### today.md 不显示

默认文件路径是：

```text
~/Documents/today.md
```

如果文件不存在，可以手动创建：

```bash
touch ~/Documents/today.md
```

### 写入 Apple Notes 失败

通常是自动化权限未开启，或没有找到标题匹配的备忘录。先确认权限，再确认标题关键词。

## 后续扩展方向

- 搜索当前来源内容
- 支持多个 Apple Notes 标题快速切换
- 支持指定 Notes 文件夹
- 支持更多 Markdown 样式
- 支持从日历、提醒事项、任务系统同步内容

## License

MIT
