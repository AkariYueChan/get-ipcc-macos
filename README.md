# macos一键aea脚本

脚本鸣谢：ChatGPT-6.2 Astra

方案步骤：Akari Zeng

## 运行前准备

- 脚本支持 **macOS 14 及以上版本**，不支持直接在 Windows 上运行。Windows 用户需要先启动 macOS 14 或更高版本的虚拟机，再在虚拟机内运行脚本。
- 请**自行配置好代理**，或者在支持、稳定的网络下进行，确保运行脚本的 macOS 终端可以访问 GitHub、Python 软件包源和 Apple 密钥服务。使用虚拟机时，请在虚拟机内确认连接可用。
- 请根据 iPhone 型号和所需系统版本，自行下载 `.ipsw` 固件。可选下载站点为 [IPSW.dev](https://ipsw.dev/) 或 [IPSW Downloads](https://ipsw.me/)。
- 将固件放入工作目录后，请在该磁盘上保留**至少相当于 IPSW 文件大小 3 倍的剩余可用空间**。例如，处理一个 12 GB 的 IPSW 时，应至少还剩 36 GB 可用空间。使用虚拟机时，请检查虚拟机内显示的可用空间。
- 脚本运行可能需要一段时间，尤其是解压固件和解密大型镜像。具体耗时取决于设备性能、磁盘读写速度和固件大小。解密时，终端会显示进度条。

## 源码与依赖

`执行这个.command` 首次运行时会通过 `git clone` 将上游仓库克隆到 `~/Desktop/aeota/`。如果系统没有可用的 Git，脚本会使用 macOS 自带的 `curl` 和 `tar` 下载并展开同一仓库的源码。[dhinakg/aeota](https://github.com/dhinakg/aeota)

| 依赖 | 用途 |
| --- | --- |
| Xcode 或 Xcode Command Line Tools | 提供 macOS SDK、`make`、Clang 和 Swift，用于编译 `aastuff` 与 `aastuff_standalone`。工具缺失时，脚本会发起安装，请在系统弹窗中确认。 |
| Python 3.10 或更高的 3.x 版本 | 运行密钥提取脚本。程序会检查 `PATH` 中的解释器，缺失时下载安装，再创建或复用 `~/Desktop/aeota/.env/` 虚拟环境。 |
| `requests`、`pyhpke` | 上游 `requirements.txt` 声明的两个 Python 库，分别用于网络请求和 HPKE 密钥处理。脚本通过虚拟环境的 `python -m pip` 安装。 |
| macOS 自带的 `aea`、`hdiutil`、`ditto` | 分别用于解密镜像、装载 DMG 和复制运营商配置。 |

## 使用步骤

1. 在 Finder 中双击 `执行这个.command`，权限不够请自行赋权！
2. 看到提示后，把下载好的 `.ipsw` 放入 `~/Desktop/aeota/Downloads/`，在终端输入 `y` 并回车。
3. 等待脚本解压固件、选择镜像并获取密钥。如果获取密钥超时，按提示检查代理，配置好后输入 `y` 重试。
   使用 curl 下载源码、Python 安装包，或使用 pip 下载依赖时，首次失败后每隔 2 秒自动重试，最多重试 5 次。若仍然失败，脚本会显示错误并退出。请检查网络和代理设置，再次双击 `执行这个.command`。
4. 解密成功后，脚本会在 Finder 中打开挂载卷，并将运营商配置复制到 `~/Desktop/aeota/Output/YYYY-MM-DD-NNN/`。编号每天从 `001` 开始。复制完成后，脚本会弹出本次挂载的镜像。如果镜像在运行前就已挂载，脚本会保留该挂载。
5. 看到转换提示时，输入 `y` 可将 `.bundle` 转成能直接双击的普通文件夹，这一步会额外耗时。输入 `n` 可保留原包，之后在 Finder 中右键点击 `.bundle`，选择“显示包内容”。

导出目录中的 `.plist` 文件可以直接双击打开，`.pri` 文件请在 VS Code 中打开。

---------------------------------------------------------------------------------------------

# 一键打包 IPCC

在 macOS 上双击 `一键打包ipcc.command`，可以把运营商配置打包为桌面上的 `Output.ipcc`。脚本使用系统自带的工具，可独立运行。

## 准备运营商配置

从固件导出目录中选择**目标运营商自己的配置目录**。可以使用原始的 `.bundle` 包，也可以使用上一脚本转换出的普通文件夹。请保留运营商目录原名，例如 `CTM_mo.bundle` 或 `CTM_mo`。

选包时请核对目标手机型号、运营商及适用地区。使用相同 iOS 大版本、相近小版本的固件作为来源。重新打包仅改变封装方式，能否应用仍取决于设备和配置本身。

## 打包步骤

1. 双击 `一键打包ipcc.command`。脚本会创建或复用 `~/Desktop/Payload/`。
2. 把本次要打包的一个或多个运营商目录直接拖入 `Payload`。该目录中只放本次要用的配置。请选实际文件夹，保留其中的 `.plist`、`.pri` 及签名等原有内容。**请勿改动bundle文件夹内的任何文件！否则会校验失败，无法刷入！**
3. 等 Finder 复制完成，在终端输入 `y` 并回车。
4. 脚本将桌面 `Payload` 内的 `.bundle` 转为普通文件夹，在临时打包目录中恢复 IPCC 使用的 `.bundle` 目录名，连同顶层 `Payload/` 压缩为 ZIP。通过 ZIP 完整性检查后，以 `~/Desktop/Output.ipcc` 保存。如果桌面已有同名文件，请先移走或重命名。

以 `CTM_mo` 为例，桌面可以直接打开 `Payload/CTM_mo/`。压缩包中的配置文件位于 `Payload/CTM_mo.bundle/`。[IPCC 打包结构示例](https://github.com/missuo/ipcc-extractor)

## 使用爱思助手导入

1. 用数据线连接 iPhone，打开爱思助手，在**工具箱 → 更新 IPCC 文件**中选择本地 IPCC。
2. 选择桌面的 `Output.ipcc`，确认设备和运营商后执行更新。[爱思助手操作说明](https://m.i4.cn/article/31184.html)
3. 在 iPhone 的**设置 → 通用 → 关于本机**查看“运营商”旁的版本，并确认蜂窝网络可以正常使用。[Apple 运营商设置说明](https://support.apple.com/zh-cn/109324)

IPCC 更新的是运营商设置。不兼容的包可能被设备拒绝或不生效。失败后设备可能继续使用原配置，不能保证一定自动回退到系统初始的默认 IPCC。爱思助手还提示，部分设备重启后配置可能失效，有锁机和卡贴机请勿尝试。[爱思助手使用提示](https://www.i4.cn/news_detail_55095.html)
