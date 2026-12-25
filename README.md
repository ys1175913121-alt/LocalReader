# <img src="LocalReader/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="48" align="center" alt=""> 本地阅读 · LocalReader

在 iPhone、iPad 和 Mac 上离线读漫画、PDF 和电子书。保留原有的文件夹分类，点一下红签就能回到上次读到的那一页。加密 ZIP、RAR5 和 7Z 分卷也能直接打开。一次解锁，整套漫画按册加入书架，每册分别保存进度。

> **商用联系**　如需将本项目用于商业用途，请事先联系作者 [1175913121@qq.com](mailto:1175913121@qq.com) 洽谈授权。

[加密压缩包](#加密压缩包) · [夜间阅读](#夜间阅读) · [分卷阅读](#分卷阅读) · [更新日志](CHANGELOG.md) · [整理书架](#整理书架) · [Mac 键鼠操作](#mac) · [iPad 双页阅读](#ipad) · [界面语言](#界面语言) · [隐私空间](#隐私空间)

| 左右拨动换书 | 按类型找书 | 点红签续读 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/desk.gif" width="280" alt="左右拨动书桌上的封面，展开全部文件，再上滑回到书桌"> | <img src="docs/screenshots/allbooks.jpg" width="280" alt="全部文件中的六本样书，可按漫画、PDF 和电子书筛选"> | <img src="docs/screenshots/resume.jpg" width="280" alt="月球旅店封面上的红签记录了上次读到的第 2 页"> |

<details>
<summary>展开查看 iPhone 书桌、PDF 和漫画单页截图</summary>

| 书桌 | PDF 阅读 | 漫画阅读 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/home.jpg" width="280" alt="书桌上的月球旅店"> | <img src="docs/screenshots/reading.jpg" width="280" alt="月球旅店的正文和翻页控件"> | <img src="docs/screenshots/manga.jpg" width="280" alt="夜航线的单页画面和阅读进度"> |

</details>

## 夜间阅读

打开「设置 → 外观 → 显示模式」。默认的「纸色」保留暖色纸张和深色墨字，也可选「跟随系统」或「夜间」。书桌、默认书架、压缩包目录和文字书正文都会切换。漫画图片与 PDF 页面保留原色。

| 书桌 | 全部文件 | 显示模式 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/nightdesk.jpg" width="274" alt="夜间书桌上的月球旅店"> | <img src="docs/screenshots/nightfiles.jpg" width="274" alt="夜间模式下的全部文件"> | <img src="docs/screenshots/modes.jpg" width="274" alt="纸色、跟随系统和夜间三种显示模式"> |

## 加密压缩包

1. **打开压缩包。** 点「＋ → 打开文件」，单选 ZIP 或 CBZ，点「输入密码阅读 ZIP」。RAR 和 CBR 选「输入密码阅读 RAR」，7Z 和 CB7 选「输入密码阅读 7Z」。7Z 分卷从[首卷](#分卷阅读)进入。
2. **全部加入书架。** 在普通文本框中输入压缩包密码，点「全部加入书架」或按回车。没有密码可留空。每份 PDF 和每个直接含图片的文件夹各算一册。看到「已全部加入书架」后可以直接点书名阅读，也可以关闭目录，去「全部文件」找书。
3. **再次打开。** 从书架打开某一册，只续读这一册。用原路径重新导入同一压缩包会补齐缺少的分册，已有书名、封面和进度会保留。书架存储分册索引，请保留原压缩包和分卷。移除记录不会删除原件。
4. **按需记住密码。** 默认每次手动输入。普通书架在可用的设备上可选择「用生物识别保存书架密码」。开启后点选分册并成功打开时，只为该册保存密码到本机钥匙串。下次点「使用生物识别打开」，也可以点「忘记已存密码」。隐私书架仅支持手动输入。设备或签名不支持钥匙串时请使用手动输入。

| ZIP 全部加入书架 | RAR 分册目录 |
| --- | --- |
| <img src="docs/screenshots/zipbooks.jpg" width="240" alt="ZIP 内的漫画与三份 PDF 均已加入书架"> | <img src="docs/screenshots/rar-books.jpg" width="240" alt="在 RAR 目录中选择单册漫画或 PDF"> |

**密码与隐私**　压缩包密码在输入时直接可见，提交或切到后台后清空输入框。密码验证失败时，输入框下方会显示红色提示，光标自动返回输入框。直接重输并按回车即可，验证失败不会新增书架记录。[查看输错密码后的界面](docs/screenshots/7z-retry.jpg)隐私空间的解锁密码仍然隐藏。在隐私空间导入的分册只在隐私书架中出现。

**导入与解压**　导入时检查目录，并用一个加密文件验证整包共用的密码。不会一次展开整套漫画。若包内分册使用不同密码、文件损坏或 PDF 另设密码，打开相应分册时仍可能失败。RAR5 支持单卷的文件名加密与内容加密，固实压缩包跳读时可能需要从头解码。

**ZIP 和 RAR 的内存限制**　漫画按页读取，PDF 整份在内存中打开。单张图片或单份 PDF 的大小限制取设备物理内存的 1/24 与 512 MiB 中的较小值。ZIP 已用 AES-256 和 ZipCrypto 样包测试。暂不支持分卷 ZIP、分卷 RAR、嵌套压缩包或另设打开密码的 PDF。

## 分卷阅读

收到一套 `书名.7z.001`、`书名.7z.002`？把分卷按原名放在同一文件夹里，打开第一卷即可。无需手动拼接或另装解压工具。

支持从 `.999` 继续到 `.1000`，也支持从 `.0001` 开始的四位编号，最多 9999 卷。请保持原编号，千卷以上建议一次选择父文件夹。同名的三位和四位分卷请分开放，避免第 1000 卷重名。

1. **选择分卷。** 点「＋ → 打开文件」选择 `.7z.001` 或 `.7z.0001`，也可以一次选中多套分卷，或选它们所在的文件夹。同一层目录中有多套分卷时，点书名选择一套。目录里还有普通书籍时，可点「导入其他文件到书架」。只有一个 `.7z` 或 `.cb7` 文件时，选「输入密码阅读 7Z」。
2. **核对分卷。** 系统只授权了首卷时，点「选择分卷所在文件夹」。中间缺卷时会标出编号。无法确定有没有下一卷时，先检查最后一卷是否下载完成。
3. **一次导入。** 输入密码后按回车或点「全部加入书架」。例如 49 个各自含图片的漫画文件夹会在当前书架上生成 49 册。漫画按图片数显示页数，PDF 首次阅读后显示页数。
4. **选一本阅读。** 只提取选中的分册。解压时可查看用时，解码器提供进度后显示百分比。点「取消解压」回到目录。固实压缩包可能需要先解码前面的数据，打开靠后的分册会慢一些。
5. **切换分册。** 返回目录后可在同一次会话中续读。PDF 首次打开后显示总页数。损坏或另设密码的 PDF 会在对应书名下提示原因，其他分册仍可打开。

| 选择一套分卷 | 检查完整性 | 输入密码 | 查看分册与进度 |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/7z-sets.jpg" width="235" alt="在同一文件夹的多套分卷之间选择"> | <img src="docs/screenshots/7z-parts.jpg" width="235" alt="分卷不完整时选择所在文件夹授权"> | <img src="docs/screenshots/7z-unlock.jpg" width="235" alt="识别两卷后输入密码，无密码可留空"> | <img src="docs/screenshots/7z-volumes.jpg" width="235" alt="三本 PDF 已全部加入书架"> |

**普通模式**下，切到其他 App 再回来，只要原会话仍在运行，就能接着读。请为选中的分册预留磁盘空间。返回目录时释放分册临时文件，已读进度留在当前书架。异常退出遗留的临时文件会在下次启动时清理。

**隐私模式**下，解出的 PDF 和图片只在内存里使用，切到后台会锁定书架并清除本次会话。单次选中分册的解压大小上限取设备物理内存的 1/24 与 512 MiB 中的较小值，超限时会提示改用较小的分册，不会自动转到普通模式。

以上使用模拟器和样书演示。两种模式都不会改动原分卷。[查看加密压缩包导入说明](#加密压缩包)。

## 整理书架

| 给书籍分类 | 核对重复文件 | 重新定位失联文件 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/category.jpg" width="280" alt="分类中收录了月球旅店和夜航线"> | <img src="docs/screenshots/duplicates.png" width="280" alt="核对重复副本和同名文件，点全选批量勾选"> | <img src="docs/screenshots/missing-files.png" width="280" alt="选择重新定位原文件，或移除失效记录"> |

- **分类**　点「＋ → 新建分类」，输入名称并勾选书籍。也可在书桌或书架右键点击或长按封面，选择「归入分类」。要一次整理多本书，在「全部文件」中多选即可。每本书可归入一个分类，始终保留在「全部文件」。删除分类后，原来的书会回到「未分类」。
- **查重**　导入同名文件时，点提醒查看详情。也可随时在「全部文件」点「查重」。普通文件先按大小筛选，再读取完整内容比对。相同内容优先保留最近读过的一份，仅文件名相同的记录默认不勾选。点底部「全选」可一次选中各组多余的记录，每组至少保留一本。再次点击可取消全选。两类结果同时出现时，也可点「全选同名项」。失联和暂时无法验证的文件不参与查重全选。图片目录和压缩包分册只识别重复引用的同一目录或分册。内置样书不参与查重。
- **失联文件**　打开书架时会检查原文件。系统能跟踪改名时，自定义书名和进度会保留。找不到文件时，可以重新定位或批量清理。遇到云盘离线或权限不足，可恢复访问后重新检查。

**清理只会移除所选书架记录及其备注、封面和阅读进度，原文件留在原处。** 普通书架和隐私书架分别检查。

## Mac

**键盘翻页**　默认按 <kbd>→</kbd> 前进，按 <kbd>←</kbd> 后退。漫画选择「从右向左」后，两个方向键的作用随之对调。鼠标移到顶部即可调出工具栏，点击左上角的「返回书桌」合上当前书籍，阅读进度会自动保留。

![Mac 全屏阅读《夜航线》，用左右方向键切换双页，鼠标移到顶部显示工具栏](docs/screenshots/mac-reader.gif)

**用鼠标找书**　点击书名下方的箭头换书，或打开「全部文件」筛选漫画。点击左上角的「书桌」就能回来。

![Mac 上切换封面、打开全部文件、筛选漫画并返回书桌](docs/screenshots/mac-library.gif)

[查看 Mac 书架高清截图](docs/screenshots/mac-library.jpg)

<details>
<summary>查看 Mac 主题预览</summary>

在「设置 → 界面主题」查看当前主题。选择「新建主题」进行编辑，保存后点主题旁的「…」即可应用。启用自定义主题后，可以随时恢复默认主题。

![Mac 界面主题与内置样书封面预览](docs/screenshots/theme-mac.jpg)

</details>

## iPad

**横屏双页**　轻点画面中央隐藏工具栏，左右两页并排看。

![内置漫画《夜航线》的双页画面](docs/screenshots/spread.jpg)

Mac 画面在本机录制，iPhone 和 iPad 画面来自模拟器。演示仅使用内置样书。

| PDF 双页 | 漫画从右向左 |
| :---: | :---: |
| ![横屏并排显示 PDF 第 3、4 页](docs/screenshots/pdfspread.jpg) | ![漫画的第一页在右侧，第二页在左侧](docs/screenshots/mangartl.jpg) |

iPad 和 Mac 横屏时可自动并排阅读。PDF 和漫画分别记住单页、双页或自动模式。PDF 末尾只剩一页时可直接阅读这一页。

漫画阅读时，点工具栏的翻页方向，选择「从右向左」。向右滑或点左侧进入下一页。双击画面放大，再次双击恢复。

## 漫画缓存

普通书架会缓存已解压的漫画页。超过 512 MiB 时优先清理最久未读的页面，目标降至 384 MiB，保留刚写入的页面。需要立即腾出空间时，进入「设置 → 本地存储 → 清理漫画缓存」并确认。原文件、书架和阅读进度都会保留。

<details>
<summary>查看缓存用量和清理入口</summary>

<img src="docs/screenshots/cache.jpg" width="300" alt="设置中的清理漫画缓存和当前占用空间">

</details>

## 界面语言

打开书桌右上角的齿轮，选择带地球图标的「语言」。点选后立即生效，下次打开仍保留选择。界面支持简体中文、繁體中文、English、日本語、한국어、Español、Français 和 Deutsch。

默认跟随系统，依次匹配设备的首选语言。没有匹配项时使用英语。切换界面语言会更新菜单、阅读进度、日期和提示文字。书名、备注、正文和文件夹路径保持原样。系统文件选择器等由设备控制的界面仍使用系统语言。

<details>
<summary>查看语言设置、法语书桌和德语书架</summary>

| 语言设置 | Français | Deutsch |
| :---: | :---: | :---: |
| <img src="docs/screenshots/languages.jpg" width="280" alt="跟随系统和八种可选语言"> | <img src="docs/screenshots/desk-fr.jpg" width="280" alt="法语书桌"> | <img src="docs/screenshots/library-de.jpg" width="280" alt="德语书架"> |

</details>

## 隐私空间

从「设置 → 隐私空间」进入。首次使用请设置并确认至少 6 位的密码。以后每次进入都要验证。点书桌或书架上的锁，或将应用切到后台，即可返回普通模式。再次启动时默认显示普通书架。

- 连续输错 5 次后等待 30 秒。退出或重启应用会保留剩余时间。等待结束后再次输错需再等 30 秒，成功解锁或删除隐私空间后计数清零。失败次数和截止时间保存在本机钥匙串。缺少钥匙串权限的本地签名版本会改存到隐私目录。
- 在隐私空间里点「＋」添加书或整个文件夹。隐私书架独立保存目录、书名、封面、搜索范围、最近阅读和进度，不加载普通书架或样书。
- 密码通过带随机盐的 PBKDF2-HMAC-SHA256 派生密钥。书架数据库只在内存中打开，本机保存 AES-GCM 加密快照。隐私漫画的解压页面不写入普通缓存。连续翻页会合并保存进度，换书、退出阅读或锁定时立即保存最后的位置。
- 原文件仍在原位置，可以通过系统文件管理器打开。隐私空间不会隐藏或移动原件，也不会移除之前已加入普通书架的副本。请从普通书架自动扫描目录以外的位置导入。
- 忘记密码时，打开普通模式的「设置 → 隐私空间 → 删除隐私空间」，再次确认「永久删除」。这会清除隐私书架、密码、封面、所有浏览记录和进度。删除后无法恢复，普通书架与原始文件均保留。

<details>
<summary>查看隐私空间设置与重试倒计时</summary>

<img src="docs/screenshots/privacy-setup.png" width="320" alt="首次进入隐私空间时，输入并确认密码">
<img src="docs/screenshots/privacy-countdown.jpg" width="320" alt="重启后显示解锁剩余等待时间">

</details>

## 从书桌开始

首次启动会显示《月球旅店》等五本短篇 PDF 和一本 CBZ 漫画《夜航线》。样书可以移除，也能从「添加 → 恢复内置样书」找回来。

- **续读**　左右切换书桌上的封面，点封面或书签继续阅读。点下箭头进入「全部文件」，也可以直接进入「最近阅读」。
- **导入**　点右上角的加号打开文件或导入整个文件夹。选择「导入文件夹（含子文件夹）」，在 Mac 上选中父文件夹并点「打开」，在 iPhone 或 iPad 上进入父文件夹后点一次「打开」。所有子目录会一起导入。每个目录里的图片独立成册，PDF、电子书和漫画压缩包各自成书。导入后直接按目录顺序显示所有书籍，点「按目录浏览」可切回原来的层级。
- **找书**　按书名、原文件名和目录搜索，按导入时间、最近阅读、书名或进度排序。长按封面可编辑显示名称和封面。
- **阅读**　点击两侧翻页，点击中央切换控件。支持拖动进度、输入页码、自动翻页和方向键。Mac 全屏阅读时，将鼠标移到顶部显示工具栏。

例如，导入下面的「漫画」目录后，书架里会出现两话漫画和一本 PDF，仍能逐层浏览原目录。

```text
漫画/
├── 作品 A/
│   ├── 第 1 话/    (001.jpg, 002.jpg, …)
│   └── 第 2 话/    (001.jpg, 002.jpg, …)
└── 作品 B/
    └── 第一卷.pdf
```

| 内容 | 支持情况 |
| --- | --- |
| 图片目录、单张图片、ZIP / CBZ、RAR / CBR、7Z / CB7、TAR / CBT 图片漫画 | 双击缩放、从右向左翻页、单页或双页、有效图片页数。双页模式按整组翻页 |
| 加密 ZIP / CBZ、RAR5 / CBR、7Z / CB7、7Z 分卷 | 解锁后按 PDF 或图片目录一次加入书架，各册独立续读 |
| PDF | PDFKit 单页或双页阅读、总页数、文本层字数估算。扫描件不做 OCR |
| Word（DOC / DOCX） | 通过系统 QuickLook 原样预览，保留原排版、表格与插图，支持封面缩略图；暂不支持字号重排与按页续读 |
| TXT / Markdown / 文字 EPUB | 文字重排、字号调整、字数统计、章节和续读 |
| 纯图片 EPUB、Excel / PowerPoint、DRM 保护的内容 | 暂无内置阅读支持 |

## 漫画压缩包与文字书

- **单册漫画**　选择 ZIP / CBZ、RAR / CBR、7Z / CB7、TAR / CBT 或以 gzip、bzip2、xz 压缩的 TAR。选「加入书架」后按自然顺序排列包内图片，多个目录可以通过阅读页的章节菜单切换。
- **漫画合集**　点加号选择一个或多个图片压缩包，选「按压缩包内文件夹分册」。每个有直属图片的目录各自成册，保留层级、独立封面和进度。不修改源文件。导入外部文件夹时，其中的每个压缩包默认作为一本书。
- **常规书架导入**　支持单卷、未加密的图片压缩包。需要输入密码或读取 7Z 分卷时，请使用[加密压缩包入口](#加密压缩包)。不会递归打开包内的压缩包、PDF 或电子书。RAR、7Z 和 TAR 漫画顺序翻页会复用解码器，并预读最多 3 张图片（合计不超过 16 MiB）。首次跳到靠后页面、逆向跳读或包内物理顺序与页码不同，仍可能需要重新扫描。单包最多 10 万项，单项最多 512 MiB，声明展开总大小最多 50 GiB。
- **文字书**　支持 TXT、Markdown 和未加密的文字 EPUB。TXT 支持 UTF-8、带 BOM 的 UTF-16 及 GB18030 回退。Markdown 提取标题和正文，EPUB 按书脊顺序读取 UTF-8 XHTML 正文。支持字号、章节跳转、滑动和方向键翻页。重新排版后页数可能改变。
- **排版边界**　正文及目录文件合计上限为 24 MiB。仅展示文字，不保留复杂样式、插图、交互内容或固定版式，不支持纯图片 EPUB、DRM 或分卷电子书。

## 构建

在装有完整 Xcode 的 Mac 上打开 `LocalReader.xcodeproj`，选择 `LocalReader` scheme。首次构建需要下载 Swift Package 依赖。工程包含共享 scheme 和版本锁定文件。

- **iPhone / iPad**　选择 iOS 17 或更新版本的模拟器运行。
- **Mac**　选择 My Mac (Mac Catalyst) 运行。`Info.plist` 已声明图书应用分类（`LSApplicationCategoryType`），使用命令行时可按下方命令在本机签名构建。
- **真机**　在 Xcode 里为 App 选择自己的开发团队与唯一的 Bundle Identifier。工程中的标识为示例值。也可以在已忽略的 `Config/Signing.local.xcconfig` 里填写本机的 `DEVELOPMENT_TEAM`。请勿提交个人签名配置。

```bash
xcodebuild -project LocalReader.xcodeproj -scheme LocalReader \
  -configuration Release -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

项目以 `project.yml` 为工程配置源。新增源文件或调整工程结构后，在仓库根目录运行 `xcodegen generate`，并将生成的工程一同更新。仅打开已有工程无需安装 XcodeGen。

## 测试

下例使用 Xcode 26.6 与 iOS 26.5 模拟器。用 `xcrun simctl list devices available` 查看本机可用机型。UI 测试会重建测试 App 的本地书架，请在独立的测试模拟器上运行。

```bash
xcodebuild -project LocalReader.xcodeproj -scheme LocalReader \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' \
  -parallel-testing-enabled NO -only-testing:LocalReaderTests test

xcodebuild -project LocalReader.xcodeproj -scheme LocalReader \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=latest' \
  -testLanguage zh-Hans -testRegion CN -parallel-testing-enabled NO \
  -only-testing:LocalReaderUITests/LibraryFlowUITests/testHomeAndSamples test
```

要验证横屏双页、奇数末页、从右向左翻页和双击缩放，将第二条命令的目标换为独立的 iPad 模拟器，并把测试方法名 `testHomeAndSamples` 换成 `testWidePDFAndMangaDirection`。

## 数据与权限

书架、阅读进度、封面、主题和文件访问书签保存在本机，设备间没有自动同步。通过系统选择器打开外部文件，常规书架的漫画按需解压并缓存页面，隐私书架的漫画只在内存中解码。使用 ZIP 或 RAR 密码阅读时，图片和 PDF 在内存中打开。使用 7Z 密码或分卷阅读时，仅普通模式会将解出的书籍写入应用临时目录。隐私模式仅在内存中读取。修改书架显示名或从书架移除条目不会改动原文件。对托管文件主动执行的重命名和移动操作会修改文件路径。

## 商业使用

如需将 LocalReader 或其部分代码、图标、封面、内置样书用于商业用途，请先发邮件至 [1175913121@qq.com](mailto:1175913121@qq.com) 联系作者，说明拟使用的内容和用途，洽谈商业授权。

## 依赖与示例资源

- [GRDB.swift](https://github.com/groue/GRDB.swift) 用于本地 SQLite 存储，见 [许可文本](Notices/GRDB.swift-LICENSE.txt)。
- [PLzmaSDK](https://github.com/OlehKulykov/PLzmaSDK) 用于 7Z 密码和分卷阅读，见[许可文本](LocalReader/Resources/PLzmaSDK-LICENSE.txt)。
- [Unrar.swift](https://github.com/mtgto/Unrar.swift) 的 UnRAR 组件用于 RAR 密码阅读，见[组件许可文本](LocalReader/Resources/UnRAR-LICENSE.txt)。
- 系统 libarchive 用于 ZIP 密码阅读，以及读取 RAR、7Z 和 TAR 系列压缩包，接口声明位于 `Config/ArchiveReader.h`。
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) 用于 ZIP / CBZ 读取，见 [许可文本](Notices/ZIPFoundation-LICENSE.txt)。
- 图标、封面及漫画插图采用 AI 生成素材，短篇文字为本项目的阅读示例。第三方依赖的许可仅适用于对应依赖。此版本未为项目代码和示例资源指定开源许可证。
