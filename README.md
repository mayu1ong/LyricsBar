<p align="center">
  <img src=".github/assets/icon.png" width="160" alt="LyricsBar 图标">
</p>

<h1 align="center">LyricsBar</h1>

<p align="center">
  在 Mac 状态栏逐句显示 Apple Music 和 Spotify 正在播放的歌词。
</p>

<p align="center">
  简体中文 · <a href="README.en.md">English</a>
</p>

---

LyricsBar 常驻状态栏，显示当前歌曲正在唱的那一句，跟着播放进度切换。点一下打开小面板，可以看封面、进度和控制播放。

> [!NOTE]
> **翻译只提供中文。** 除了原文歌词，LyricsBar 可以在有翻译时显示中文翻译（来自网易云音乐），不提供其他语言的翻译。App 界面也是中文。

## 功能

- **逐句歌词**：固定宽度显示；放不下的句子按演唱速度滚动，在下一句开始前滚完。
- **三种显示模式**：原文、翻译、翻译加原文。
- **前奏与间奏**：前奏显示歌名和制作信息，8 秒以上的间奏显示三个点。
- **面板**：封面、进度条、上一首 / 播放·暂停 / 下一首，当前句及前后句。
- **悬停播放控制**（可选）：鼠标停在状态栏上即可 ⏮ ⏯ ⏭。
- **两个歌词来源**：[LRCLIB](https://lrclib.net) 和网易云音乐，自动选择匹配更好的那个，匹配不对时换用另一个。歌词缓存在本机。
- **日文歌名**：Apple Music 常把日文歌显示成罗马音歌名，歌词网站认不出来。LyricsBar 可以查出原文歌名再搜一次（见[隐私](#隐私)）。
- 字体、字号、宽度可调，可开机启动。

## 系统要求

- Apple 芯片的 Mac
- macOS 14 或更新版本
- Apple Music 或 Spotify（桌面版）

## 安装

在终端运行：

```bash
curl -fsSL https://raw.githubusercontent.com/mayu1ong/LyricsBar/main/install.sh | bash
```

脚本会下载最新版本、装进"应用程序"并打开；再运行一次就是升级。第一次播放歌曲时，macOS 会询问是否允许 LyricsBar 控制"音乐"或 Spotify，请选择允许，LyricsBar 靠这个读取播放进度。

<details>
<summary>为什么用命令安装，以及如何手动安装</summary>

LyricsBar 没有经过 Apple 公证。用浏览器下载的 App 会被标记为"来自互联网"，第一次打开时会被 macOS 拦下。用 `curl` 下载的文件不带这个标记。

手动安装：从 [Releases](../../releases/latest) 下载 `LyricsBar.zip`，解压后把 `LyricsBar.app` 拖进"应用程序"，再运行：

```bash
xattr -dr com.apple.quarantine /Applications/LyricsBar.app
```

</details>

请放在"应用程序"文件夹里：放在别处时，macOS 27 上 Hidden Bar 等菜单栏管理工具无法让它保持显示。

## 隐私

LyricsBar 没有账号、没有统计，也没有自己的服务器，只发送查歌词必需的信息：

| 发给 | 内容 | 时机 |
|---|---|---|
| [LRCLIB](https://lrclib.net) 和网易云音乐 | 歌名和歌手 | 每首还没缓存过的歌 |
| Apple 公开的 [iTunes Search API](https://performance-partners.apple.com/search-api) | 歌名和歌手，然后是这首歌在曲库里的 ID | 仅限 Apple Music 曲库里的歌，且罗马音歌名找不到好的匹配时 |

自己导入的歌和在 Spotify 里播放的歌不会发给 Apple。请求不带 Cookie 和账号信息。缓存位于 `~/Library/Application Support/LyricsBar/`。

## 从源码构建

需要 macOS 14+ 和 Swift 6。有 Command Line Tools 就够了，不需要 Xcode。

```bash
./scripts/build-app.sh   # 生成 build/LyricsBar.app 和 build/LyricsBar.zip
open build/LyricsBar.app
./scripts/test.sh        # 运行测试
```

## 致谢

歌词来自 [LRCLIB](https://lrclib.net) 和网易云音乐，版权归各自所有者。LyricsBar 与 Apple、Spotify、网易没有关联。
