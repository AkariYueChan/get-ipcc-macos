# 从 IPSW 导出 iPhone 运营商配置

在 macOS 上双击 `准备固件.command`，按终端提示放入 IPSW 固件。程序负责解密系统镜像，把其中的 iPhone 运营商配置导出到 `~/Desktop/aeota/Output/YYYY-MM-DD-NNN/`。最后由用户选择保留 `.bundle` 包，或转换成可直接双击的普通文件夹。

## 1. 准备仓库与固件

程序从当前用户的 `$HOME` 定位桌面。准备阶段由 macOS 的 zsh 和命令行工具执行，用户名、固件名称和挂载卷名均在运行时确定。

1. 在 `~/Desktop/aeota` 准备源码。有可用的 Git 时克隆仓库，缺少 Git 时用 macOS 自带的 `curl` 和 `tar` 下载并展开源码。再次运行会复用已识别的仓库或源码目录。[aeota 源码](https://github.com/dhinakg/aeota)
2. 创建 `Downloads` 目录，提示用户将一个或多个 `.ipsw` 文件放入其中。用户输入 `y` 并回车后，程序扫描该目录。
3. 将每个 `.ipsw` 的后缀改为 `.zip`，逐个解压到 `Downloads`。ZIP 会保留。合并时遇到内容不同的同名文件会报错，并显示冲突路径。
4. 递归查找后缀为 `.dmg.aea`、大小**严格大于 7,000,000,000 字节**的文件。仅有一个时自动选中，有多个时由用户输入编号，没有匹配项时报错。程序将选中镜像的绝对路径写入仓库根目录的 `image-path.txt`。

## 2. 编译工具并初始化 Python

1. 编译前检查 Xcode 或独立的 Command Line Tools 能否提供 macOS SDK、`make`、`clang++` 和 `swiftc`。工具缺失时调用 `xcode-select --install`。用户在系统窗口中确认安装后，程序等待工具就绪。安装无法启动、窗口关闭后仍不可用或等待满 60 分钟时，程序报错并提示手动下载。[Apple 开发工具下载页](https://developer.apple.com/download/all/?q=Command%20Line%20Tools)
2. 在 `aeota` 中执行 `make DEBUG=1 HPKE=1`，检查 `aastuff` 和 `aastuff_standalone` 均可执行。为兼容 Swift 编译器，程序先更新 `obj/hpke.o`，并在需要时从 `src/hpke.swift` 生成头文件。
3. 遍历 `PATH` 中的 Python 候选命令并检查实际版本，包括带小版本号的命令。需要 Python 3.10 或更高的 3.x 版本。缺失时下载脚本指定的 Python 官方安装包，核对 SHA-256 和软件包签名后安装，随后重新检测解释器。
4. 使用检测到的解释器执行 `-m venv .env`，创建或复用仓库内的虚拟环境。执行 `source .env/bin/activate` 后，通过环境中的 `python -m pip install -r requirements.txt` 安装依赖，并运行 `python -m pip check` 检查依赖关系。

## 3. 获取密钥并解密 DMG

在仓库目录下，程序读取 `image-path.txt`。下列命令展示运行时参数，其中 `$repo` 是仓库的绝对路径，`$image` 是所选镜像的绝对路径，`$key` 是本次获取的 Base64 值。

```zsh
"$repo/.env/bin/python3" "$repo/get_key.py" "$image"
/usr/bin/aea decrypt -i "$image" -o "${image%.aea}" -key-value "base64:$key"
```

- **取密钥**。每次调用 `get_key.py` 最多等待 30 秒。超时或出现可重试的代理、网络连接错误时，程序提示用户检查代理，等待输入 `y` 后重新请求。成功返回的非空 Base64 密钥保存在镜像旁的 `<镜像名>.dmg.aea.key`，权限为 `600`。
- **解密**。输出路径只去掉最后的 `.aea`。例如，`Downloads/示例.dmg.aea` 会生成 `Downloads/示例.dmg`。终端进度条显示百分比和已处理的数据量。可取得明文长度时按实际写入量计算，否则按加密文件读取量计算。
- **重复运行**。已有同名 DMG 时，程序用当前镜像和密钥重新生成数据流，与已有 DMG 逐字节核对。核对通过后继续，遇到差异则停止并提示文件路径。

## 4. 装载镜像并导出

程序通过 `hdiutil` 以只读方式装载 DMG，并让 Finder 打开系统返回的挂载点。如果同一镜像已经挂载，则复用现有卷。

在该镜像的卷内查找 `System/Library/Carrier Bundles/iPhone`，同时兼容 `System/Libraries/Carrier Bundles/iPhone`。使用 `ditto` 复制整个 `iPhone` 目录及符号链接，将**副本**按本机日期和当日编号命名。当天首次导出使用 `001`，以后使用当日已有最大编号加一。例如，连续两次导出可得到 `Output/2026-11-30-001/` 和 `Output/2026-11-30-002/`。

脚本在复制结束后对本次装载的镜像设备执行 `hdiutil detach`。如果导出失败或用户按 Ctrl+C 中断，也会尝试弹出该设备。复用的已有挂载由原挂载者管理。

## 5. 选择查看方式并结束

导出完成后，终端提示转换 `.bundle` 可能需要额外时间，并等待输入 `y` 或 `n`。

| 用户输入 | 程序行为 | 查看方式 |
| --- | --- | --- |
| `y` | 在副本中去掉 `.bundle` 后缀，更新指向改名目录的符号链接。确认 Finder 将转换结果识别为普通文件夹后，替换本次导出目录。 | 双击转换后的文件夹即可查看。 |
| `n` | 保留导出的 `.bundle` 包，直接进入结束提示。 | 在 Finder 中右键点击 `.bundle`，选择“显示包内容”。 |

两条分支最后都会显示以下提示，然后退出程序。

```text
.plist 文件可以直接双击打开。
.pri 文件请在 VS Code 中打开。
程序结束。
```
