#!/bin/zsh -f
set -eu
set -o pipefail

fail() {
    print -u2 -r -- "$*"
    exit 1
}

retry_download() {
    local label=$1 rc
    local -i retries=0 max_retries=5
    shift
    while true; do
        "$@" && return 0
        rc=$?
        case $rc in
            129|130|143) return "$rc" ;;
        esac
        if (( retries == max_retries )); then
            print -u2 -r -- "$label 失败（退出码 $rc），已用完 $max_retries 次重试。请检查网络和代理设置，然后重新启动“执行这个.command”。"
            return "$rc"
        fi
        (( ++retries ))
        print -u2 -r -- "$label 失败（退出码 $rc）。2 秒后进行第 $retries/$max_retries 次重试。"
        /bin/sleep 2
    done
}

download_file() {
    local url=$1 destination=$2
    retry_download "下载 ${destination:t}" /usr/bin/curl --fail --location --show-error \
        --retry 0 --connect-timeout 20 --speed-limit 1 --speed-time 60 --remove-on-error \
        --output "$destination" "$url"
}

usable_git() {
    local candidate
    candidate=$(command -v git) || return 1
    # macOS 即使未安装开发工具，也可能有 /usr/bin/git 占位程序。
    if [[ ${candidate:A} == /usr/bin/git && -z ${DEVELOPER_DIR:-} ]]; then
        /usr/bin/xcode-select -p >/dev/null 2>&1 || return 1
    fi
    "$candidate" --version >/dev/null 2>&1 || return 1
    print -r -- "$candidate"
}

