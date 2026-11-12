# Pinyin Gloss 应用图标

图形由蓝色主对话气泡、薄荷绿副气泡和白色拼音字母“ā”组成，分别对应拼音、释义和语言交流。透明背景适配浅色与深色任务栏，使用粗笔画保证托盘尺寸的辨识度。

- 原图：`src/PinyinGloss.Desktop/Assets/PinyinGloss.png`，1254×1254，保留透明通道。
- Windows 图标：`src/PinyinGloss.Desktop/Assets/PinyinGloss.ico`，包含 16、20、24、32、40、48、64、128、256 像素九种尺寸。
- EXE 使用 ApplicationIcon；托盘从程序集嵌入资源加载同一图标，按系统小图标尺寸选择，并随运行时释放。发布不依赖工作目录或外部图标文件。
- 图形使用内置 imagegen 生成；ICO 为原图的格式转换与尺寸导出。小尺寸预览和验证证据放在 `artifacts/validation/app-icon-20261028/`。

验证结果：

| 验证 | 结果 |
| --- | --- |
| `dotnet build PinyinGloss.sln -c Release --no-restore -m:1 -p:UseSharedCompilation=false` | build.log：退出码 0、0 警告/0 错误 |
| `pwsh -NoProfile -File scripts/Publish.ps1 -BackgroundOnly -OutputDirectory artifacts/validation/app-icon-20261028/published` | 核心 99 + Windows 后台 202 = 301 通过，0 跳过、退出码 0；8 桌面项过滤，独立发布退出码 0 |
| `pwsh -NoProfile -File scripts/Publish.ps1 -BackgroundOnly` | formal-publish.log：确认主程序与 reader 全部退出后更新正式目录；301 项后台通过，发布退出码 0 |
| `Export-Icon.py` | 真正透明通道、9 个 ICO 尺寸及浅色/深色小尺寸预览核对通过 |
| 原生资源与隔离 Runtime 托盘宿主 | 16–128 像素尺寸均匹配；EXE 可提取 256×256 图标；生产托盘加载为本机 24×24，宿主 30 秒后正常退出，没有生成测试配置、启动模型或读取器 |

已视觉核对 `exe-icon-256-native.png` 和 `tray-icon-native.png`，后者来自生产 Runtime 实际使用的 HICON。Windows-MCP 持续报告 USER_CONTROL，尚未取得真实任务栏局部截图；原生资源验证不等同于完整任务栏视觉验收。正式目录与独立发布目录均已包含新图标。

正式更新前已确认 Desktop/reader 运行数量为 0，旧 Desktop EXE/DLL/PDB 保留于 `before-formal-update/`。`formal-protected-before/after.json` 核对模型、安装清单、设置和旧 ZIP 共 116 个文件的完整大小及 SHA256，全部不变；`formal-program-check.json` 核对正式 7 个程序文件与已验收独立产物完全一致，包含新 EXE 图标和托盘嵌入资源。

新版通过正式 exe 的 `--background` 启动，Desktop=24840，所属 reader=28372、CUDA llama-server=29404，实际路径均在正式目录；模型健康接口 `status=ok`，启动后设置 SHA256 仍不变。证据为 `formal-start.json` 和 `formal-running.json`。本轮没有提交或推送代码。

大图标检查使用 [Icon.ExtractIcon](https://learn.microsoft.com/en-us/dotnet/api/system.drawing.icon.extracticon?view=windowsdesktop-10.0) 从 EXE 提取。本机 .NET 的 Icon(Icon, Size) 对目录宽高为 0 的 256 像素帧会选择较小帧，不能用该结果推断 ICO 缺少 256 帧；ICO 文件本身的帧列表单独核对。辅助宿主构建和正式发布出现 NU1900，表示漏洞数据源不可达，未将其记为漏洞审计通过。

生成提示词原文：

```text
Use case: logo-brand. Asset type: one final Windows app and notification-area icon for a desktop application named Pinyin Gloss, a companion that explains Chinese pinyin candidates and translates selected text. Create ONE exceptionally crisp, simple, memorable flat icon centered on a square canvas with a genuinely transparent background. Main mark: a bold compact cobalt-blue rounded speech bubble with a short subtle tail, containing a large white lowercase Latin 'ā' (a with a straight macron), drawn as a confident rounded geometric glyph with generous stroke weight. A small mint/teal secondary speech-bubble tab peeks from behind the lower right, suggesting two languages; keep it subordinate, simple, and clearly separated from the blue silhouette. No other text, no words, no border around the canvas, no mockup, no shadows, no 3D, no thin lines, no texture. The icon should occupy roughly 84 percent of the canvas, leaving transparent breathing room. Design for legibility in the Windows system tray at 16x16 and 24x24: extremely simple silhouette, clean bold letter and macron, few large shapes, high contrast on both light and dark taskbars. Balanced, modern, friendly, professional. Use solid saturated cobalt blue, solid mint teal, and white only. Render only the single isolated finished icon, not a contact sheet or variations.
```
