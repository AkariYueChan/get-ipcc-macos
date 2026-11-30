#!/bin/zsh -f
set -eu
set -o pipefail

fail() {
    print -ru2 -- "$*"
    exit 1
}

clear_package_flag() {
    local folder=$1 hex flags new_byte
    # FinderInfo 的第 9 个字节包含 kHasBundle 位。保留其余 Finder 元数据。
    if hex=$(/usr/bin/xattr -px com.apple.FinderInfo "$folder" 2>/dev/null); then
        hex=${hex//[[:space:]]/}
        [[ ${#hex} -eq 64 ]] || fail "无法识别文件夹的 FinderInfo：$folder"
        flags=$(( 16#${hex[17,18]} ))
        if (( flags & 32 )); then
            printf -v new_byte '%02X' $(( flags & ~32 ))
            /usr/bin/xattr -wx com.apple.FinderInfo "${hex[1,16]}$new_byte${hex[19,64]}" "$folder"
        fi
    fi
}

main() (
    local desktop=$1
    local payload="$desktop/Payload" output="$desktop/Output.ipcc"
    local answer item name folder archive_folder scratch
    local -a entries
    [[ ! -L "$payload" && ( ! -e "$payload" || -d "$payload" ) ]] ||
        fail "无法创建文件夹，同名路径已被占用：$payload"
    /bin/mkdir -p "$payload"
    print -r -- "请将本次要打包的运营商 .bundle 或对应的普通文件夹拖入 $payload"
    while true; do
        print -r -- "等文件复制完成后，输入 y 并按回车开始打包。"
        IFS= read -r answer || fail "输入已结束，已取消打包。"
        [[ ${answer:l} == y ]] || continue
        entries=("$payload"/*(N))
        (( ${#entries} )) && break
        print -r -- "Payload 里还没有运营商文件夹。"
    done
    [[ ! -e "$output" && ! -L "$output" ]] || fail "桌面已有 Output.ipcc，请先移走或重命名，再运行脚本。"

    # 先检查全部名称，再改动桌面的输入文件夹。
    for item in "${entries[@]}"; do
        [[ -d "$item" && ! -L "$item" ]] || fail "请放入实际的运营商目录：$item"
        name=${item:t}
        if [[ ${name:l} == *.bundle ]]; then
            name=${name:r}
            [[ -n "$name" && ! -e "$payload/$name" && ! -L "$payload/$name" ]] ||
                fail "去掉 .bundle 后名称为空或与已有项目重名：$item"
        fi
    done

    scratch=$(/usr/bin/mktemp -d "$desktop/.ipcc-pack.XXXXXXXX")
    trap "/bin/rm -rf ${(q)scratch}" EXIT
    trap 'exit 1' HUP INT TERM
    /bin/mkdir "$scratch/Payload"
    for item in "${entries[@]}"; do
        name=${item:t}
        folder=$item
        if [[ ${name:l} == *.bundle ]]; then
            name=${name:r}
            folder="$payload/$name"
            /bin/mv -n "$item" "$folder"
            [[ ! -e "$item" ]] || fail "无法将 .bundle 改为普通文件夹：$item"
        fi
        clear_package_flag "$folder"
        # 桌面保留普通文件夹，IPCC 内使用运营商套件的 .bundle 目录名。
        archive_folder="$scratch/Payload/$name.bundle"
        [[ ! -e "$archive_folder" ]] || fail "包内的运营商目录重名：$name"
        /usr/bin/ditto --norsrc --noextattr --noacl --noqtn "$folder" "$archive_folder"
    done
    (
        cd "$scratch"
        /usr/bin/zip -q -r -X -y Output.zip Payload \
            -x '*/.DS_Store' '*/._*' '*/__MACOSX/' '*/__MACOSX/*'
        /usr/bin/unzip -tqq Output.zip
    )
    /bin/mv -n "$scratch/Output.zip" "$output"
    [[ ! -e "$scratch/Output.zip" && -f "$output" ]] || fail "无法保存 Output.ipcc，请检查桌面同名文件。"

    print -r -- "打包完成：$output"
    print -r -- "连接 iPhone，在爱思助手中打开“工具箱 → 更新 IPCC 文件”，选择本地 Output.ipcc。"
    print -r -- "请选择与手机型号、运营商和 iOS 大版本相同，小版本相近的配置。不匹配的包可能被拒绝或不生效。"
    print -r -- "IPCC 更新的是运营商设置。若未生效，请在“设置 → 通用 → 关于本机”核对运营商版本。"
    print -r -- "设备可能继续使用原配置。请勿依赖自动回退到初始默认包，安装结果和蜂窝网络状态以设备为准。"
)

if [[ $ZSH_EVAL_CONTEXT == toplevel ]]; then
    main "$HOME/Desktop"
fi