prepare_repo() {
    local repo=$1 scratch=$2 origin git_bin='' marker=.aeota-source-url
    local remote=https://github.com/dhinakg/aeota
    local staged="$scratch/source"
    local -a contents
    if [[ -e "$repo/.git" ]]; then
        if git_bin=$(usable_git); then
            origin=$("$git_bin" -C "$repo" remote get-url origin)
        else
            # 普通 clone 的来源可直接从配置读取，无需执行 Git。
            [[ -f "$repo/.git/config" ]] || fail "无法读取现有仓库的 .git/config：$repo"
            origin=$(/usr/bin/awk '
                /^[[:space:]]*\[/ { in_origin = ($0 ~ /^[[:space:]]*\[remote "origin"\][[:space:]]*$/) }
                in_origin && /^[[:space:]]*url[[:space:]]*=/ {
                    sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit
                }
            ' "$repo/.git/config")
        fi
        case "${origin%.git}" in
            https://github.com/dhinakg/aeota|git@github.com:dhinakg/aeota|ssh://git@github.com/dhinakg/aeota) ;;
            *) fail "桌面 aeota 目录指向其他仓库：$origin" ;;
        esac
    elif [[ -f "$repo/$marker" && "$(<"$repo/$marker")" == "$remote" ]]; then
        print -r -- "复用已下载的 aeota 源码。"
    else
        if [[ -e "$repo" || -L "$repo" ]]; then
            contents=("$repo"/*(DN))
            [[ -d "$repo" && ! -L "$repo" && ${#contents} -eq 0 ]] ||
                fail "桌面的 aeota 已被其他内容占用：$repo"
        fi
        if git_bin=$(usable_git); then
            "$git_bin" clone "$remote.git" "$staged"
        else
            print -r -- "未找到可用的 Git，使用 macOS 自带的 curl 和 tar 获取 aeota 源码。"
            download_file "https://codeload.github.com/dhinakg/aeota/tar.gz/HEAD" "$scratch/aeota.tar.gz"
            /bin/mkdir "$staged"
            /usr/bin/tar -xzf "$scratch/aeota.tar.gz" --strip-components 1 -C "$staged"
            [[ -f "$staged/Makefile" && -f "$staged/src/hpke.swift" ]] || fail "下载的 aeota 源码不完整。"
            print -r -- "$remote" > "$staged/$marker"
        fi
        if [[ -d "$repo" ]]; then
            /bin/rmdir "$repo"
        fi
        /bin/mv "$staged" "$repo"
    fi
    /bin/mkdir -p "$repo/Downloads"
}

# 先解压到同一磁盘的临时目录，再合并。重试时可以复用已经写好的文件。
extract_zip() {
    local archive=$1 downloads=$2 staging=$3 item relative dest
    local -a items
    mkdir "$staging"
    print -r -- "正在解压：${archive:t}"
    /usr/bin/tar -xf "$archive" -C "$staging"
    items=("$staging"/**/*(DN))
    for item in "${items[@]}"; do
        relative=${item#"$staging"/}
        dest="$downloads/$relative"
        [[ ! -L "$item" && ! -L "$dest" ]] || fail "遇到符号链接：$relative"
        if [[ -d "$item" ]]; then
            [[ ! -e "$dest" || -d "$dest" ]] || fail "目录与已有文件重名：$dest"
        elif [[ -f "$item" ]]; then
            if [[ -e "$dest" ]]; then
                [[ -f "$dest" ]] && /usr/bin/cmp -s "$item" "$dest" || fail "同名文件内容不同：$dest"
            fi
        else
            fail "压缩包包含不支持的文件类型：$relative"
        fi
    done
    for item in "${items[@]}"; do
        dest="$downloads/${item#"$staging"/}"
        if [[ -d "$item" ]]; then
            mkdir -p "$dest"
        elif [[ ! -e "$dest" ]]; then
            mkdir -p "${dest:h}"
            mv -n "$item" "$dest"
        fi
    done
    /bin/rm -rf "$staging"
}

prepare_firmware() {
    local downloads=$1 pending=$2 scratch=$3 answer source archive marker
    local -a sources markers
    while true; do
        print -r -- "请将 .ipsw 文件放入 $downloads，准备好后输入 y 并按回车。"
        IFS= read -r answer || fail "输入已结束。"
        [[ ${answer:l} == y || ${answer:l} == yes ]] || continue
        sources=("$downloads"/(#i)*.ipsw(N.))
        markers=("$pending"/*.zip(N.))
        if (( ${#sources} || ${#markers} )); then
            break
        fi
        local -a existing_images
        existing_images=("$downloads"/**/*.dmg.aea(N.L+7000000000))
        if (( ${#existing_images} )); then
            print -r -- "已发现之前解压的固件，继续使用当前目录。"
            return
        fi
        print -r -- "尚未找到 .ipsw 文件。"
    done

    mkdir -p "$pending"
    for source in "${sources[@]}"; do
        archive="${source:r}.zip"
        [[ ! -e "$archive" && ! -L "$archive" ]] || fail "同名 ZIP 已存在：$archive"
        # 先记录目标名。中途退出后，重跑会继续处理已改名的 ZIP。
        touch "$pending/${archive:t}"
        mv -n "$source" "$archive"
    done
    for marker in "$pending"/*.zip(N.); do
        archive="$downloads/${marker:t}"
        [[ -f "$archive" ]] || fail "找不到等待解压的文件：$archive"
        extract_zip "$archive" "$downloads" "$scratch/extracted"
        /bin/rm "$marker"
    done
    rmdir "$pending"
}

choose_image() {
    local downloads=$1 index choice
    local -a matches
    # zsh 的 L+ 按字节做严格大于比较，点号限定为普通文件。
    matches=("$downloads"/**/*.dmg.aea(N.L+7000000000))
    (( ${#matches} )) || fail "在 $downloads 中未找到大于 7 GB 的 .dmg.aea 文件。"
    if (( ${#matches} == 1 )); then
        print -r -- "$matches[1]"
        return
    fi
    for (( index = 1; index <= ${#matches}; index++ )); do
        print -u2 -r -- "$index) ${matches[index]}"
    done
    while true; do
        print -u2 -r -- "找到多个匹配文件，请输入要记录的编号。"
        IFS= read -r choice || fail "输入已结束。"
        if [[ $choice == <1-> ]] && (( choice <= ${#matches} )); then
            print -r -- "${matches[choice]}"
            return
        fi
    done
}

select_build_toolchain() {
    local active dev_dir sdk tool
    local -aU candidates
    active=$(/usr/bin/xcode-select -p 2>/dev/null) || active=''
    candidates=("${DEVELOPER_DIR:-}" "$active" /Library/Developer/CommandLineTools /Applications/Xcode.app/Contents/Developer)
    for dev_dir in "${candidates[@]}"; do
        [[ -d "$dev_dir" ]] || continue
        sdk=$(DEVELOPER_DIR="$dev_dir" /usr/bin/xcrun --sdk macosx --show-sdk-path 2>/dev/null) || continue
        [[ -d "$sdk" ]] || continue
        for tool in make clang++ swiftc; do
            DEVELOPER_DIR="$dev_dir" /usr/bin/xcrun --sdk macosx "$tool" --version >/dev/null 2>&1 || continue 2
        done
        export DEVELOPER_DIR="$dev_dir" SDKROOT="$sdk"
        return 0
    done
    return 1
}

ensure_build_toolchain() {
    select_build_toolchain && return 0
    local help='请从 https://developer.apple.com/download/all/?q=Command%20Line%20Tools 下载与本机 macOS 兼容的 Command Line Tools for Xcode，安装后重新运行此文件。'
    print -r -- "编译需要 Apple 开发工具。正在请求安装 Command Line Tools，请在系统窗口中点击“安装”并确认许可。"
    /usr/bin/xcode-select --install || fail "无法启动系统安装程序。$help"

    # --install 只负责发起安装请求。检测到工具可用后，才进入编译。
    local start=$SECONDS last_seen=-1
    print -r -- "正在等待系统安装完成，完成后会自动继续。"
    while true; do
        select_build_toolchain && return 0
        if /usr/bin/pgrep -f '/Install Command Line Developer Tools\.app/Contents/MacOS/Install Command Line Developer Tools( |$)' >/dev/null 2>&1; then
            last_seen=$SECONDS
        elif (( last_seen >= 0 && SECONDS - last_seen >= 15 )); then
            fail "安装窗口已关闭，仍未检测到可用工具。安装可能已取消或失败。$help"
        fi
        (( SECONDS - start < 3600 )) || fail "等待安装已满 60 分钟，仍未检测到可用工具。如果系统仍在安装，请在完成后重新运行。$help"
        /bin/sleep 3
    done
}

build_tools() (
    cd "$1"
    ensure_build_toolchain
    # 使用 macOS 的编译器入口，让 make 的子进程也遵循上述开发工具目录。
    path=(/usr/bin /bin "${path[@]}")
    # 本机 Swift 需要从 .swift 源码生成头文件。先让 make 更新对应的对象文件。
    make DEBUG=1 HPKE=1 obj/hpke.o
    if [[ ! -f obj/aastuff-Swift.h || obj/hpke.o -nt obj/aastuff-Swift.h ]]; then
        swiftc -module-name aastuff -parse-as-library -emit-objc-header \
            -emit-objc-header-path obj/aastuff-Swift.h -emit-module \
            -emit-module-path obj/aastuff.swiftmodule src/hpke.swift
    fi
    make DEBUG=1 HPKE=1
    [[ -x aastuff && -x aastuff_standalone ]] || fail "构建未生成两个可执行文件。"
)

find_python() {
    local directory candidate
    for directory in "${path[@]}"; do
        directory=${directory:-.}
        for candidate in "$directory/python3" "$directory"/python3.<->(N) "$directory/python"; do
            [[ -f "$candidate" && -x "$candidate" ]] || continue
            if "$candidate" -I -S -c 'import sys; sys.exit(not ((3, 10) <= sys.version_info[:2] < (4, 0)))' 2>/dev/null; then
                print -r -- "${candidate:a}"
                return 0
            fi
        done
    done
    return 1
}

install_python() {
    local package="$1/python.pkg"
    local url=https://www.python.org/ftp/python/3.14.10/python-3.14.10-macos11.pkg
    local checksum=286c7018aa2730f6747ca433dccdc2b31be45f078a9ea0ffa44d5f06368fd2d7
    print -r -- "PATH 中未找到 Python 3.10+。正在下载 Python 官方 macOS 安装包。"
    download_file "$url" "$package"
    print -r -- "$checksum  $package" | /usr/bin/shasum -a 256 -c -
    /usr/sbin/pkgutil --check-signature "$package" >/dev/null
    /usr/bin/sudo /usr/sbin/installer -pkg "$package" -target /
    path=(/Library/Frameworks/Python.framework/Versions/3.14/bin "${path[@]}")
}

prepare_python_env() {
    setopt localoptions
    local repo=$1 base_python=$2
    local env_dir="$repo/.env" env_python="$repo/.env/bin/python"
    cd "$repo"
    [[ -r requirements.txt ]] || fail "找不到可读取的依赖清单：$repo/requirements.txt"
    if [[ -e "$env_dir" || -L "$env_dir" ]]; then
        [[ -f "$env_dir/pyvenv.cfg" ]] || fail "$env_dir 已存在，且不含虚拟环境配置。请检查该路径。"
    fi
    if [[ ! -x "$env_python" || ! -f "$env_dir/bin/activate" ]]; then
        print -r -- "正在用 $base_python 创建虚拟环境：$env_dir"
        "$base_python" -m venv "$env_dir" || fail "创建虚拟环境失败：$env_dir"
    fi
    "$env_python" -I -c '
import os, sys
valid = (3, 10) <= sys.version_info[:2] < (4, 0) and sys.prefix != sys.base_prefix
sys.exit(not (valid and os.path.samefile(sys.prefix, sys.argv[1])))
' "$env_dir" || fail "$env_dir 中的解释器不是可用的 Python 3.10+ 虚拟环境。"

    # 不同 Python 版本的 activate 脚本可能读取尚未设置的终端变量。
    unsetopt nounset
    source "$env_dir/bin/activate"
    setopt nounset
    [[ "${VIRTUAL_ENV:-}" -ef "$env_dir" && "$(command -v python)" -ef "$env_python" ]] ||
        fail "激活失败，请检查 $env_dir/bin/activate 中的环境路径。"
    if ! "$env_python" -I -m pip --version >/dev/null 2>&1; then
        "$env_python" -I -m ensurepip --upgrade || fail "无法为该虚拟环境初始化 pip。"
    fi
    print -r -- "正在从 requirements.txt 安装依赖：$env_python"
    PIP_RESUME_RETRIES=0 PIP_DISABLE_PIP_VERSION_CHECK=1 retry_download "pip 下载并安装依赖" \
        "$env_python" -I -m pip install --retries 0 --timeout 30 -r requirements.txt
    "$env_python" -I -m pip check
}

read_image_key() {
    local repo=$1 image answer rc
    [[ -r "$repo/image-path.txt" ]] || fail "无法读取镜像路径记录：$repo/image-path.txt"
    image=$(<"$repo/image-path.txt")
    [[ "$image" == /*.dmg.aea && -f "$image" && -r "$image" ]] ||
        fail "记录中的镜像不存在或不可读：$image"
    [[ -r "$repo/get_key.py" ]] || fail "找不到可读取的脚本：$repo/get_key.py"

    while true; do
        print -u2 -r -- "正在读取镜像密钥（最多等待 30 秒）：$image"
        rc=0
        "$repo/.env/bin/python3" - "$repo/get_key.py" "$image" <<'PY' || rc=$?
import base64
import binascii
import subprocess
import sys

try:
    result = subprocess.run(
        [sys.executable, *sys.argv[1:]],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        timeout=30,
    )
except subprocess.TimeoutExpired:
    print("30 秒内未收到结果，已结束本次请求。", file=sys.stderr)
    sys.exit(75)

if result.returncode:
    error = result.stderr.decode(errors="replace").strip()
    # get_key.py 的网络请求也可能先于外层的 30 秒截止时间失败。
    retryable = (
        "requests.exceptions.Timeout:", "requests.exceptions.ConnectTimeout:",
        "requests.exceptions.ReadTimeout:", "requests.exceptions.ProxyError:",
        "requests.exceptions.ConnectionError:",
    )
    if error.splitlines() and error.splitlines()[-1].startswith(retryable):
        print("get_key.py 的网络请求超时或连接失败。", file=sys.stderr)
        sys.exit(75)
    sys.exit(error or f"get_key.py 执行失败，退出码为 {result.returncode}")

key = result.stdout.strip()
try:
    decoded = base64.b64decode(key, validate=True)
except binascii.Error:
    sys.exit("get_key.py 的返回值不是有效的 Base64。")
if not decoded:
    sys.exit("get_key.py 返回了空值。")
print(key.decode("ascii"))
PY
        case $rc in
            0) return 0 ;;
            75) print -u2 -r -- "可能存在代理超时。请配置好代理，输入 y 并按回车重试。" ;;
            *) return "$rc" ;;
        esac
        while true; do
            IFS= read -r answer || fail "输入已结束，本次重试已取消。"
            [[ ${answer:l} == y ]] && break
            print -u2 -r -- "准备好后请输入 y 并按回车。"
        done
    done
}

decrypt_image() (
    local repo=$1 image=$2 key=$3 scratch=$4
    [[ "$image" == /*.dmg.aea && -f "$image" ]] || fail "无效的 AEA 镜像路径：$image"
    local output="${image%.aea}" record="$image.key"
    cd "$repo"
    umask 077
    print -r -- "$key" > "$scratch/image.key"
    if [[ -e "$record" || -L "$record" ]]; then
        [[ -f "$record" && ! -L "$record" ]] && /usr/bin/cmp -s "$scratch/image.key" "$record" ||
            fail "已有的密钥记录与本次不一致：$record"
        /bin/chmod 600 "$record"
    else
        /bin/ln "$scratch/image.key" "$record"
    fi
    /bin/rm "$scratch/image.key"
    print -r -- "密钥已记录：$record"

    local operation=decrypt
    if [[ -e "$output" || -L "$output" ]]; then
        [[ -f "$output" && ! -L "$output" ]] || fail "输出路径已被占用：$output"
        operation=verify
        print -r -- "正在核对已有的 DMG：$output"
    else
        print -r -- "正在解密到：$output"
        (setopt noclobber; : > "$output") || fail "无法创建输出文件：$output"
        trap "/bin/rm -f ${(q)output}" EXIT
        trap 'exit 1' HUP INT TERM
    fi
    "$repo/.env/bin/python" -I - "$operation" "$image" "$output" "$record" <<'PY' || fail "DMG 处理未完成：$output"
import os
import re
import subprocess
import sys
import time
from pathlib import Path

operation, source_name, output_name, record = sys.argv[1:]
source, output = Path(source_name), Path(output_name)
key = Path(record).read_text(encoding="ascii").strip()
command = ["/usr/bin/aea", "decrypt", "-key-value", f"base64:{key}"]
terminal = sys.stderr.isatty()
last_update = None

def progress(count, total, label, *, complete=False):
    global last_update
    now = time.monotonic()
    if not complete and last_update is not None and now - last_update < (0.25 if terminal else 1):
        return
    last_update = now
    percent = 100 if complete else min(99, count * 100 // max(1, total))
    filled = percent // 5
    bar = "#" * filled + "-" * (20 - filled)
    line = f"{label} [{bar}] {percent:3}%  {count / 1e9:.2f} / {total / 1e9:.2f} GB"
    print(("\r" if terminal else "") + line, file=sys.stderr,
          end="\n" if complete or not terminal else "", flush=True)

if operation == "decrypt":
    # 仅读取首字节，取得 AEA 头中声明的完整明文长度。
    probe = subprocess.run(command + ["-v", "-range-size", "1", "-i", source, "-o", os.devnull],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env={**os.environ, "LC_ALL": "C"})
    match = re.search(rb"(?m)^\s*raw data size:\s*(\d+) B\s*$", probe.stdout)
    raw_size = int(match[1]) if probe.returncode == 0 and match else 0
    # 部分归档不提供明文长度。此时用共享的输入文件偏移统计实际读取量。
    with source.open("rb", buffering=0) as src:
        known_size = 0 < raw_size < (1 << 63)
        total = raw_size if known_size else os.fstat(src.fileno()).st_size
        label = "解密·已写入" if known_size else "解密·已读取"
        args = command + (["-i", source] if known_size else []) + ["-o", output]
        progress(0, total, label)
        with subprocess.Popen(args, stdin=src) as child:
            while True:
                try:
                    rc = child.wait(timeout=0.25)
                    break
                except subprocess.TimeoutExpired:
                    progress(output.stat().st_size if known_size else src.tell(), total, label)
        size = output.stat().st_size
        if rc or not size or (known_size and size != raw_size):
            sys.exit("\naea 解密失败或输出大小与归档声明不符。")
else:
    label = "核对·已匹配"
    with output.open("rb") as saved:
        total = os.fstat(saved.fileno()).st_size
        count = 0
        progress(count, total, label)
        with subprocess.Popen(command + ["-i", source], stdout=subprocess.PIPE) as child:
            while chunk := child.stdout.read(4 * 1024 * 1024):
                if saved.read(len(chunk)) != chunk:
                    child.kill()
                    sys.exit("\n已有 DMG 与解密结果不同。")
                count += len(chunk)
                progress(count, total, label)
            if child.wait() or count != total or not count:
                sys.exit("\n已有 DMG 未通过完整性核对。")
progress(total, total, label, complete=True)
PY
    if [[ "$operation" == decrypt ]]; then
        trap - EXIT HUP INT TERM
    fi
    print -r -- "已完成：$output"
)

open_dmg_and_export_bundles() {
    local repo=$1 dmg=$2
    [[ -f "$dmg" ]] || fail "找不到解密后的 DMG：$dmg"
    "$repo/.env/bin/python" -I - "$dmg" "$repo/Output" <<'PY'
import os
import plistlib
import signal
import subprocess
import sys
from contextlib import contextmanager
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory

image = Path(sys.argv[1]).resolve(strict=True)

def mount_points(info):
    return [entry["mount-point"] for entry in info.get("system-entities", [])
            if entry.get("mount-point") and os.path.isdir(entry["mount-point"])]

stop_signals = (signal.SIGINT, signal.SIGHUP, signal.SIGTERM)

def stop(signum, frame):
    sys.exit(128 + signum)

@contextmanager
def defer_interrupts():
    # 等 hdiutil 返回设备名或完成弹出，再响应中断。
    previous = signal.pthread_sigmask(signal.SIG_BLOCK, stop_signals)
    try:
        yield
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, previous)

@contextmanager
def mounted_volumes(image):
    attached = plistlib.loads(subprocess.check_output(["/usr/bin/hdiutil", "info", "-plist"]))
    volumes = []
    for item in attached.get("images", []):
        if item.get("image-path") and Path(item["image-path"]).resolve() == image:
            volumes.extend(mount_points(item))
    if volumes:
        yield volumes
        return

    device = None
    try:
        print(f"正在只读装载：{image}", file=sys.stderr, flush=True)
        with defer_interrupts():
            info = plistlib.loads(subprocess.check_output(
                ["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-plist", image]))
            # detach 接受镜像内的设备节点，即使此时没有可用的挂载点。
            device = next((entry["dev-entry"] for entry in info.get("system-entities", [])
                           if entry.get("dev-entry")), None)
            if not device:
                sys.exit(f"macOS 未返回镜像设备，无法自动弹出：{image}")
        volumes = mount_points(info)
        if not volumes:
            sys.exit("镜像已连接，但 macOS 未返回可打开的挂载点。")
        yield volumes
    finally:
        if device:
            with defer_interrupts():
                print(f"正在弹出镜像：{device}（{image.name}）", file=sys.stderr, flush=True)
                subprocess.run(["/usr/bin/hdiutil", "detach", device], stdout=sys.stderr, check=True)

def export_iphone_bundles(volumes, output):
    sources = set()
    for volume in volumes:
        for library in ("Library", "Libraries"):
            candidate = Path(volume) / "System" / library / "Carrier Bundles" / "iPhone"
            if candidate.is_dir():
                sources.add(candidate.resolve())
    if not sources:
        sys.exit("挂载卷中找不到 System/Library 或 System/Libraries 下的 Carrier Bundles/iPhone。")
    if len(sources) > 1:
        sys.exit("镜像中有多个 iPhone 运营商目录，无法确定来源：" + "、".join(map(str, sorted(sources))))
    source = sources.pop()
    output.mkdir(exist_ok=True)
    day = date.today().isoformat()
    prefix = day + "-"
    number = 1
    for entry in output.glob(prefix + "*"):
        suffix = entry.name.removeprefix(prefix)
        if suffix.isascii() and suffix.isdigit():
            number = max(number, int(suffix) + 1)
    destination = output / f"{day}-{number:03d}"
    print(f"正在复制：{source}", file=sys.stderr, flush=True)
    with TemporaryDirectory(prefix=".carrier-", dir=output) as staging:
        copied = Path(staging) / "iPhone"
        subprocess.run(["/usr/bin/ditto", source, copied], check=True)
        if os.path.lexists(destination):
            sys.exit(f"导出目录已被占用，请重试：{destination}")
        copied.rename(destination)
    print(f"已导出：{destination}", file=sys.stderr)
    return destination

for sig in stop_signals:
    signal.signal(sig, stop)
try:
    with mounted_volumes(image) as volumes:
        for volume in dict.fromkeys(volumes):
            subprocess.run(["/usr/bin/open", "-b", "com.apple.finder", volume], check=True)
            print(f"已在 Finder 打开：{volume}", file=sys.stderr)
        destination = export_iphone_bundles(volumes, Path(sys.argv[2]))
    print(destination)
except subprocess.CalledProcessError as error:
    sys.exit(f"{Path(error.cmd[0]).name} 执行失败，退出码 {error.returncode}。")
PY
}

confirm_bundle_conversion() {
    local answer
    while true; do
        print -r -- "是否将 $1 中的 .bundle 转成可双击打开的普通文件夹？可能需要额外时间。输入 y 转换，输入 n 停止。"
        IFS= read -r answer || fail "输入已结束，已保留原样导出的目录。"
        case "${answer:l}" in
            y) return 0 ;;
            n) return 1 ;;
        esac
    done
}

convert_carrier_bundles() (
    local repo=$1 exported=$2 scratch
    scratch=$(/usr/bin/mktemp -d "${exported:h}/.carrier-convert.XXXXXXXX") || fail "无法创建转换暂存目录。"
    trap "/bin/rm -rf ${(q)scratch}" EXIT
    /usr/bin/ditto "$exported" "$scratch/folders" || fail "复制到暂存目录失败。"
    "$repo/.env/bin/python" -I - "$scratch/folders" "$exported" "$scratch/converted.json" <<'PY' || fail "转换失败，导出目录已保留。"
import json
import os
import sys
from pathlib import Path

root, original, manifest = map(Path, sys.argv[1:])
bundles, links = set(), {}
for directory, dirs, files in os.walk(root):
    for name in dirs + files:
        entry = Path(directory, name)
        relative = entry.relative_to(root)
        if entry.is_symlink():
            links[relative] = os.readlink(entry)
        if name.lower().endswith(".bundle") and entry.is_dir():
            if len(name) == len(".bundle") or os.path.lexists(entry.with_suffix("")):
                sys.exit(f"去掉后缀后名称为空或重名，已停止：{relative}")
            bundles.add(relative)

def converted(relative):
    parts = list(relative.parts)
    for i in range(len(parts)):
        if Path(*relative.parts[:i+1]) in bundles:
            parts[i] = parts[i][:-len(".bundle")]
    return Path(*parts)

for old in sorted(bundles, key=lambda p: len(p.parts), reverse=True):
    (root / old).rename((root / old).with_suffix(""))

updated = 0
for old, target in links.items():
    current = converted(old)
    absolute = Path(os.path.normpath(original / old.parent / target))
    if not absolute.is_relative_to(original):
        continue
    previous_target = absolute.relative_to(original)
    new_target = converted(previous_target)
    if new_target == previous_target and current.parent == old.parent:
        continue
    link = root / current
    link.unlink()
    link.symlink_to(os.path.relpath(new_target, current.parent))
    updated += 1

paths = [str(root / converted(old)) for old in bundles]
manifest.write_text(json.dumps(paths), encoding="utf-8")
print(f"已转换 {len(paths)} 个 .bundle，更新 {updated} 个符号链接。正在检查 Finder 文件夹类型。", flush=True)
PY
    /usr/bin/swift - "$scratch/converted.json" "$scratch/folders" "$exported" <<'SWIFT' || fail "普通文件夹检查或目录替换失败。"
import Foundation
import Darwin

let args = CommandLine.arguments
let manifest = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let folders = try JSONDecoder().decode([String].self, from: manifest)
let staging = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath().path + "/"
for path in folders {
    let folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    guard folder.path.hasPrefix(staging) else {
        fputs("链接目标位于导出目录之外，已停止转换：\(path)\n", stderr)
        exit(1)
    }
    if try folder.resourceValues(forKeys: [.isPackageKey]).isPackage == true {
        // 个别目录的 Finder 元数据也可能将其标为包。
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        task.arguments = ["SetFile", "-a", "b", folder.path]
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus != 0 {
            fputs("无法清除包标志：\(path)\n", stderr)
            exit(1)
        }
    }
    let values = try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
    guard values.isDirectory == true, values.isPackage == false else {
        fputs("Finder 未将此项目识别为普通文件夹：\(path)\n", stderr)
        exit(1)
    }
}
// 在同一文件系统上一次性交换目录，验证失败或中断时保留完整导出。
guard renamex_np(args[2], args[3], UInt32(RENAME_SWAP)) == 0 else {
    perror("无法替换导出目录")
    exit(1)
}
SWIFT
    print -r -- "已完成普通文件夹转换：$exported"
)

finish_export() {
    local repo=$1 exported=$2
    if confirm_bundle_conversion "$exported"; then
        convert_carrier_bundles "$repo" "$exported" || return 1
    else
        print -r -- "在 Finder 中右键点击 .bundle，选择“显示包内容”。"
    fi
    print -r -- ".plist 文件可以直接双击打开。"
    print -r -- ".pri 文件请在 VS Code 中打开。"
    print -r -- "程序结束。"
}

main() {
    setopt extendedglob
    local repo="$HOME/Desktop/aeota" image python_bin image_key exported
    local downloads="$repo/Downloads"
    # 源码与固件均先在桌面所在磁盘暂存，以便下载成功后再移入目标位置。
    local scratch='' lock="${repo:h}/.aeota-run.lock"
    /usr/bin/shlock -p $$ -f "$lock" || fail "另一个准备程序正在使用 $repo，或无法创建锁文件。"
    trap "/bin/rm -f ${(q)lock}" EXIT
    scratch=$(/usr/bin/mktemp -d "${repo:h}/.aeota-work.XXXXXXXX")
    trap "/bin/rm -rf ${(q)scratch}; /bin/rm -f ${(q)lock}" EXIT
    prepare_repo "$repo" "$scratch"
    prepare_firmware "$downloads" "$repo/.aeota-pending" "$scratch"
    image=$(choose_image "$downloads")
    print -r -- "$image" > "$scratch/image-path.txt"
    mv -f "$scratch/image-path.txt" "$repo/image-path.txt"
    print -r -- "镜像路径已记录：$image"
    build_tools "$repo"
    if ! python_bin=$(find_python); then
        install_python "$scratch"
        python_bin=$(find_python) || fail "安装后仍未找到可用的 Python 3.10+。"
    fi
    prepare_python_env "$repo" "$python_bin"
    print -r -- "虚拟环境已就绪：$("$VIRTUAL_ENV/bin/python" --version)（$VIRTUAL_ENV）"
    image_key=$(read_image_key "$repo")
    print -r -- "$image_key"
    decrypt_image "$repo" "$image" "$image_key" "$scratch"
    exported=$(open_dmg_and_export_bundles "$repo" "${image%.aea}")
    finish_export "$repo" "$exported"
}

if [[ $ZSH_EVAL_CONTEXT == toplevel ]]; then
    main "$@"
fi
