<div align="center">

<img src="assets/app_icon.png" width="96" alt="Plana App for Windows">

# Plana App for Windows

**面向 Windows 的 AI 绘图工作台**

在灵感工坊里构思画面，让 AI 助手写提示词，再送到画布生成图片。打开图库，随时回看作品和生成参数。

[![License](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)
[![Windows](https://img.shields.io/badge/Windows-x64-3572A5)](#下载与安装)
[![Status](https://img.shields.io/badge/状态-v1.2.6--windows.74-6A5ACD)](#项目状态)
[![Flutter](https://img.shields.io/badge/built%20with-Flutter-02569B?logo=flutter&logoColor=white)](https://flutter.dev)

[下载与安装](#下载与安装) · [界面预览](#界面预览) · [灵感工坊](#灵感工坊) · [桌面版亮点](#桌面版亮点) · [更新日志](CHANGELOG.md) · [来源与致谢](#来源与致谢) · [贡献者](#贡献者) · [问题反馈](#反馈与上游) · [上游项目](https://github.com/mc5024/Plana-App)

</div>

## 项目状态

这是 [Plana App](https://github.com/mc5024/Plana-App) 的非官方 Windows 桌面版。项目已选择性同步上游至 v1.2.6，整合了 [shenghuo2 的桌面改进](https://github.com/shenghuo2/Plana-App-Desktop)和 [Kusakiya-Koimu 设计的灵感工坊](https://github.com/Kusakiya-Koimu/Plana-App-for-windows)。

最新正式版为 **1.2.6-windows.74（构建 94）**。[下载中文安装包](https://github.com/LiangXia979/Plana-App-for-windows/releases/download/v1.2.6-windows.74/Plana-Windows-1.2.6-windows.74-x64-build94-setup.exe) · [下载便携 ZIP](https://github.com/LiangXia979/Plana-App-for-windows/releases/download/v1.2.6-windows.74/Plana-Windows-1.2.6-windows.74-x64-build94.zip) · [校验清单](https://github.com/LiangXia979/Plana-App-for-windows/releases/download/v1.2.6-windows.74/Plana-Windows-1.2.6-windows.74-x64-build94-SHA256.txt) · [更新说明](https://github.com/LiangXia979/Plana-App-for-windows/releases/tag/v1.2.6-windows.74)

- `main` 与 `Plana-app-for-windows`：Windows 桌面源码；已发布版本对应的源码以 Release 标签为准。
- [`plana-app-gallery-optimization`](https://github.com/LiangXia979/Plana-App-for-windows/tree/plana-app-gallery-optimization)：图库优化分支。
- Android 原版介绍与下载请前往[上游仓库](https://github.com/mc5024/Plana-App)。

## 本次更新 · windows.74

- 在助手里点「问 Plana」，可查功能用法、找设置或在本机识别界面截图。普通对话仍会自动判断是否查手册。
- 支持在独立窗口编辑提示词，重绘时按住鼠标中键拖动画面。图库分组、快捷键和存储管理也有改进。
- 新增 Grok 接口和可选的 Google Antigravity 接入。Antigravity 仍在测试，默认关闭。
- 崩溃、性能与助手查询统计均默认关闭。单条回答可以主动反馈，默认不附问答，发送前可以预览。[完整更新说明](CHANGELOG.md)

## 灵感工坊

首次使用可选择内置素材库或导入已有的 Idea 库。内置 **48 个分类、43 套抽取规则、6 套委托模板和 71,354 条已审核素材**（其中 5,209 条为常用精选），支持按用途、人数和角色调整候选范围。

- 用**手动抽取**搭配素材，锁定喜欢的角色或元素后重抽其余部分。也可以为单张卡选入素材，编辑委托后发给 AI 助手。「成套穿搭」可抽整套搭配，「服装参考」与限制题材规则需主动选择。
- 用**星座牌**构思画面，可随机选择原创角色（OC）、指定角色或不使用 OC。翻牌后可以只对一张牌「再构思」，保留氛围、锁定素材或换人重抽。比较新旧两版，预览写词委托，再将提示词填入画布。
- **升级会保留已有的素材、收藏和抽取规则**。内置库只在首次建库时使用。详见[工坊说明](windows/workshop/README.md)。

## 下载与安装

在 [windows.74 发布页](https://github.com/LiangXia979/Plana-App-for-windows/releases/tag/v1.2.6-windows.74) 选择与使用方式匹配的文件。

- 常规安装请选择以 `-setup.exe` 结尾的中文安装包。
- 便携版请完整解压 `.zip`，再运行主程序。
- 下载 `-SHA256.txt` 可核对安装包或便携版的完整性。

升级前请关闭旧版。作品自动保存到程序旁的 `output` 文件夹，卸载保留个人数据。发布包不附带个人账号、API/Bot/Web 授权、提示词草稿或私人 tag 库，首次使用请自行配置。当前安装包未进行代码签名。

开发与打包说明见 [Windows 使用说明](WINDOWS-README.md)。

## 桌面版亮点

以下为 **windows.74** 的主要桌面功能。

- **三栏桌面工作台与多画布**：左右侧栏与底部历史栏可折叠并记住宽度；多画布独立保存提示词、分区、角色、参考图、LoRA、底图与参数；支持全屏三栏提示词工作台、语义折叠块、拼音快插以及跨应用原生复制／拖出／粘贴图片。
- **灵感工坊（独立页 + 创作侧栏）**：内置 7.1 万+ 已审核素材库与 43 套抽取规则，提供纯本地「手动抽取」与 AI 辅助「星座牌」构思，并可在创作页右侧栏边抽灵感边实时写入当前画布。
- **NAI V5 特性与图像工具**：支持 V5 Full Medium／High 快捷切换、按画布独立开启「透明背景」与精确参考（角色／风格／服装）；内置独立入口的图生图放大、2× 超分辨率、1–9999 张循环生成、导演工具（云端转换 + 本机像素对齐）及双图并排比对。
- **图库、临时图库与元数据模板**：支持自定义图库分组与拖动排序、可配置保留时长的回收站、画布专属临时图库（整批转入或 ZIP 打包）；工具箱内置单张／批量图片元数据处理器与多套命名导出模板，并与图库保存／复制／拖出共用。
- **本地角色、外部 OC 库与法典**：灵感库支持本地角色管理、自定义分类、公共库与外部 OC 库（网址／本地 JSON）批量标签收藏及黑名单屏蔽；创作侧栏与灵感页内置法典图鉴，支持面包屑下钻筛选、悬停预览与随机灵感。
- **AI 助手与多接口管理**：内置六份提示词规则与分块导入设置，支持多图附件、历史选图、临时聊天、鱼眼刻度目录与「自动停用上一分区」；支持官方／Bot／第三方 OpenAI 格式绘图接口，以及 ChatGPT 订阅工作区、DeepSeek / OpenRouter 额度查询。
- 支持 **Google 云端硬盘加密备份**、增量合并和本地导入导出。可用本机 OCR 从截图识别代理地址。「我的 → 关于 Plana」提供更新日志、离线使用手册和诊断报告。手册共 9 组 44 篇，包含灵感工坊的 4 篇操作指南。

## 界面预览

以下截图基于 **v1.2.6-windows.71** 使用隔离示例数据渲染，展示 Windows 桌面端的主要界面布局。

### 创作工作台与侧栏工坊

左侧管理多画布、提示词与生成参数，中间查看画布、导演工具与历史缩略图，右侧随时切换 AI 助手、灵感、法典与灵感工坊。

![Windows 创作工作台：多画布、提示词、画布与侧栏灵感工坊同屏](screenshots/windows/workspace.png)

### 灵感工坊 · 星座牌

支持纯本地「手动抽取」与 AI 辅助「星座牌」构思，13 张 Q 版插画封面同批不重复，翻牌后可单独再构思、写词前预览并一键写入画布。

![Windows 灵感工坊：三张星座牌插画封面与抽牌记录](screenshots/windows/workshop.png)

### 图库与作品详情

按图库与分组整理作品，结合日期、模型与收藏筛选；打开大图即可查看尺寸、种子、完整提示词并一键导入创作或放大重绘。

![Windows 图库：大图预览与作品信息](screenshots/windows/gallery.png)

### AI 助手

在独立页面或创作侧栏整理绘图想法、置顶或开启临时聊天，将生成的提示词一键导入创作页；支持多图附件、历史选图、粘贴图片与鱼眼刻度定位。

![Windows AI 助手：会话列表、演示对话与提示词提案](screenshots/windows/assistant.png)

## 历史版本更新

更详细的逐版记录与技术说明见 [CHANGELOG.md](CHANGELOG.md) 和 [Windows 使用说明](WINDOWS-README.md)。

<details>
<summary>展开历史版本更新摘要（windows.72 → windows.47）</summary>

### windows.72
- 安装版和便携版都内置了工坊需要的 Python 和 Node.js。完整解压后保留主程序旁的 `tools` 文件夹，即可离线手动抽取。
- 手动抽取和星座牌支持本地库、公共库和外部库。可以跟随 AI 助手的选择，也可为两种抽取分别设置范围和顺序。
- 星座牌增加星轨动画、可调整的 Token 预算，以及保存多角色场景的「存为灵感库」。停止后可直接重新抽牌。
- 外部角色库优先读取可见卡片，大图库限制同时读取的原图。改进钱包、回收站和法典详情的桌面布局。
- 补充 AI 自动化使用须知和工坊中断恢复，诊断报告可查看连接失败与恢复经过。[完整更新说明](CHANGELOG.md)

### windows.69
图库支持分组与拖动排序。公共库和外部库可批量打标签或收藏。可在「我的」设置回收站保留时长、紧凑比例预设和自定义元数据导出模板。助手支持切换工作区并查看订阅额度。本批还修复了双参考图闪退、账号额度显示和中文补全等问题。

### windows.66
1. Google 云端硬盘支持合并手机与电脑的灵感、Vibe，以及可选的加密备份和离线恢复。
2. 四款 NAI 模型各自记住提示词预设；快捷灵感支持跨分类挑选，提示词可按需自动成块，权重面板可固定到侧栏。
3. 灵感库新增桌面类别管理、按来源屏蔽角色及作者、两种分类栏和扩展主题色；临时图库支持整批打包或多选处理。
4. 可一键导出当前或最近会话的故障报告，在存储管理中清理历史日志。

### windows.65
- 每张画布可独立切换临时图库，支持转入标准图库、按画布打包 ZIP 及退出保留最近图片。
- 全屏三栏工作台支持正负提示词对照、角色站位、块权重、拼音快插和 Ctrl 追加拖选；六步桌面引导与 36 篇离线手册上线。

### windows.64
- 新增「工具箱 → 图片比对」双图并排核对参数；NAI 5 Full / Curated 支持精确参考；支持外部 OC 库（网址／本地 JSON）与 ChatGPT 订阅工作区管理。

### windows.63
- AI 助手内置六份规则，支持普通／语义分块／轻量分块与多接口管理；灵感与法典支持画风分组和随机抽选；工具箱支持恢复上次元数据编辑；离线使用手册与日志诊断上线。

### windows.62
- 提示词块单击检视／双击拆块；法典悬停预览与随机灵感；Google 云端硬盘备份与恢复；统一图库 PNG／JPG／WebP 保存。

### windows.61
- 左右侧栏与底部历史栏可折叠并记住宽度；创作侧栏新增法典入口；AI 助手新增临时聊天、置顶与鱼眼刻度目录；新增导演工具（云端转换 + 本机像素对齐）。

### windows.60
- 支持 Windows 跨应用图片复制与原生拖出；图片提示词导入支持完全覆盖／额外添加／替换主体；新增循环生成 1–9999 张、第三方 OpenAI 格式中转绘图、五种浮卡配色与多语言创作参数。

### windows.59
- 选择性适配上游 v1.2.2：新增独立网络与本机代理设置（支持截图本机 OCR 识别）、预生成离线补全索引、图库回收站、多画布参考图与历史、自定义灵感类别与钱包流水。

### windows.47 → windows.57
- 完成多画布与工作台迁移、提示词分区与卡片边缘自动滚动、V5 Full Medium／High 生成档位、跨应用剪贴板粘贴、存储恢复与后台生成跟随等桌面核心能力，并选择性同步上游 v1.2.1 与 Desktop 分支稳定性修复。详见 [Windows 使用说明](WINDOWS-README.md#版本改动)。

</details>

## 账号与使用

- 查操作时可点「问 Plana」。此时附带的界面截图只在本机识别。普通对话中的图片可能发送给所选模型。
- Google 云盘备份可从「我的 → 备份与导入」打开系统浏览器授权。Google Antigravity 是单独的可选测试功能，通过本机官方 agy 连接。两者分别登录。

绘图需使用者自行配置 NovelAI 等相应服务；AI 助手需自行配置可用接口或相应服务授权。
发布包不附带开发者的 API 密钥、Web／Bot 授权、会话 Cookie 或个人图库。

## 反馈与上游

「我的 → 关于 Plana → 帮助改进 Plana（可选）」里的三项统计默认关闭，可先预览待发送的计数。反馈单条回答时，打开助手回复的「… → 反馈这条回答」，默认不附带问答。主动勾选后，可在发送前删改并确认。临时聊天没有此入口。

反馈 Windows 版问题时，请注明版本号、复现步骤和出错时间。可在「我的 → 关于 Plana → 日志诊断」选择对应会话，导出诊断报告。分享截图或报告前，请遮挡账号、密钥和私人内容。

本项目保留上游的开源许可与第三方声明。原版功能、Android 构建说明及原作者维护的版本见 [mc5024/Plana-App](https://github.com/mc5024/Plana-App)。

## 来源与致谢

### 项目来源与下游协作

- [mc5024/Plana-App](https://github.com/mc5024/Plana-App)：原版应用与 Android 上游，提供核心绘图、提示词、图库及助手基础；本分支持续选择性适配其功能与修复至 v1.2.6。
- [shenghuo2/Plana-App-Desktop](https://github.com/shenghuo2/Plana-App-Desktop)：基于 Windows 重构版衍生的桌面项目；分批选择性同步其多画布、提示词分区、编辑器、助手、账号调度与图库缓存等稳定性改进。
- [Kusakiya-Koimu/Plana-App-for-windows](https://github.com/Kusakiya-Koimu/Plana-App-for-windows) 的作者 Kusakiya-Koimu 负责 **「灵感工坊」的整体设计与核心实现**（手动抽取、内置素材库与抽取规则、星座牌构思／随机 OC／再构思／写词前预览），还贡献了本地角色管理、透明背景以及画布和图库改进（[PR #2](https://github.com/LiangXia979/Plana-App-for-windows/pull/2)、[PR #3](https://github.com/LiangXia979/Plana-App-for-windows/pull/3)）。后续的 [PR #4](https://github.com/LiangXia979/Plana-App-for-windows/pull/4) 优化了星座牌的构思筛选、同批去重、人物互动和中文委托。本仓库在此基础上改进了桌面交互，并将精简版工坊嵌入创作页右侧边栏。
- [LiangXia979/Plana-App-for-windows](https://github.com/LiangXia979/Plana-App-for-windows)：Windows 桌面重构、前端交互与侧栏工坊整合、图库优化与 Windows 安装包维护。

### 美术与插画致谢

- **勿听勿视勿语**（群友）：绘制并提供「灵感工坊 · 星座牌」使用的 13 张 Q 版插画封面（`assets/workshop/covers/`）；同时感谢 **比奇鲍社区** 各位 OC 作者对卡面出镜角色形象的支持。
- 上述插画及出镜角色形象的版权均归各自原作者所有，仅授权本项目展示使用，不在 GPL-3.0 开源代码许可范围内。

下方保留数据、模型及开源库的来源；随包分发内容的许可见 [第三方声明](THIRD_PARTY_NOTICES.md)。

## 贡献者

感谢原项目、桌面衍生项目、下游协作者、社区画师及本分支的贡献。这里同时列出上游历史中记录的 AI 编程辅助署名。

| 贡献者 | 贡献与来源 |
| --- | --- |
| <a href="https://github.com/mc5024"><img src="https://avatars.githubusercontent.com/u/79186657?v=4" width="48" alt="mc5024 的头像"></a> [mc5024 · Sora Light](https://github.com/mc5024) | 原版 Plana App 作者与核心功能维护 |
| <a href="https://github.com/claude"><img src="https://avatars.githubusercontent.com/u/81847?v=4" width="48" alt="Claude 的头像"></a> [claude · Claude](https://github.com/claude) | AI 编程辅助；沿用上游历史提交中的 Claude 协作署名 |
| <a href="https://github.com/shenghuo2"><img src="https://avatars.githubusercontent.com/u/69127301?v=4" width="48" alt="shenghuo2 的头像"></a> [shenghuo2](https://github.com/shenghuo2) | Desktop 衍生项目的桌面功能、交互与稳定性改进 |
| <a href="https://github.com/Kusakiya-Koimu"><img src="https://github.com/Kusakiya-Koimu.png?size=96" width="48" alt="Kusakiya-Koimu 的头像"></a> [Kusakiya-Koimu](https://github.com/Kusakiya-Koimu) | 灵感工坊整体设计与内置素材库、星座牌构思／再构思、本地角色管理、透明背景及画布／图库改进（[下游仓库](https://github.com/Kusakiya-Koimu/Plana-App-for-windows)） |
| <a href="https://github.com/LiangXia979"><img src="https://avatars.githubusercontent.com/u/218984904?v=4" width="48" alt="LiangXia979 的头像"></a> [LiangXia979](https://github.com/LiangXia979) | Windows 重构、前端与侧栏工坊整合、图库优化与发布维护 |

> 特别鸣谢群友 **勿听勿视勿语** 为星座牌绘制 13 张 Q 版插画封面，以及 **比奇鲍社区** 各位 OC 作者的支持。

提交历史保留原作者及已有共同作者署名；GitHub 侧栏的 Contributors 由平台按提交记录统计，可能与这里列出的项目贡献范围不同。

## 数据与开源组件致谢

### 数据与上游

| 来源 | 用途 |
|---|---|
| [Danbooru](https://danbooru.donmai.us/) | 标签体系与别名数据 |
| [Auto-NovelAI-Refactor](https://github.com/zhulinyv/Auto-NovelAI-Refactor) · zhulinyv | 离线补全词库（`assets/danbooru.tsv`，随包分发）的标签表、热度、类目与中文译名，取自其 `danbooru_tags_full_zh.csv`（GPL-3.0） |
| [DanbooruSearchOnline](https://github.com/SuzumiyaAkizuki/DanbooruSearchOnline) · SuzumiyaAkizuki | 增强补全的在线中文搜词、译名与一句话简介 |
| [quicktagcloud](https://novelai.quicktagcloud.com/) | 法典图鉴的全部数据（词条 / 画师串 / 合集 / 例图）。只读接入，数据不随包分发，本应用不修改也不发布法典内容，所有内容归原作者所有 |
| Aaalice NAI Launcher · NAI Launcher Contributors | 灵感工坊素材引擎、抽牌流程及本地 OC 负面词解析与立绘构图词参考来源（MIT，见 [第三方声明](THIRD_PARTY_NOTICES.md#aaalice-nai-launcher)） |
| Ma Shan Zheng | 灵感工坊星座牌面字体（SIL Open Font License，见 `assets/workshop/OFL.txt`） |
| [@huggingface/tokenizers](https://github.com/huggingface/tokenizers) | T5 分词器移植的参照实现 |
| [anime_censor_detection](https://huggingface.co/deepghs/anime_censor_detection) · deepghs | 自动打码的检测模型（`assets/models/censor_n.ort`，随包分发），即其 `censor_detect_v1.0_n`，本项目只做了格式转换与量化（MIT） |
| [NovelAI](https://novelai.net/) · Anlatan | 图像生成服务本身 |

第三方内容的版权归其各自作者所有；其中随包分发的部分（标签库、T5 词表、打码模型、字体与插画声明）见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，其余仅作运行时索引与调用。

### 开源库

由 [Flutter](https://flutter.dev)（BSD-3-Clause, © The Flutter Authors）构建，并使用：

- **状态与界面** — [flutter_riverpod](https://pub.dev/packages/flutter_riverpod) ·
  [animations](https://pub.dev/packages/animations) ·
  [material_color_utilities](https://pub.dev/packages/material_color_utilities)
- **网络与编解码** — [http](https://pub.dev/packages/http) ·
  [archive](https://pub.dev/packages/archive) ·
  [msgpack_dart](https://pub.dev/packages/msgpack_dart) ·
  [image](https://pub.dev/packages/image) ·
  [crypto](https://pub.dev/packages/crypto) ·
  [cryptography](https://pub.dev/packages/cryptography)（Blake2b + Argon2id，账号密码登录靠它） ·
  [unorm_dart](https://pub.dev/packages/unorm_dart)
- **平台能力** — [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) ·
  [photo_manager](https://pub.dev/packages/photo_manager) ·
  [photo_manager_image_provider](https://pub.dev/packages/photo_manager_image_provider) ·
  [path_provider](https://pub.dev/packages/path_provider) ·
  [gal](https://pub.dev/packages/gal) ·
  [file_picker](https://pub.dev/packages/file_picker) ·
  [url_launcher](https://pub.dev/packages/url_launcher) ·
  [share_plus](https://pub.dev/packages/share_plus)
- **构建期** — [flutter_lints](https://pub.dev/packages/flutter_lints) ·
  [flutter_launcher_icons](https://pub.dev/packages/flutter_launcher_icons)

以上均为宽松许可（BSD / MIT / Apache-2.0），逐包清单见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)；应用内「关于 → 开源许可」亦有完整入口。

## 许可

Copyright (C) 2026 Sora_Light

本项目以 GPL-3.0 发布，全文见 [LICENSE](LICENSE)。分发修改版（含打包为安装包或便携包分发）
须同样以 GPL-3.0 开源；本程序不作任何担保。

第三方内容及星座牌封面插画等美术资源不在本许可范围内，版权归各自作者所有，详见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 免责声明

本项目为非官方的第三方客户端，与 NovelAI (Anlatan) 无关联。用户需自行遵守
NovelAI 的服务条款。因使用本应用导致的账号问题、内容问题及任何其他后果，
均由用户自行承担。
