#!/bin/bash
# ============================================================
# 综合维护菜单
# 单文件发布版由 bash build.sh 生成；请修改 src/ 或 vendor/ 中的源码。
# 目标平台：Debian 12/13、Ubuntu 22.04/24.04（apt 系）
# 用法：
#   sudo ./menu.sh
#   sudo bash <(curl -fsSL https://raw.githubusercontent.com/Snorbo/script-library/refs/heads/main/menu.sh)
# 结构：
#   通用工具 → 菜单与处理函数 → 内联模块 inline_* → 主循环
# ============================================================
export LANG=C.UTF-8
export LC_ALL=C.UTF-8
# 不使用 set -e：菜单类脚本需要容错，失败要提示而不是整体退出。
set -uo pipefail

# ---------------- 全局常量 ----------------
# 颜色
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# 版本号（显示在菜单标题）
VERSION='v1.12.1'

# 远端脚本基地址（z 快捷命令）
RAW_BASE='https://raw.githubusercontent.com/Snorbo/script-library/refs/heads/main'

# ---------------- 通用工具 ----------------
pause() {
    read -r -p "按回车键继续..." _ || true
}

# 通用输出
say() { printf '%s\n' "$*"; }
warn() { printf '%b\n' "${YELLOW}提示：$*${NC}" >&2; }
fail() { printf '%b\n' "${RED}错误：$*${NC}" >&2; return 1; }

# 检查命令是否存在
need_cmd() {
    command -v "$1" >/dev/null 2>&1
}

# 读取 /etc/os-release 中的字段值
os_value() {
    awk -F= -v k="$1" '$1==k { sub(/^[^=]+=/,""); gsub(/^"|"$/,""); print; exit }' /etc/os-release
}

# 确认当前系统是 Debian / Ubuntu 且 APT 可用
require_apt_os() {
    local id c
    id="$(os_value ID)"
    case "$id" in
        debian|ubuntu) ;;
        *) fail "此选项仅支持 Debian / Ubuntu（当前：${id:-未知}）。"; return 1 ;;
    esac
    for c in apt-get apt-cache dpkg; do
        need_cmd "$c" || { fail "缺少命令 ${c}，请先执行选项 16 安装基础包。"; return 1; }
    done
}

# JSON 解析依赖：jq 缺失时尝试自动安装
ensure_jq() {
    need_cmd jq && return 0
    echo -e "${YELLOW}缺少 jq，正在尝试安装...${NC}"
    if need_cmd apt-get; then
        apt-get update >/dev/null 2>&1 || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y jq >/dev/null 2>&1 || true
    fi
    if need_cmd jq; then
        echo -e "${GREEN}jq 已安装。${NC}"
        return 0
    fi
    echo -e "${RED}缺少 jq，无法解析 JSON 响应。请先执行选项 16 安装基础包。${NC}"
    return 1
}

# 运行远端脚本：先下载到临时文件校验，再执行；返回子脚本的真实退出码。
run_remote() {
    local url="$1"
    shift
    local tmp rc
    if ! need_cmd curl; then
        echo -e "${RED}缺少 curl，无法拉取脚本。请先执行选项 16 安装基础包。${NC}"
        return 1
    fi
    tmp="$(mktemp)" || { echo -e "${RED}无法创建临时文件。${NC}"; return 1; }
    if ! curl -fsSL --connect-timeout 10 --max-time 120 --retry 2 -o "$tmp" "$url"; then
        echo -e "${RED}下载失败：${url}${NC}"
        echo -e "${YELLOW}请检查网络/代理，或稍后重试。${NC}"
        rm -f "$tmp"
        return 1
    fi
    if [ ! -s "$tmp" ]; then
        echo -e "${RED}下载内容为空：${url}${NC}"
        rm -f "$tmp"
        return 1
    fi
    if ! bash -n "$tmp" 2>/dev/null; then
        echo -e "${RED}远端脚本语法检查未通过，已中止执行：${url}${NC}"
        rm -f "$tmp"
        return 1
    fi
    bash "$tmp" "$@"
    rc=$?
    rm -f "$tmp"
    return "$rc"
}

confirm() {
    local prompt="$1" answer
    read -r -p "${prompt}（y/N）：" answer || return 1
    [[ "$answer" =~ ^[Yy]$ ]]
}

# ---------------- z 快捷命令 ----------------
Z_TARGET='/usr/local/bin/z'

# 菜单自身的路径：$0 在 `bash <(curl ...)` 下是 /dev/fd/63，不能直接当文件路径用。
resolve_self_path() {
    local p="${BASH_SOURCE[0]:-$0}"
    if [ -f "$p" ] && [[ "$p" != /dev/fd/* ]] && [[ "$p" != /proc/self/fd/* ]]; then
        printf '%s\n' "$p"
        return 0
    fi
    printf '%s\n' ''
}
SCRIPT_PATH="$(resolve_self_path)"

write_z_wrapper() {
    # 写成 wrapper 而不是软链：脚本常以 `bash <(curl ...)` 方式运行，
    # 此时 $0 是 /dev/fd/63，软链会变成死链接。
    tee "$Z_TARGET" >/dev/null <<EOF
#!/bin/bash
exec bash <(curl -fsSL --connect-timeout 10 --max-time 120 '${RAW_BASE}/menu.sh')
EOF
    chmod 755 "$Z_TARGET"
}

# 安装快捷命令 z（写入 /usr/local/bin/z）
install_z_shortcut() {
    if [ -n "$SCRIPT_PATH" ]; then
        local self_abs
        self_abs="$(cd "$(dirname -- "$SCRIPT_PATH")" && pwd)/$(basename -- "$SCRIPT_PATH")"
        tee "$Z_TARGET" >/dev/null <<EOF
#!/bin/bash
exec bash '${self_abs}'
EOF
        chmod 755 "$Z_TARGET"
    else
        write_z_wrapper
    fi
    if [ -x "$Z_TARGET" ]; then
        echo -e "${GREEN}已安装快捷命令：z（$Z_TARGET）${NC}"
        echo -e "${GREEN}现在可以直接输入 z 启动这个菜单${NC}"
    else
        echo -e "${RED}安装失败，请检查 $Z_TARGET 的写入权限。${NC}"
        return 1
    fi
}

# 解除快捷命令 z
remove_z_shortcut() {
    local rc=0
    rm -f "$Z_TARGET" || rc=$?
    unalias z 2>/dev/null || true
    # 只处理在行的 alias z，两种写法都覆盖
    sed -i -E '/^[[:space:]]*alias[[:space:]]+z=/d' "$HOME/.bashrc" 2>/dev/null || true
    sed -i -E '/^[[:space:]]*alias[[:space:]]+z=/d' "$HOME/.zshrc" 2>/dev/null || true
    hash -r 2>/dev/null || true
    echo -e "${GREEN}已解绑快捷命令 z（已删除 $Z_TARGET 及 ~/.bashrc、~/.zshrc 中的 alias z）${NC}"
    return "$rc"
}

# ---------------- 菜单 ----------------
# 编号 | 分组 | 标题 | 类型 | 处理函数 | 可选开场白（省略用“执行：标题...”，- 表示不输出）
# action 单项操作，interactive 交互脚本，submenu 二级菜单；三者都保留原始标准输入。
readonly -a MENU_ITEMS=(
    '1|配置SSH|修改 SSH 连接端口|action|inline_ssh_port'
    '2|配置SSH|启用 SSH 密钥连接|submenu|inline_ssh_key'
    '3|检测脚本与相关配置|禁用 IPQS（写入 hosts）|action|disable_ipqs|执行：禁用 IPQS（修改 /etc/hosts）...'
    '4|检测脚本与相关配置|空出 53 端口|action|free_dns_port'
    '5|检测脚本与相关配置|调用 IP 质量检测脚本|interactive|check_ip_quality|-'
    '6|检测脚本与相关配置|查看 ippure 评分|action|show_ippure_score|-'
    '7|检测脚本与相关配置|调用 NodeQuality 检测脚本|interactive|run_nodequality|执行：NodeQuality 检测...'
    '8|安装应用|安装 nexttrace|interactive|install_nexttrace'
    '9|安装应用|安装 3x-ui 面板|interactive|install_3x_ui|执行：安装 3x-ui 面板（官方安装脚本，最新版）...'
    '10|系统相关|配置系统更新|action|update_system|执行：系统更新...'
    '11|系统相关|查看系统信息|action|inline_sys_info'
    '12|系统相关|系统清理|action|clean_system'
    '13|系统相关|设置虚拟内存|submenu|inline_swap'
    '14|额外选项|安装快捷命令 z（可直接输入 z 启动菜单）|action|install_z_shortcut|安装快捷命令 z ...'
    '15|额外选项|解除快捷命令 z|action|remove_z_shortcut|-'
    '16|额外选项|安装基础包|action|install_base_packages|执行：安装基础工具...'
    '17|额外选项|配置ufw防火墙|submenu|inline_ufw|执行：配置 ufw 防火墙...'
    '99|额外选项|端口备忘|action|show_port_notes|执行：查看端口备忘...'
    '0||退出脚本|exit|'
)

# 从退出项 0 开始合并连续编号，末尾的空值负责输出最后一个区间。
menu_choice_hint() {
    local id first=0 last=0 sep=''
    for id in "${MENU_ITEMS[@]%%|*}" ''; do
        [[ "$id" == 0 ]] && continue
        if [[ -z "$id" ]] || (( id != last + 1 )); then
            printf '%s%s' "$sep" "$first"
            if (( first != last )); then printf -- '-%s' "$last"; fi
            sep=' 或 '
            first="$id"
        fi
        last="$id"
    done
}

print_logo() {
    if command -v figlet >/dev/null 2>&1; then
        figlet -f standard "SNORBO"
    elif command -v toilet >/dev/null 2>&1; then
        toilet -f standard "SNORBO"
    else
        cat <<'EOF'
  SSS  N   N  OOO  RRRR  BBB    OOO
 S     NN  N O   O R   R B   B O   O
  SSS  N N N O   O RRRR  BBBB  O   O
     S N  NN O   O R R   B   B O   O
  SSS  N   N  OOO  R  R  BBBB   OOO
EOF
    fi
}

# 顶部横幅：上分隔线 + 艺术字 + 标题 + 下分隔线
print_banner() {
    echo -e "${BLUE}========================================${NC}"
    print_logo
    echo -e "${GREEN}        综合面板  ${VERSION}${NC}"
    echo -e "${BLUE}========================================${NC}"
}

show_menu() {
    local item menu_id menu_group menu_title menu_previous_group=''
    clear
    print_banner
    for item in "${MENU_ITEMS[@]}"; do
        IFS='|' read -r menu_id menu_group menu_title _ <<< "$item"
        if [[ -n "$menu_group" && "$menu_group" != "$menu_previous_group" ]]; then
            printf '%s\n' "------${menu_group}"
        fi
        menu_previous_group="$menu_group"
        printf '%s. %s\n' "$menu_id" "$menu_title"
    done
    echo -e "${BLUE}========================================${NC}"
    printf '请输入选项 [%s]: ' "$1"
}

# 统一等待一次再回主菜单；操作中的确认、安装器输入、子菜单内暂停仍由各功能负责。
run_option() {
    local menu_handler="$1" menu_intro="$2" menu_rc
    clear
    print_banner
    if [[ "$menu_intro" != '-' ]]; then
        printf '%b%s%b\n' "$YELLOW" "$menu_intro" "$NC"
    fi
    "$menu_handler"
    menu_rc=$?
    pause
    return "$menu_rc"
}

# 用户输入只与登记的编号做字面比较，不当作命令或数组下标。
run_menu_choice() {
    local menu_item menu_title menu_type menu_handler menu_intro
    for menu_item in "${MENU_ITEMS[@]}"; do
        [[ "$1" == "${menu_item%%|*}" ]] || continue
        IFS='|' read -r _ _ menu_title menu_type menu_handler menu_intro <<< "$menu_item"
        case "$menu_type" in
            exit) echo -e "${GREEN}${menu_title}。${NC}"; exit 0 ;;
            action|interactive|submenu)
                run_option "$menu_handler" "${menu_intro:-执行：${menu_title}...}"
                return ;;
            *) fail "未知菜单类型：$menu_type"; return 1 ;;
        esac
    done
    echo -e "${RED}无效选项，请重新输入。${NC}"
    sleep 1
    return 0
}

# 禁用 IPQS
disable_ipqs() {
    if [ "$(id -u)" -ne 0 ]; then
        echo -e "${RED}需要 root 权限（请用 sudo 运行）。${NC}"
        return 1
    fi
    local hosts='/etc/hosts'
    if [ ! -w "$hosts" ]; then
        echo -e "${RED}无法写入 $hosts（请以 root 运行）。${NC}"
        return 1
    fi

    # 已有记录说明之前写过，不再重复备份
    local stamp
    stamp="$(date +%Y%m%d-%H%M%S)"
    if ! grep -q 'ipqualityscore\.com' "$hosts"; then
        if ! cp -a "$hosts" "${hosts}.bak.${stamp}" 2>/dev/null; then
            echo -e "${RED}备份 ${hosts} 失败，已中止以防误改。${NC}"
            return 1
        fi
    fi

    # 删掉旧记录再重写，保证重复执行结果一致
    sed -i '/ipqualityscore\.com/d' "$hosts"
    # 原文件末尾没有换行时先补一个，否则新记录会拼到最后一行后面
    if [ -s "$hosts" ] && [ -n "$(tail -c 1 "$hosts")" ]; then
        printf '\n' >> "$hosts"
    fi
    cat >> "$hosts" <<'HOSTS'
127.0.0.1 ipqualityscore.com
127.0.0.1 www.ipqualityscore.com
127.0.0.1 api.ipqualityscore.com
HOSTS

    if ! grep -qx '127\.0\.0\.1 api\.ipqualityscore\.com' "$hosts"; then
        echo -e "${RED}写入失败，请检查 /etc/hosts 状态。${NC}"
        return 1
    fi

    # 刷新域名缓存，让改动立即生效（Ubuntu 默认 systemd-resolved，Debian 视安装情况）
    if command -v resolvectl >/dev/null 2>&1; then
        resolvectl flush-caches >/dev/null 2>&1 || true
    elif command -v systemd-resolve >/dev/null 2>&1; then
        systemd-resolve --flush-caches >/dev/null 2>&1 || true
    fi
    if command -v nscd >/dev/null 2>&1; then
        nscd -i hosts >/dev/null 2>&1 || true
    fi

    echo -e "${GREEN}完成：已写入 3 条 ipqualityscore.com 记录（指向 127.0.0.1）。${NC}"
    echo -e "${YELLOW}注意：这会影响任何依赖该域名解析的程序（含本机的 IP 质量检测）。${NC}"
}

# 空出 53 端口
free_dns_port() {
    # 目的：释放 TCP/UDP 53，供自建 DNS 使用（AdGuard Home、dnsmasq 等）
    # 兼容：Ubuntu 默认的 systemd-resolved，Debian 常见的 dnsmasq/bind9/unbound
    if [ "$(id -u)" -ne 0 ]; then
        echo -e "${RED}需要 root 权限（请用 sudo 运行）。${NC}"
        return 1
    fi

    local holders
    holders="$(ss -lntup 2>/dev/null | grep -E ':53[[:space:]]' || true)"
    if [ -z "$holders" ]; then
        echo -e "${GREEN}53 端口当前空闲，无需处理。${NC}"
        return 0
    fi
    echo -e "${YELLOW}当前占用 53 端口的监听：${NC}"
    printf '%s\n' "$holders"

    local up_dns down_dns dns_line
    read -r -p "上游 DNS1 [默认 1.1.1.1]: " up_dns
    up_dns="${up_dns:-1.1.1.1}"
    read -r -p "上游 DNS2 [默认 8.8.8.8，留空则只用一个]: " down_dns
    dns_line="$up_dns"
    [ -n "$down_dns" ] && dns_line="$up_dns $down_dns"

    local stamp
    stamp="$(date +%Y%m%d-%H%M%S)"

    # 情况一：systemd-resolved（Ubuntu 默认；Debian 装了就同样适用）
    if command -v systemctl >/dev/null 2>&1 &&
        systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        echo -e "${BLUE}→ 关闭 systemd-resolved 的 53 端口监听（保留其解析能力）...${NC}"
        mkdir -p /etc/systemd/resolved.conf.d
        cat > /etc/systemd/resolved.conf.d/99-menu-nostub.conf <<EOF
[Resolve]
DNS=${dns_line}
DNSStubListener=no
EOF
        if ! systemctl restart systemd-resolved; then
            echo -e "${RED}systemd-resolved 重启失败，正在回滚...${NC}"
            rm -f /etc/systemd/resolved.conf.d/99-menu-nostub.conf
            systemctl restart systemd-resolved >/dev/null 2>&1 || true
            return 1
        fi
        # stub 关闭后，让 resolv.conf 指向 resolved 的真实上游结果
        if [ -e /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ]; then
            cp -a /etc/resolv.conf "/etc/resolv.conf.bak.${stamp}" 2>/dev/null || true
        fi
        ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf

    else
        # 情况二：Debian 常见做法——由 dnsmasq/bind9/unbound 等占用 53，直接停用
        local unit=''
        if command -v systemctl >/dev/null 2>&1; then
            local u
            for u in dnsmasq named unbound pihole-FTL AdGuardHome coredns; do
                if systemctl is-active --quiet "$u" 2>/dev/null; then
                    unit="$u"
                    break
                fi
            done
        fi

        if [ -z "$unit" ]; then
            echo -e "${RED}未识别到可自动处理的 DNS 服务（未装 systemd-resolved，也没有已知 DNS 服务在运行）。${NC}"
            echo -e "${YELLOW}请按上面的监听信息手动停止占用 53 的进程后重试。${NC}"
            return 1
        fi

        echo -e "${YELLOW}检测到 ${unit} 正在占用 53 端口。${NC}"
        if ! confirm "停止并禁用 ${unit}"; then
            echo '已取消。'
            return 0
        fi
        if ! systemctl disable --now "$unit"; then
            echo -e "${RED}停止 ${unit} 失败，请手动处理：systemctl disable --now ${unit}${NC}"
            return 1
        fi
        # 停掉本地 DNS 后，resolv.conf 要指回上游，否则域名解析会中断
        if [ -e /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ]; then
            cp -a /etc/resolv.conf "/etc/resolv.conf.bak.${stamp}" 2>/dev/null || true
        fi
        rm -f /etc/resolv.conf
        {
            for ns in $dns_line; do
                echo "nameserver $ns"
            done
            echo 'options edns0 trust-ad'
        } > /etc/resolv.conf
        echo -e "${YELLOW}已将 /etc/resolv.conf 指向上游 DNS：${dns_line}${NC}"
    fi

    echo
    if ss -lntup 2>/dev/null | grep -qE ':53[[:space:]]'; then
        echo -e "${RED}53 端口仍被占用，请检查：ss -lntup | grep :53${NC}"
        return 1
    fi
    echo -e "${GREEN}完成：53 端口已空出，可分配给自建 DNS。${NC}"
    echo -e "${YELLOW}若之后域名解析异常，请检查 /etc/resolv.conf 是否指向可用上游。${NC}"
}

# ---------- IPPure 响应解析（jq 过滤器）----------

# 只接受 IPv4 出口；isBroadcast 为 true 视为广播 IP，
# 为 false 视为住宅 IP（接口对普通地址一律给 false）。字段缺失时显示未知。
ippure_reader() {
    cat <<'JQ'
def t: if . == null then "未知"
       elif (type == "string") and (length > 0) then .
       else tostring end;
def score: if type == "number" then tostring
           elif (type == "string") and (length > 0) then .
           else "未知" end;
def iptype:
    if .isBroadcast == true then "广播IP"
    elif .isBroadcast == false then "住宅IP/商宽IP"
    else "未知（接口未返回该字段）" end;
select(type == "object" and .ip != null) |
select(.ip | contains(":") | not) |
"本机IPv4地址：\(.ip | t)",
"ASN：\(if .asn == null then "未知"
        else "AS" + (.asn | tostring)
             + (if .asOrganization then " " + (.asOrganization | t) else "" end)
        end)",
"所属地区：\(.city | t), \(.region | t), \(.country | t)",
"Ippure评分：\(.fraudScore | score)",
"IP类型：\(iptype)"
JQ
}

# IP 质量检测（IPQuality：https://github.com/xykt/IPQuality）
# -f 让报告显示完整 IP
check_ip_quality() {
    inline_ipquality -f
}

# 查看 ippure 评分（my.ippure.com，仅 IPv4）
show_ippure_score() {
    if ! need_cmd curl; then
        echo -e "${RED}缺少 curl，无法查询。请先执行选项 16 安装基础包。${NC}"
        return 1
    fi
    ensure_jq || return 1

    local json out
    json="$(curl -q -fsSL --proto '=https' --proto-redir '=https' \
        --connect-timeout 8 --max-time 20 --max-filesize 65536 \
        -4 'https://my.ippure.com/v1/info' 2>/dev/null)"
    if [ -z "$json" ]; then
        echo -e "${RED}查询失败，请检查网络连通性。${NC}"
        return 1
    fi
    out="$(printf '%s' "$json" | jq -r "$(ippure_reader)" 2>/dev/null)"
    if [ -n "$out" ]; then
        printf '%s\n' "$out"
    else
        echo -e "${RED}未获取到本机 IPv4 出口信息（可能没有 IPv4 地址或走了代理）。${NC}"
        return 1
    fi
}

# NodeQuality 检测
run_nodequality() {
    local rc
    if run_remote 'https://run.NodeQuality.com'; then
        echo -e "${GREEN}完成。${NC}"
    else
        rc=$?
        echo -e "${RED}检测脚本执行失败。${NC}"
        return "$rc"
    fi
}

# 安装 nexttrace
install_nexttrace() {
    local rc
    if run_remote 'https://nxtrace.org/nt'; then
        echo -e "${GREEN}完成。${NC}"
    else
        rc=$?
        echo -e "${RED}安装脚本执行失败，若因官方地址不可达可尝试：bash <(curl -fsSL https://raw.githubusercontent.com/nxtrace/NTrace-core/main/install.sh)${NC}"
        return "$rc"
    fi
}

# ---------- 3x-ui 去广告与 Xray 内核更新辅助 ----------

# 将 uname -m 映射为 Xray 发布包使用的架构标识
xray_arch_info() {
    local key="$1"
    case "$(uname -m)" in
        x86_64|amd64) echo "${key}-amd64" ;;
        aarch64|arm64|armv8*) echo "${key}-arm64" ;;
        armv7*|armv7) echo "${key}-arm32" ;;
        i386|i486|i586|i686|i*86|x86) echo "${key}-386" ;;
        s390x) echo "${key}-s390x" ;;
        *) return 1 ;;
    esac
}

# 去除 3x-ui 内置广告与赞助（与版本无关的等长二进制补丁）
# 做法：赞助接口 URL 指向不可达回环地址，并清空 /sponsors 路由与命令面板入口
xui_patch_sponsors() {
    local bin="${XUI_MAIN_FOLDER:-/usr/local/x-ui}/x-ui"
    if ! need_cmd python3; then
        echo -e "${RED}缺少 python3，无法应用去广告补丁。请先执行选项 16 安装基础包。${NC}"
        return 1
    fi
    if [ ! -f "$bin" ]; then
        echo -e "${RED}找不到 3x-ui 主程序：${bin}${NC}"
        return 1
    fi
    python3 - "$bin" <<'PY'
import os, re, sys

BIN = sys.argv[1]
data = bytearray(open(BIN, 'rb').read())
orig_size = len(data)
changes = []

def unreachable(n):
    base = b'http://127.0.0.1:1/'
    if n <= len(base):
        return base[:n]
    return base + b'x' * (n - len(base))

def patch_url_at(start, length, label):
    old = bytes(data[start:start + length])
    new = unreachable(length)
    data[start:start + length] = new
    changes.append((label, start, length, old[:80]))

# 赞助接口 URL 指向不可达地址
targets = []
for needle in (b'sponsors.json', b'/3X/logos/'):
    idx = 0
    while True:
        idx = data.find(needle, idx)
        if idx == -1:
            break
        start = data.rfind(b'http', max(0, idx - 200), idx)
        if start != -1 and (idx - start) < 200:
            end = idx + len(needle)
            targets.append((start, end - start))
        idx += len(needle)
for start, length in sorted(set(targets)):
    url = bytes(data[start:start + length])
    if b'sponsor' not in url.lower():
        continue
    if url.startswith(b'http://127.0.0.1:1/'):
        continue
    patch_url_at(start, length, 'sponsor-url')

# 清空 /sponsors 前端路由入口
route_re = re.compile(rb'\{path:`/sponsors`,titleKey:`menu\.[^`]*`,icon:[^,]*?,component:[^,}]*\}')
for m in route_re.finditer(bytes(data)):
    s, e = m.start(), m.end()
    prev = bytes(data[s - 1:s])
    nxt = bytes(data[e:e + 1])
    if prev not in (b',', b'[') or nxt not in (b']', b','):
        continue
    data[s:e] = b' ' * (e - s)
    changes.append(('route', s, e - s, m.group()[:80]))

# 清空命令面板里的 /sponsors 关键词入口
pal_re = re.compile(rb'"/sponsors":\[[^\]]*\]')
for m in pal_re.finditer(bytes(data)):
    s, e = m.start(), m.end()
    nxt = bytes(data[e:e + 1])
    if nxt not in (b',', b'}'):
        continue
    data[s:e] = b' ' * (e - s)
    changes.append(('palette', s, e - s, m.group()[:80]))

if not changes:
    print('未发现需要处理的广告/赞助内容（可能已处理过）。')
    sys.exit(0)
if len(data) != orig_size:
    sys.exit('补丁长度异常，未写入。')
if bytes(data).find(b'MHSanaei/sponsors') != -1 or bytes(data).find(b'path:`/sponsors`') != -1:
    sys.exit('仍存在广告标记，未写入。')

st = os.stat(BIN)
tmp = BIN + '.patched'
open(tmp, 'wb').write(bytes(data))
os.chmod(tmp, st.st_mode & 0o7777)
os.chown(tmp, st.st_uid, st.st_gid)
os.replace(tmp, BIN)
print('已去除广告/赞助，共 %d 处。' % len(changes))
PY
}

# 更新 Xray 内核到 XTLS/Xray-core 最新稳定版（校验 SHA-256）
xui_update_xray() (
    local root="${XUI_MAIN_FOLDER:-/usr/local/x-ui}" arch_info asset bin tag base work zip dgst expected actual latest_url
    local c
    for c in curl python3 sha256sum; do
        need_cmd "$c" || { echo -e "${RED}缺少命令 ${c}，请先执行选项 16 安装基础包。${NC}"; return 1; }
    done
    arch_info="$(xray_arch_info xray-linux)" || {
        echo -e "${RED}不支持的 CPU 架构：$(uname -m)${NC}"
        return 1
    }
    case "${arch_info#xray-linux-}" in
        amd64) asset='Xray-linux-64.zip' ;;
        arm64) asset='Xray-linux-arm64-v8a.zip' ;;
        arm32) asset='Xray-linux-arm32-v7a.zip' ;;
        386) asset='Xray-linux-32.zip' ;;
        s390x) asset='Xray-linux-s390x.zip' ;;
        *) echo -e "${RED}不支持的 CPU 架构：$(uname -m)${NC}"; return 1 ;;
    esac
    bin="$root/bin/$arch_info"

    tag="$(curl -fsSL --connect-timeout 10 --max-time 30 https://api.github.com/repos/XTLS/Xray-core/releases/latest 2>/dev/null |
        sed -nE 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n1)"
    if [ -z "$tag" ]; then
        latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' --connect-timeout 10 --max-time 30 https://github.com/XTLS/Xray-core/releases/latest 2>/dev/null)"
        tag="${latest_url##*/tag/}"
    fi
    case "$tag" in
        v[0-9]*) ;;
        *) echo -e "${RED}无法获取 Xray 最新版本号（${tag:-空}）。${NC}"; return 1 ;;
    esac

    work="$(mktemp -d)" || return 1
    trap 'rm -rf -- "${work:-}"' EXIT
    zip="$work/$asset"
    dgst="$work/$asset.dgst"
    base="https://github.com/XTLS/Xray-core/releases/download/$tag"
    echo -e "${YELLOW}下载 Xray ${tag}（${asset}）...${NC}"
    if ! curl -fsSL --retry 2 --connect-timeout 15 --max-time 180 -o "$zip" "$base/$asset"; then
        echo -e "${RED}下载 Xray 失败：${base}/${asset}${NC}"
        return 1
    fi
    if ! curl -fsSL --retry 2 --connect-timeout 15 --max-time 60 -o "$dgst" "$base/$asset.dgst"; then
        echo -e "${RED}下载 Xray 校验文件失败。${NC}"
        return 1
    fi
    expected="$(grep -oE '[a-f0-9]{64}' "$dgst" | head -n1)"
    actual="$(sha256sum "$zip" | awk '{print $1}')"
    if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
        echo -e "${RED}Xray 安装包 SHA-256 校验失败。${NC}"
        return 1
    fi
    if ! python3 - "$zip" "$work/xray" <<'PY'
import sys, zipfile

zip_path, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(zip_path) as z:
    names = [n for n in z.namelist() if n == 'xray' or n.endswith('/xray')]
    if not names:
        sys.exit('Xray 压缩包中找不到 xray 可执行文件')
    with z.open(names[0]) as src, open(out, 'wb') as dst:
        dst.write(src.read())
PY
    then
        echo -e "${RED}解压 Xray 失败。${NC}"
        return 1
    fi
    [ -s "$work/xray" ] || { echo -e "${RED}Xray 可执行文件为空。${NC}"; return 1; }
    chmod +x "$work/xray"

    mkdir -p "$root/bin" || return 1
    if ! install -m 0755 "$work/xray" "$bin.new.$$" || ! mv -f "$bin.new.$$" "$bin"; then
        rm -f "$bin.new.$$"
        echo -e "${RED}写入 ${bin} 失败。${NC}"
        return 1
    fi
    echo -e "${YELLOW}Xray 版本：$("$bin" -version 2>&1 | head -n1)${NC}"
    echo -e "${GREEN}Xray 已更新到 ${tag}。${NC}"
)

# 安装 3x-ui 面板（官方安装脚本 + 去广告 + 最新 Xray 内核）
install_3x_ui() {
    local rc=0
    if [ "$(id -u)" -ne 0 ]; then
        echo -e "${RED}需要 root 权限（请用 sudo 运行）。${NC}"
        return 1
    fi
    # 官方安装脚本交互式完成面板安装（数据库/端口/SSL 等选项由脚本自行询问）
    run_remote 'https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh' || rc=$?
    if (( rc != 0 )); then
        echo -e "${RED}官方安装脚本执行失败或已中止。${NC}"
        return "$rc"
    fi

    local root="${XUI_MAIN_FOLDER:-/usr/local/x-ui}"
    if [ ! -x "$root/x-ui" ]; then
        echo -e "${RED}未找到 ${root}/x-ui，无法继续去广告和更新内核。${NC}"
        return 1
    fi
    echo -e "${BLUE}→ 停止 x-ui 服务...${NC}"
    systemctl stop x-ui 2>/dev/null || true

    echo -e "${BLUE}→ 去除 3x-ui 广告与赞助...${NC}"
    if xui_patch_sponsors; then
        echo -e "${GREEN}去广告完成。${NC}"
    else
        echo -e "${YELLOW}去广告补丁未成功，原程序未修改；可稍后手动处理。${NC}"
    fi

    echo -e "${BLUE}→ 更新 Xray 内核到最新稳定版...${NC}"
    if xui_update_xray; then
        echo -e "${GREEN}Xray 内核更新完成。${NC}"
    else
        echo -e "${YELLOW}Xray 内核更新未完成，继续使用安装包内置版本。${NC}"
    fi

    echo -e "${BLUE}→ 启动 x-ui 服务...${NC}"
    if ! systemctl start x-ui 2>/dev/null && ! systemctl restart x-ui 2>/dev/null; then
        echo -e "${RED}x-ui 启动失败，请检查：journalctl -u x-ui -n 50 --no-pager${NC}"
        return 1
    fi
    sleep 2
    if systemctl is-active --quiet x-ui; then
        echo -e "${GREEN}x-ui 已启动。${NC}"
    else
        echo -e "${RED}x-ui 未处于运行状态，请检查：journalctl -u x-ui -n 50 --no-pager${NC}"
        rc=1
    fi
    local xray_bin
    xray_bin="$(xray_arch_info xray-linux)" || xray_bin=''
    echo -e "${YELLOW}面板版本：$("$root/x-ui" -v 2>/dev/null || echo 未知)${NC}"
    if [ -n "$xray_bin" ] && [ -x "$root/bin/$xray_bin" ]; then
        echo -e "${YELLOW}Xray 版本：$("$root/bin/$xray_bin" -version 2>/dev/null | head -n1 || echo 未知)${NC}"
    fi
    return "$rc"
}

# ---------- 系统更新辅助（Debian / Ubuntu）----------

# 检查指定挂载点可写且剩余空间不少于指定 MiB
check_mount_space() {
    local mb opts
    opts="$(findmnt -nro OPTIONS -T "$1")" || return 1
    [[ ",$opts," == *,rw,* ]] || { fail "$1 未以读写方式挂载。"; return 1; }
    mb="$(df -Pk "$1" | awk 'NR==2 && $4~/^[0-9]+$/ {print int($4/1024)}')" || return 1
    [[ $mb =~ ^[0-9]+$ ]] || return 1
    say "$1 可用 ${mb} MiB"
    (( mb >= $2 )) || { fail "$1 余量低于 ${2} MiB。"; return 1; }
}

# 宿主机引导检查：内核与 initrd 配对、GRUB 菜单引用完整
check_host_boot() {
    local mounts p v rel count=0 cfg=/boot/grub/grub.cfg referenced=0
    findmnt --verify || return 1
    mounts="$(findmnt -srno TARGET)" || { fail '无法读取 fstab 挂载表。'; return 1; }
    for p in /usr /var /boot /boot/efi /efi; do
        if [[ $'\n'${mounts}$'\n' == *$'\n'"${p}"$'\n'* ]]; then
            findmnt -rn -M "$p" >/dev/null || { fail "未挂载：$p"; return 1; }
            case $p in /boot/efi|/efi) check_mount_space "$p" 16 || return 1 ;; esac
        fi
    done
    check_mount_space /boot 200 || return 1
    rel="$(uname -r)" || return 1
    for p in /boot/vmlinuz-* /boot/vmlinux-*; do
        [[ -e $p ]] || continue
        v=${p#*-}
        if [[ ! -s $p || ! -s /boot/initrd.img-$v ]]; then
            fail "内核或 initrd 不完整：$v"; return 1
        fi
        if [[ -f $cfg ]] && awk -v k="${p##*/}" -v ram="initrd.img-$v" '
            $1=="menuentry" {match_kernel=0}
            $1 ~ /^linux(efi|16)?$/ {sub(/^.*\//,"",$2); match_kernel=($2==k)}
            match_kernel && $1 ~ /^initrd(efi|16)?$/ {for(i=2;i<=NF;i++) {sub(/^.*\//,"",$i); if ($i==ram) ok=1}}
            END {exit !ok}' "$cfg"; then referenced=1; fi
        ((count+=1))
    done
    (( count )) || { fail '未发现传统内核与 initrd 组合；若使用 UKI 等请人工核实。'; return 1; }
    if [[ ! -s /boot/initrd.img-$rel ]]; then warn "未找到运行中内核 $rel 的回退镜像。"; fi
    if [[ -d /boot/grub ]] || need_cmd update-grub; then
        grep -Eq '^[[:space:]]*menuentry[[:space:]]' "$cfg" || { fail 'GRUB 配置缺失或无菜单项。'; return 1; }
        (( referenced )) || { fail '未确认 GRUB 引用有效内核及对应 initrd，请人工核实。'; return 1; }
        if need_cmd grub-script-check; then grub-script-check "$cfg" || return 1; fi
    else
        warn '非 GRUB 环境，请人工核实引导项。'
    fi
    say "内核与 initrd 文件配对：${count} 组。"
}

# 升级前后检查：包状态、磁盘空间、nologin、引导完整性
check_system_before_update() {
    local audit bad=0 c
    for c in dpkg apt-get findmnt df awk; do
        need_cmd "$c" || { fail "缺少命令 ${c}，请先执行选项 16 安装基础包。"; return 1; }
    done
    audit="$(dpkg --audit)" || return 1
    if [[ -n $audit ]]; then warn "$audit"; bad=1; fi
    apt-get -s check || bad=1
    check_mount_space / 512 || bad=1
    check_mount_space /var 512 || bad=1
    if [[ -e /etc/nologin || -e /run/nologin ]]; then warn '检测到 nologin，可能阻止远程登录。'; bad=1; fi
    if [[ -e /.dockerenv || -e /run/.containerenv || -e /run/systemd/container ]] ||
       { need_cmd systemd-detect-virt && systemd-detect-virt --quiet --container; }; then
        warn '容器或 WSL：仅检查用户空间，宿主机引导未检查。'
    else
        check_host_boot || bad=1
    fi
    if [[ -e /run/reboot-required ]]; then warn '系统请求重启；请另行安排。'; fi
    (( !bad )) || { warn '检查未通过或不完整，请勿直接重启。'; return 1; }
    say '已检查项未发现阻断问题；不保证能引导，请保留控制台。'
}

# 拦截指向其他代号的官方源（包括 stable 别名已切到下一代的情形）
check_apt_suites() {
    local code id
    code="$(os_value VERSION_CODENAME)" || return 1
    id="$(os_value ID)" || return 1
    [[ -n $code ]] || return 1
    apt-cache policy | awk -v code="$code" -v id="$id" '
        /^[[:space:]]*release / {
            sub(/^.*release /, ""); n=split($0,a,","); o=c=""
            for(i=1;i<=n;i++) {
                if(a[i]~/^o=/) o=substr(a[i],3)
                if(a[i]~/^n=/) c=substr(a[i],3)
            }
            if(o=="Debian" || o=="Ubuntu") {
                seen=1
                if(tolower(o)!=id || (c!=code && index(c,code "-")!=1)) bad=1
            }
        }
        END {exit (!seen || bad)}'
}

# 配置系统更新：临时目录只在这里创建和清理，取消和失败共用退出路径。
update_system() {
    require_apt_os || return 1
    local c work rc
    for c in apt-cache tee cmp; do
        need_cmd "$c" || { echo -e "${RED}缺少命令 ${c}，请先执行选项 16 安装基础包。${NC}"; return 1; }
    done
    work="$(mktemp -d)" || { echo -e "${RED}无法创建临时目录。${NC}"; return 1; }
    run_system_update "$work"
    rc=$?
    rm -rf -- "$work"
    return "$rc"
}

run_system_update() {
    local work="$1" p
    local -a args=(--no-remove --with-new-pkgs upgrade)
    check_system_before_update || return 1
    echo -e "${YELLOW}提示：仅更新当前发行版，允许新增依赖，禁止移除软件包。请确认已有主机快照及控制台。${NC}"
    if ! confirm '刷新 APT 索引并模拟升级'; then
        echo '已取消。'; return 0
    fi
    if ! apt-get -o APT::Update::Error-Mode=any update; then
        echo -e "${RED}索引未完全刷新，停止升级。${NC}"
        return 1
    fi
    if ! check_apt_suites; then
        echo -e "${RED}官方源代号与系统不一致或无法确认。${NC}"
        return 1
    fi
    if ! apt-get -s "${args[@]}" | tee "$work/plan"; then
        echo -e "${RED}模拟升级失败，停止升级。${NC}"
        return 1
    fi
    if grep -Eq '^(Remv|Purg) ' "$work/plan"; then
        echo -e "${RED}拒绝执行含删除操作的计划。${NC}"
        return 1
    fi
    if ! grep -Eq '^(Inst|Conf) ' "$work/plan"; then
        echo -e "${GREEN}本次没有可执行的升级，可能有保留包。${NC}"
        return 0
    fi
    if ! confirm '服务可能重启。确认按预览执行升级'; then
        echo '已取消。'; return 0
    fi

    local bak_dir="/var/backups/menu-update-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$bak_dir" 2>/dev/null || {
        echo -e "${RED}无法创建备份目录：${bak_dir}${NC}"
        return 1
    }
    for p in /etc/apt /etc/fstab /etc/default/grub /boot/grub/grub.cfg /etc/ssh/sshd_config /etc/ssh/sshd_config.d; do
        if [ -e "$p" ]; then
            cp -a --parents -- "$p" "$bak_dir/" || {
                echo -e "${RED}备份失败：${p}${NC}"
                return 1
            }
        fi
    done
    if ! apt-get -s "${args[@]}" | cmp -s "$work/plan" -; then
        echo -e "${RED}模拟失败或计划发生变化，请重新预览。${NC}"
        return 1
    fi
    if ! DEBIAN_FRONTEND=noninteractive apt-get "${args[@]}" -y; then
        echo -e "${RED}升级中断，可能已部分安装。请先核实包状态，勿重启。${NC}"
        check_system_before_update || true
        return 1
    fi
    if check_system_before_update; then
        echo -e "${GREEN}系统更新完成，配置备份位于 ${bak_dir}${NC}"
    else
        echo -e "${RED}★ 升级后引导检查未通过，请勿重启，先人工核对。${NC}"
        return 1
    fi
}

# 系统清理
clean_system() {
    require_apt_os || return 1
    local action days
    echo '1 过期 APT 缓存  2 全部 APT 缓存'
    echo '3 旧归档日志     0 返回'
    if ! read -r -p '选择：' action; then
        echo
        return 1
    fi
    case "$action" in
        1|2)
            du -sh /var/cache/apt/archives 2>/dev/null || echo '（没有 APT 缓存目录）'
            if [ "$action" = '1' ]; then
                if ! confirm '仅清理不可再下载的包缓存'; then echo '已取消。'; return 0; fi
                apt-get autoclean
            else
                if ! confirm '清空已下载的 APT 包缓存'; then echo '已取消。'; return 0; fi
                apt-get clean
            fi
            ;;
        3)
            if ! need_cmd journalctl; then
                echo -e "${RED}缺少 journalctl（systemd 未安装？），无法清理日志。${NC}"
                return 1
            fi
            journalctl --disk-usage || true
            read -r -p '保留天数 [30]：' days || days=''
            days="${days:-30}"
            if [[ ! "$days" =~ ^[1-9][0-9]{0,3}$ ]]; then
                echo -e "${RED}天数须为 1–9999。${NC}"
                return 1
            fi
            if ! confirm "删除超过 ${days} 天的归档 journal 日志"; then echo '已取消。'; return 0; fi
            journalctl --vacuum-time="${days}d"
            ;;
        0|'')
            return 0
            ;;
        *)
            echo -e "${RED}无效选项。${NC}"
            return 1
            ;;
    esac
}

# 安装基础包
install_base_packages() {
    if ! command -v apt-get >/dev/null 2>&1; then
        echo -e "${RED}此选项仅支持 Debian/Ubuntu（需要 apt-get）。${NC}"
        return 1
    fi
    apt-get update || { echo -e "${RED}apt update 失败。${NC}"; return 1; }
    if DEBIAN_FRONTEND=noninteractive apt-get install -y \
        curl wget sudo socat htop unzip tar xz-utils tmux vim nano git jq ca-certificates lsof psmisc \
        python3 python3-bcrypt openssl iproute2 dnsutils bc netcat-openbsd procps util-linux file diffutils; then
        echo -e "${GREEN}基础工具安装完成（含 jq、lsof、psmisc/fuser）。${NC}"
    else
        echo -e "${RED}部分软件包安装失败，请查看上方输出。${NC}"
        return 1
    fi
}

# 端口备忘
show_port_notes() {
    echo "53：DNS"
    echo
    echo "80：nginx"
    echo "443：nginx"
    echo
    echo "8443：nginx"
    echo "1553：hysteria2"
    echo "1551：x-ui"
    echo "1554：x-ui"
    echo "1556：SSH"
    echo "1552/5244：openlist"
    echo "1555：x-uiweb"
    echo "3000：adguard"
    echo
    echo -e "${YELLOW}注：1551/1554 为惯用值，3x-ui 安装后实际端口以面板显示为准；"
    echo -e "    套用 nginx 反代时请填入实际端口。${NC}"
}

# ============================================================
# 内联模块
# 每个模块都写成 name() ( ... ) 的形式：函数体在子 shell 中执行，
# 内部的 exit / set / 变量 / 同名函数只作用于该子 shell，
# 因此既不会退出菜单，也不会污染菜单自身的环境。
# ============================================================

# ---------- inline_ssh_port：SSH 端口修改 ----------
inline_ssh_port() (
# ============================================================
# SSH 端口修改
# 流程：读取实际生效端口 → 写入 drop-in（含 ssh.socket，若由 systemd socket 激活）
#       → sshd -t 校验（不通过自动回滚）→ 先放行防火墙 → 重启 sshd/socket → 复核真实监听
# ============================================================

set -uo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

SSHD_CONFIG='/etc/ssh/sshd_config'
DROPIN_DIR='/etc/ssh/sshd_config.d'
DROPIN_FILE="${DROPIN_DIR}/00-snorbo-port.conf"
SOCKET_DROPIN_DIR='/etc/systemd/system/ssh.socket.d'
SOCKET_DROPIN="${SOCKET_DROPIN_DIR}/00-snorbo-port.conf"
BACKUP_DIR='/root/.ssh-port-backup'
STAMP="$(date +%Y%m%d-%H%M%S)"
SOCKET_HAD_FILE=0
# Ubuntu 24.04 等自带 sshd-socket-generator：daemon-reload 会按 sshd_config 自动生成
# ssh.socket 的监听地址，不需要再手写 socket drop-in
SSH_SOCKET_GENERATED=0
if [ -x /usr/lib/systemd/system-generators/sshd-socket-generator ] ||
    [ -x /lib/systemd/system-generators/sshd-socket-generator ]; then
    SSH_SOCKET_GENERATED=1
fi

die() {
    echo -e "${RED}错误：$1${NC}" >&2
    exit 1
}

info() {
    echo -e "${YELLOW}$1${NC}"
}

ok() {
    echo -e "${GREEN}$1${NC}"
}

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    die '请以 root 用户运行菜单（例如 sudo bash menu.sh）'
fi

# 容器/刚启动且 ssh.service 尚未激活时 /run/sshd 可能不存在，sshd -t 会失败
mkdir -p /run/sshd 2>/dev/null || true

command -v sshd >/dev/null 2>&1 || die '找不到 sshd 命令（openssh-server 未安装？）'

# 校验当前配置是否合法
sshd_config_ok() {
    sshd -t >/dev/null 2>&1
}

# 取实际生效端口（默认 22）
effective_port() {
    local p=''
    if ssh_socket_active; then
        p="$(socket_ports | awk '{print $1}')"
    fi
    [ -n "$p" ] || p="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')"
    printf '%s\n' "${p:-22}"
}

# Ubuntu 22.10+ / 24.04 默认由 ssh.socket 监听端口；此时 sshd_config 的 Port 不决定监听端口
ssh_socket_active() {
    command -v systemctl >/dev/null 2>&1 &&
        systemctl is-active --quiet ssh.socket 2>/dev/null
}

# 从 systemd 读取 ssh.socket 的监听端口
socket_ports() {
    systemctl show -p Listen --value ssh.socket 2>/dev/null |
        grep -oE ':[0-9]+' | tr -d ':' | sort -un | paste -sd' ' -
}

# 校验端口确实在监听（TCP）
port_is_listening() {
    local port="$1"
    command -v ss >/dev/null 2>&1 || return 0
    ss -H -lnt 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${port}$"
}

show_effective_ports() {
    local ports
    if ssh_socket_active; then
        ports="$(socket_ports)"
    fi
    [ -n "${ports:-}" ] || ports="$(sshd -T 2>/dev/null | awk '$1=="port"{print $2}' | paste -sd' ' -)"
    info "当前 sshd 实际生效端口：${ports:-未知}"
}

backup_configs() {
    mkdir -p "$BACKUP_DIR"
    chmod 700 "$BACKUP_DIR"
    cp -a "$SSHD_CONFIG" "${BACKUP_DIR}/sshd_config.${STAMP}"
    if [ -d "$DROPIN_DIR" ]; then
        tar -czf "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" -C /etc/ssh sshd_config.d 2>/dev/null || true
    fi
    if [ -f "$SOCKET_DROPIN" ]; then
        cp -a "$SOCKET_DROPIN" "${BACKUP_DIR}/ssh.socket.00-snorbo-port.conf.${STAMP}"
        SOCKET_HAD_FILE=1
    fi
}

rollback() {
    echo -e "${RED}正在回滚 SSH 配置...${NC}"
    if [ -f "${BACKUP_DIR}/sshd_config.${STAMP}" ]; then
        cp -a "${BACKUP_DIR}/sshd_config.${STAMP}" "$SSHD_CONFIG"
    fi
    if [ -f "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" ]; then
        rm -f "$DROPIN_FILE"
        tar -xzf "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" -C /etc/ssh 2>/dev/null || true
    else
        rm -f "$DROPIN_FILE"
    fi
    if [ "$SOCKET_HAD_FILE" = '1' ] && [ -f "${BACKUP_DIR}/ssh.socket.00-snorbo-port.conf.${STAMP}" ]; then
        mkdir -p "$SOCKET_DROPIN_DIR"
        cp -a "${BACKUP_DIR}/ssh.socket.00-snorbo-port.conf.${STAMP}" "$SOCKET_DROPIN"
    else
        rm -f "$SOCKET_DROPIN"
    fi
    if command -v systemctl >/dev/null 2>&1; then
        systemctl daemon-reload 2>/dev/null || true
        if systemctl is-active --quiet ssh.socket 2>/dev/null ||
            systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
            systemctl restart ssh.socket 2>/dev/null || true
        fi
        systemctl try-restart ssh.service 2>/dev/null || true
    fi
    if sshd_config_ok; then
        ok '回滚完成，配置已恢复为修改前状态。'
    else
        echo -e "${RED}回滚后配置仍不合法，请人工检查 ${SSHD_CONFIG}${NC}" >&2
    fi
}

# 确保主配置顶部有 Include sshd_config.d/*.conf
ensure_include() {
    [ -d "$DROPIN_DIR" ] || mkdir -p "$DROPIN_DIR"

    # 检查 Include 是否在「任何全局指令之前」（sshd 对多数指令取首次出现的值）
    local first_directive
    first_directive="$(grep -nvE '^[[:space:]]*(#|$)' "$SSHD_CONFIG" 2>/dev/null | head -n1 | cut -d: -f1)"

    local include_line
    include_line="$(grep -nE '^[[:space:]]*Include[[:space:]]+.*sshd_config\.d' "$SSHD_CONFIG" 2>/dev/null | head -n1 | cut -d: -f1)"

    if [ -z "$include_line" ]; then
        sed -i "1i Include ${DROPIN_DIR}/*.conf" "$SSHD_CONFIG"
        return 0
    fi

    if [ -n "$first_directive" ] && [ "$include_line" -gt "$first_directive" ]; then
        # Include 存在但位置靠后：移到顶部，避免被主配置里的 Port 抢先
        sed -i "${include_line}d" "$SSHD_CONFIG"
        sed -i "1i Include ${DROPIN_DIR}/*.conf" "$SSHD_CONFIG"
    fi
}

# 1. 读取新端口
show_effective_ports

new_port=''
while true; do
    if ! read -r -p "请输入新的 SSH 端口号（1-65535，输入 0 退出）: " new_port; then
        echo
        die '标准输入已结束，未做任何修改。'
    fi
    case "$new_port" in
        0) echo '已取消操作。'; exit 0 ;;
        ''|*[!0-9]*) echo -e "${RED}无效端口，请输入 1-65535 之间的数字。${NC}"; continue ;;
    esac
    # 去掉可能的前导 0 再比较
    if [ "$((10#${new_port}))" -ge 1 ] && [ "$((10#${new_port}))" -le 65535 ]; then
        new_port="$((10#${new_port}))"
        break
    fi
    echo -e "${RED}无效端口，请输入 1-65535 之间的数字。${NC}"
done

if [ "$new_port" = "$(effective_port)" ]; then
    info "新端口与当前生效端口相同（${new_port}），无需修改。"
    exit 0
fi

# 2. 备份
backup_configs

# 3. 写入新配置
ensure_include
umask 022
if ! printf 'Port %s\n' "$new_port" > "$DROPIN_FILE"; then
    die "无法写入 ${DROPIN_FILE}"
fi
# 清掉主配置里旧的 Port（含被注释的），避免与新 drop-in 冲突
sed -i -E '/^[[:space:]]*#?[[:space:]]*Port[[:space:]]+[0-9]+([[:space:]]|$)/d' "$SSHD_CONFIG"

# 3.5 若由 ssh.socket 监听端口，且系统没有自带 socket 生成器，则手写 socket drop-in
if ssh_socket_active && [ "$SSH_SOCKET_GENERATED" != '1' ]; then
    mkdir -p "$SOCKET_DROPIN_DIR"
    {
        echo '[Socket]'
        echo 'ListenStream='
        echo "ListenStream=0.0.0.0:${new_port}"
        if [ -r /proc/net/if_inet6 ]; then
            echo "ListenStream=[::]:${new_port}"
        fi
    } > "$SOCKET_DROPIN" || {
        echo -e "${RED}无法写入 ${SOCKET_DROPIN}${NC}"
        rollback
        die '写入 ssh.socket 配置失败，已回滚。'
    }
fi

# 4. 校验配置
if ! sshd_config_ok; then
    echo -e "${RED}sshd 配置校验失败，输出如下：${NC}"
    sshd -t || true
    rollback
    die '未重启 SSH 服务，配置已回滚。'
fi

# 5. 开放防火墙端口（在重启 sshd 之前完成，避免瞬间不可达）
open_firewall_port() {
    local port="$1"
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
        if ! ufw allow "${port}/tcp" >/dev/null 2>&1; then
            echo -e "${RED}ufw 放行失败，请手动执行：ufw allow ${port}/tcp${NC}"
        fi
        return 0
    fi

    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
        if ! firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null 2>&1 ||
           ! firewall-cmd --reload >/dev/null 2>&1; then
            echo -e "${RED}firewalld 放行失败，请手动执行：firewall-cmd --permanent --add-port=${port}/tcp && firewall-cmd --reload${NC}"
        fi
        return 0
    fi

    if command -v iptables >/dev/null 2>&1; then
        if ! iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null; then
            iptables -I INPUT 1 -p tcp --dport "$port" -j ACCEPT 2>/dev/null ||
                echo -e "${RED}iptables 规则添加失败。${NC}"
        fi
        # 持久化：优先发行版机制，其次写入 rules.v4
        if command -v netfilter-persistent >/dev/null 2>&1; then
            netfilter-persistent save >/dev/null 2>&1 || true
        elif command -v iptables-save >/dev/null 2>&1; then
            mkdir -p /etc/iptables
            iptables-save > /etc/iptables/rules.v4 2>/dev/null || true
        fi
        return 0
    fi

    echo -e "${YELLOW}未检测到 ufw / firewalld / iptables，且未识别到云厂商安全组。${NC}"
    echo -e "${YELLOW}请务必在云厂商控制台的安全组中放行 ${port}/tcp，否则将无法连接。${NC}"
    return 1
}
open_firewall_port "$new_port" || true

# 6. 重启 sshd（端口变更不能只用 reload；socket 激活时还要重启 ssh.socket）
rollback_hint="cp -a ${BACKUP_DIR}/sshd_config.${STAMP} ${SSHD_CONFIG} && rm -f ${DROPIN_FILE}"
if ssh_socket_active; then
    if [ "$SSH_SOCKET_GENERATED" != '1' ]; then
        rollback_hint="${rollback_hint} && rm -f ${SOCKET_DROPIN}"
    fi
    rollback_hint="${rollback_hint} && systemctl daemon-reload && systemctl restart ssh.socket && systemctl restart ssh"
else
    rollback_hint="${rollback_hint} && systemctl restart ssh"
fi
info '将重启 SSH 服务...'

if command -v systemctl >/dev/null 2>&1; then
    if ssh_socket_active; then
        systemctl daemon-reload 2>/dev/null || true
        systemctl restart ssh.socket 2>/dev/null || {
            echo -e "${RED}ssh.socket 重启失败，正在回滚配置...${NC}"
            rollback
            die 'ssh.socket 重启失败，已回滚。'
        }
        if systemctl is-active --quiet ssh.service 2>/dev/null; then
            systemctl restart ssh.service 2>/dev/null || {
                echo -e "${RED}ssh.service 重启失败，正在回滚配置...${NC}"
                rollback
                die 'ssh.service 重启失败，已回滚。'
            }
        fi
    else
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || {
            echo -e "${RED}SSH 服务重启失败，正在回滚配置...${NC}"
            rollback
            die 'SSH 服务重启失败，已回滚。'
        }
    fi
elif command -v service >/dev/null 2>&1; then
    service ssh restart 2>/dev/null || service sshd restart 2>/dev/null || {
        rollback
        die 'SSH 服务重启失败，已回滚。'
    }
else
    /etc/init.d/ssh restart 2>/dev/null || /etc/init.d/sshd restart 2>/dev/null || {
        rollback
        die 'SSH 服务重启失败，已回滚。'
    }
fi

sleep 1
if ! sshd_config_ok; then
    rollback
    die '重启后配置异常，已回滚。'
fi

# 7. 结果确认：必须确认真实监听，而不只是 sshd -T 的配置值
final_port="$(effective_port)"
listening_ok='no'
for _ in 1 2 3 4 5; do
    if port_is_listening "$new_port"; then
        listening_ok='yes'
        break
    fi
    sleep 1
done
echo
if [ "$listening_ok" != 'yes' ]; then
    echo -e "${RED}新端口 ${new_port} 未在监听，正在回滚...${NC}"
    rollback
    die '端口修改未生效，已回滚。'
fi
if [ "$final_port" = "$new_port" ]; then
    ok "SSH 端口已成功修改为 ${final_port}"
else
    echo -e "${RED}警告：生效端口为 ${final_port}，与期望的 ${new_port} 不一致。${NC}"
    echo -e "${YELLOW}请检查 /etc/ssh/sshd_config.d/ 与 ssh.socket 是否有其它配置覆盖了端口。${NC}"
fi

echo -e "${YELLOW}重要提示：${NC}"
echo "1. 请保持当前 SSH 会话开启，另开一个新终端测试：ssh -p ${final_port} 用户@主机"
echo "2. 确认新端口可连接后，再关闭当前会话。"
echo "3. 回滚命令：${rollback_hint}"
echo "4. 本次备份位于：${BACKUP_DIR}（文件名带时间戳 ${STAMP}）"
exit 0
)

# ---------- inline_ssh_key：SSH 密钥登录 ----------
inline_ssh_key() (
# ============================================================
# SSH 密钥登录
# 功能：仅密钥登录开关、导入公钥（粘贴/文件/URL/GitHub）、生成密钥对、查看状态
# 保护：启用前校验 authorized_keys 可用；只写自己的 drop-in，不清空 sshd_config.d；
#       sshd -t 不通过即回滚；创建/修正 .ssh 与 authorized_keys 权限（0600/0700）
# ============================================================

set -uo pipefail

GL_HONG='\033[31m'
GL_LV='\033[32m'
GL_HUANG='\033[33m'
GL_BAI='\033[0m'

SSHD_CONFIG='/etc/ssh/sshd_config'
DROPIN_DIR='/etc/ssh/sshd_config.d'
KEYAUTH_DROPIN="${DROPIN_DIR}/00-snorbo-keyauth.conf"
BACKUP_DIR='/root/.ssh-key-backup'
STAMP="$(date +%Y%m%d-%H%M%S)"

info() { echo -e "${GL_HUANG}$1${GL_BAI}"; }
ok()   { echo -e "${GL_LV}$1${GL_BAI}"; }
err()  { echo -e "${GL_HONG}$1${GL_BAI}"; }

die() {
    err "错误：$1"
    exit 1
}

pause() {
    read -r -p "按回车键继续..." _ || true
}

check_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        die '该操作需要 root 权限，请使用 sudo 或切换为 root 用户。'
    fi
}

sshd_ok() {
    sshd -t >/dev/null 2>&1
}

restart_ssh() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
        return $?
    fi
    if command -v service >/dev/null 2>&1; then
        service ssh restart 2>/dev/null || service sshd restart 2>/dev/null
        return $?
    fi
    /etc/init.d/ssh restart 2>/dev/null || /etc/init.d/sshd restart 2>/dev/null
}

backup_sshd() {
    mkdir -p "$BACKUP_DIR"
    chmod 700 "$BACKUP_DIR"
    cp -a "$SSHD_CONFIG" "${BACKUP_DIR}/sshd_config.${STAMP}" 2>/dev/null || true
    if [ -d "$DROPIN_DIR" ]; then
        tar -czf "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" -C /etc/ssh sshd_config.d 2>/dev/null || true
    fi
}

rollback_sshd() {
    err '正在回滚 SSH 配置...'
    rm -f "$KEYAUTH_DROPIN"
    if [ -f "${BACKUP_DIR}/sshd_config.${STAMP}" ]; then
        cp -a "${BACKUP_DIR}/sshd_config.${STAMP}" "$SSHD_CONFIG"
    fi
    if [ -f "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" ]; then
        tar -xzf "${BACKUP_DIR}/sshd_config.d.${STAMP}.tar.gz" -C /etc/ssh 2>/dev/null || true
    fi
    if sshd_ok; then
        restart_ssh >/dev/null 2>&1 || true
        ok '已回滚到修改前状态。'
    else
        err '回滚后配置仍不合法，请人工检查 /etc/ssh/。'
    fi
}

ensure_include() {
    [ -d "$DROPIN_DIR" ] || mkdir -p "$DROPIN_DIR"
    local first_directive include_line
    first_directive="$(grep -nvE '^[[:space:]]*(#|$)' "$SSHD_CONFIG" 2>/dev/null | head -n1 | cut -d: -f1)"
    include_line="$(grep -nE '^[[:space:]]*Include[[:space:]]+.*sshd_config\.d' "$SSHD_CONFIG" 2>/dev/null | head -n1 | cut -d: -f1)"
    if [ -z "$include_line" ]; then
        sed -i "1i Include ${DROPIN_DIR}/*.conf" "$SSHD_CONFIG"
        info "已在 ${SSHD_CONFIG} 顶部插入 Include ${DROPIN_DIR}/*.conf"
        return 0
    fi
    if [ -n "$first_directive" ] && [ "$include_line" -gt "$first_directive" ]; then
        sed -i "${include_line}d" "$SSHD_CONFIG"
        sed -i "1i Include ${DROPIN_DIR}/*.conf" "$SSHD_CONFIG"
        info "已将 Include 语句移动到 ${SSHD_CONFIG} 顶部"
    fi
}

# 取生效的 AuthorizedKeysFile（可能是多值，取第一个）
effective_akf() {
    local f
    f="$(sshd -T 2>/dev/null | awk '$1=="authorizedkeysfile"{print $2; exit}')"
    printf '%s\n' "${f:-.ssh/authorized_keys}"
}

# 解析 AuthorizedKeysFile 为绝对路径
akf_path_for_home() {
    local home="$1" raw="$2" p
    p="${raw%%.ssh/authorized_keys*}"
    if [ -z "$p" ]; then
        printf '%s/.ssh/authorized_keys\n' "$home"
    elif [ "${p#/}" != "$p" ]; then
        printf '%s/.ssh/authorized_keys\n' "${p%/}"
    else
        printf '%s/%s/.ssh/authorized_keys\n' "$home" "${p%/}"
    fi
}

# 从 sshd -T 的 authorizedkeyscommand 取命令名（rss 表示未启用）
authorized_keys_command() {
    sshd -T 2>/dev/null | awk '$1=="authorizedkeyscommand"{print $2; exit}'
}

# 查看某个账户当前可用于登录的公钥数量
count_keys_for_user() {
    local user="$1" home raw akf n=0
    home="$(getent passwd "$user" | cut -d: -f6)"
    [ -n "$home" ] || { printf '0\n'; return; }
    raw="$(effective_akf)"
    akf="$(akf_path_for_home "$home" "$raw")"
    if [ -f "$akf" ]; then
        n="$(grep -cvE '^[[:space:]]*(#|$)' "$akf" 2>/dev/null || echo 0)"
    fi
    printf '%s\n' "${n:-0}"
}

list_key_users() {
    local u
    for u in root "$(logname 2>/dev/null || true)" "${SUDO_USER:-}"; do
        [ -n "$u" ] || continue
        getent passwd "$u" >/dev/null 2>&1 || continue
        printf '%s (%s 条公钥)\n' "$u" "$(count_keys_for_user "$u")"
    done | sort -u
}

# ---------- 启用密钥登录（可选同时关闭密码） ----------
apply_keyauth() {
    local disable_password="$1"
    local -a targets=()
    local u n
    for u in root "${SUDO_USER:-}"; do
        [ -n "$u" ] || continue
        getent passwd "$u" >/dev/null 2>&1 || continue
        targets+=("$u")
    done

    local total=0
    for u in "${targets[@]}"; do
        n="$(count_keys_for_user "$u")"
        total=$((total + n))
        info "账户 ${u} 当前有效公钥：${n} 条"
    done

    if [ "$total" -eq 0 ]; then
        err '未在任何账户下发现可用的公钥，拒绝修改 SSH 配置（否则可能无法再登录）。'
        echo '请先用「2/3/4/5/6」导入公钥，再启用密钥登录。'
        return 1
    fi

    local akc
    akc="$(authorized_keys_command)"
    if [ -n "$akc" ] && [ "$akc" != 'rss' ] && [ "$akc" != 'none' ]; then
        info "注意：sshd 配置了 AuthorizedKeysCommand=${akc}，密钥可能来自外部来源（云厂商/SSSD）。"
        info "如使用该机制，禁用密码登录前请先用新会话验证密钥登录确实可用。"
    fi

    ensure_include
    backup_sshd

    umask 022
    {
        echo 'PermitRootLogin prohibit-password'
        echo 'PubkeyAuthentication yes'
        echo 'KbdInteractiveAuthentication no'
        if [ "$disable_password" = 'yes' ]; then
            echo 'PasswordAuthentication no'
        else
            echo 'PasswordAuthentication yes'
        fi
    } > "$KEYAUTH_DROPIN"

    if ! sshd_ok; then
        err 'sshd 配置校验失败：'
        sshd -t || true
        rollback_sshd
        return 1
    fi

    if ! restart_ssh; then
        err 'SSH 服务重载失败。'
        rollback_sshd
        return 1
    fi

    # 复核生效值
    local eff_pw eff_pk
    eff_pw="$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2; exit}')"
    eff_pk="$(sshd -T 2>/dev/null | awk '$1=="pubkeyauthentication"{print $2; exit}')"
    info "生效值：PasswordAuthentication=${eff_pw:-未知}  PubkeyAuthentication=${eff_pk:-未知}"

    if [ "$eff_pk" != 'yes' ]; then
        err '公钥认证未生效，正在回滚。'
        rollback_sshd
        return 1
    fi
    if [ "$disable_password" = 'yes' ] && [ "$eff_pw" != 'no' ]; then
        err "密码登录未被关闭（生效值 ${eff_pw:-未知}），可能被其它 drop-in 覆盖，正在回滚。"
        rollback_sshd
        return 1
    fi

    ok 'SSH 配置已更新并生效。'
    echo
    err '★ 请保持当前会话不要关闭，另开一个新终端验证密钥登录成功后再退出。'
echo "  回滚命令：rm -f ${KEYAUTH_DROPIN} && systemctl restart ssh"
    echo "  备份位置：${BACKUP_DIR}（时间戳 ${STAMP}）"
    return 0
}

# ---------- 公钥校验与写入 ----------
is_valid_pubkey() {
    local key="$1"
    printf '%s' "$key" | grep -Eq '^(ssh-(rsa|ed25519|ecdsa|dss)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com|ecdsa-sha2-nistp(256|384|521)|ssh-ed25519|rsa-sha2-256|rsa-sha2-512)[[:space:]]+[A-Za-z0-9+/=]+'
}

write_pubkey_for_user() {
    local user="$1" key="$2" home raw akf
    home="$(getent passwd "$user" | cut -d: -f6)"
    [ -n "$home" ] || { err "找不到用户 ${user}。"; return 1; }
    raw="$(effective_akf)"
    akf="$(akf_path_for_home "$home" "$raw")"

    mkdir -p "$(dirname -- "$akf")"
    chmod 700 "$(dirname -- "$akf")"
    touch "$akf"
    chmod 600 "$akf"
    chown -R "${user}:${user}" "$(dirname -- "$akf")" 2>/dev/null || \
        chown -R "${user}" "$(dirname -- "$akf")" 2>/dev/null || true

    # 命令型公钥以 command= 开头，也允许导入
    local norm="$key"
    if printf '%s' "$norm" | grep -qE '^[[:space:]]*command='; then
        :
    elif ! is_valid_pubkey "$norm"; then
        err "公钥格式不正确（应以 ssh-ed25519 / ssh-rsa / ecdsa-sha2-* 开头）。"
        return 1
    fi

    if grep -Fxq -- "$norm" "$akf" 2>/dev/null; then
        info "该公钥已存在于 ${akf}，无需重复添加。"
        return 0
    fi
    printf '%s\n' "$norm" >> "$akf"
    ok "已写入 ${akf}（${user}）"
    return 0
}

choose_user_for_import() {
    local user=''
    read -r -p "要导入到哪个账户？[默认 root]: " user || return 1
    user="${user:-root}"
    if ! getent passwd "$user" >/dev/null 2>&1; then
        err "用户 ${user} 不存在。"
        return 1
    fi
    printf '%s\n' "$user"
}

import_then_maybe_enable() {
    local user="$1" key="$2"
    write_pubkey_for_user "$user" "$key" || return 1
    echo
    if [ "$(count_keys_for_user "$user")" -gt 0 ]; then
        info "是否同时应用密钥登录策略（关闭密码登录）？"
        info "建议先另开终端验证密钥登录可用，再关闭密码。"
        local a
        read -r -p "现在应用配置？(y/N): " a || return 0
        if [[ "$a" =~ ^[Yy]$ ]]; then
            apply_keyauth 'yes'
        else
            info '已跳过配置修改（公钥已导入）。可稍后用菜单项 1 应用。'
        fi
    fi
}

# ---------- 导入方式 ----------
import_from_paste() {
    local user key
    echo '请粘贴公钥内容（一行，以 ssh-ed25519 / ssh-rsa / ecdsa-sha2-* 开头）：'
    read -r key || { err '未输入内容。'; return 1; }
    key="${key%$'\r'}"
    if [ -z "$key" ]; then
        err '未输入内容。'
        return 1
    fi
    user="$(choose_user_for_import)" || return 1
    import_then_maybe_enable "$user" "$key"
}

import_from_file() {
    local path user key
    read -r -p '请输入公钥文件路径（如 /root/id_ed25519.pub）：' path || return 1
    path="${path%$'\r'}"
    if [ ! -f "$path" ]; then
        err "文件不存在：${path}"
        return 1
    fi
    key="$(head -n1 -- "$path")"
    if [ -z "$key" ]; then
        err '文件内容为空。'
        return 1
    fi
    user="$(choose_user_for_import)" || return 1
    import_then_maybe_enable "$user" "$key"
}

import_from_url() {
    local url user
    read -r -p '请输入公钥的 URL（如 https://github.com/用户名.keys）：' url || return 1
    url="${url%$'\r'}"
    [ -n "$url" ] || { err 'URL 不能为空。'; return 1; }
    case "$url" in
        https://*|http://*) ;;
        *) err 'URL 必须以 http:// 或 https:// 开头。'; return 1 ;;
    esac
    user="$(choose_user_for_import)" || return 1
    import_url_for_user "$url" "$user"
}

import_url_for_user() {
    local url="$1" user="$2" tmp line added=0
    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || {
        err '未找到 curl 或 wget，无法下载。'
        return 1
    }
    tmp="$(mktemp)" || return 1
    info "正在下载：${url}"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time 30 -o "$tmp" "$url" || {
            err '下载失败。'
            rm -f "$tmp"
            return 1
        }
    else
        wget -q -T 30 -O "$tmp" "$url" || {
            err '下载失败。'
            rm -f "$tmp"
            return 1
        }
    fi
    if [ ! -s "$tmp" ]; then
        err '下载内容为空。'
        rm -f "$tmp"
        return 1
    fi
    while IFS= read -r line; do
        line="${line%$'\r'}"
        [ -n "$line" ] || continue
        case "$line" in \#*) continue ;; esac
        if write_pubkey_for_user "$user" "$line" >/dev/null 2>&1; then
            added=$((added + 1))
        fi
    done < "$tmp"
    rm -f "$tmp"
    if [ "$added" -eq 0 ]; then
        info '没有新增公钥（可能已存在或文件无效）。'
        return 1
    fi
    ok "成功添加 ${added} 条公钥到 ${user}。"
    echo
    local a
    read -r -p '现在应用密钥登录策略（关闭密码登录）？(y/N): ' a || return 0
    if [[ "$a" =~ ^[Yy]$ ]]; then
        apply_keyauth 'yes'
    fi
    return 0
}

import_from_github() {
    local username user
    read -r -p '请输入 GitHub 用户名: ' username || return 1
    username="${username%$'\r'}"
    username="${username//[[:space:]]/}"
    [ -n "$username" ] || { err '用户名不能为空。'; return 1; }
    if ! printf '%s' "$username" | grep -Eq '^[A-Za-z0-9-]{1,39}$'; then
        err 'GitHub 用户名格式无效。'
        return 1
    fi
    user="$(choose_user_for_import)" || return 1
    import_url_for_user "https://github.com/${username}.keys" "$user"
}

# ---------- 生成密钥对 ----------
generate_keypair() {
    local user keydir keyfile
    user="$(choose_user_for_import)" || return 1
    keydir="$(getent passwd "$user" | cut -d: -f6)/.ssh"
    keyfile="${keydir}/id_ed25519"
    mkdir -p "$keydir"
    chmod 700 "$keydir"
    chown -R "$user" "$keydir" 2>/dev/null || true

    if [ -f "$keyfile" ]; then
        local a
        read -r -p "${keyfile} 已存在，是否覆盖？(y/N): " a || return 1
        [[ "$a" =~ ^[Yy]$ ]] || { info '已取消。'; return 0; }
        rm -f "$keyfile" "${keyfile}.pub"
    fi

    if ! ssh-keygen -t ed25519 -C "${user}@$(hostname 2>/dev/null || echo host)-$(date +%Y%m%d)" -f "$keyfile" -N '' >/dev/null; then
        err 'ssh-keygen 执行失败。'
        return 1
    fi
    chmod 600 "$keyfile"
    chmod 644 "${keyfile}.pub"
    chown "$user" "$keyfile" "${keyfile}.pub" 2>/dev/null || true

    ok "密钥对已生成：${keyfile} / ${keyfile}.pub"
    if [ "$user" = 'root' ]; then
        write_pubkey_for_user 'root' "$(cat "${keyfile}.pub")" >/dev/null
    fi
    echo
    err '★ 私钥未在屏幕上显示（避免进入终端回滚缓冲与日志）。'
    echo "  请用以下方式之一安全取回私钥："
    echo "    scp root@<主机>:${keyfile} ./id_ed25519"
    echo "    或执行 cat ${keyfile} 后自行妥善保存，并尽快清理终端记录"
    echo
    local a
    read -r -p '现在应用密钥登录策略（关闭密码登录）？(y/N): ' a || return 0
    if [[ "$a" =~ ^[Yy]$ ]]; then
        apply_keyauth 'yes'
    fi
}

# ---------- 菜单 ----------
do_reboot() {
    err '即将重启服务器！'
    local a
    read -r -p '确认重启？(输入 yes 确认): ' a || return 0
    if [ "$a" != 'yes' ]; then
        info '已取消重启。'
        return 0
    fi
    if command -v shutdown >/dev/null 2>&1; then
        info '服务器将在 10 秒后重启（Ctrl+C 可取消）...'
        shutdown -r +0.2 2>/dev/null || reboot
    else
        reboot
    fi
}

show_menu() {
    echo 'SSH 密钥登录管理'
    echo '=========================================='
    echo '1. 应用密钥登录策略（要求已存在公钥）'
    echo '2. 仅启用密钥认证、保留密码登录'
    echo '3. 手动粘贴公钥并导入'
    echo '4. 从本地文件导入公钥'
    echo '5. 从 URL 导入公钥'
    echo '6. 从 GitHub 导入公钥'
    echo '7. 生成新密钥对（ed25519）'
    echo '8. 查看当前 SSH 认证相关生效配置'
    echo '9. 重启服务器'
    echo '0. 退出'
    echo '=========================================='
    echo -n '请输入选项 [0-9]: '
}

show_status() {
    echo
    info '当前 sshd 生效的关键配置：'
    if command -v sshd >/dev/null 2>&1; then
        sshd -T 2>/dev/null | grep -iE '^(port|passwordauthentication|pubkeyauthentication|permitrootlogin|kbdinteractiveauthentication|authorizedkeysfile|authorizedkeyscommand|challengeresponseauthentication) ' || err '无法读取 sshd -T 输出。'
    else
        err '未安装 openssh-server。'
    fi
    echo
    info '各账户可用公钥数量：'
    list_key_users
    echo
    if [ -f "$KEYAUTH_DROPIN" ]; then
    info "本菜单写入的配置文件 ${KEYAUTH_DROPIN}："
        cat "$KEYAUTH_DROPIN"
    else
    info '尚未写入任何配置。'
    fi
}

check_root
command -v sshd >/dev/null 2>&1 || die '未找到 sshd，请先安装 openssh-server。'
[ -d /etc/ssh ] || die '目录 /etc/ssh 不存在。'

while true; do
    show_menu
    if ! read -r choice; then
        echo
        info '标准输入已结束，退出。'
        exit 0
    fi
    case "$choice" in
        1) apply_keyauth 'yes'; pause ;;
        2) apply_keyauth 'no'; pause ;;
        3) import_from_paste; pause ;;
        4) import_from_file; pause ;;
        5) import_from_url; pause ;;
        6) import_from_github; pause ;;
        7) generate_keypair; pause ;;
        8) show_status; pause ;;
        9) do_reboot ;;
        0) echo '退出。'; exit 0 ;;
        '') ;;
        *) err '无效选项。'; sleep 1 ;;
    esac
done
)

# ---------- inline_sys_info：系统信息 ----------
inline_sys_info() (
# ============================================================
# 系统信息面板
# 一次性输出主机名、系统版本、CPU、内存、磁盘、流量、网络与时间等信息。
# 约定：不使用 set -e（单项查询失败不应中断整个面板）；
#       可选命令先用 command -v 判断，缺失或失败时显示 unknown；
#       网络请求都带超时，ipinfo.io 只请求一次并复用结果。
# ============================================================

# 统一使用 C locale: 让 date / awk / df / uptime / timedatectl 的字段名与数字格式
# (小数点、AM/PM、英文列名)不随用户 locale 变化, 输出解析更稳定。
export LC_ALL=C

# ---------- 颜色定义 ----------
gl_hui='\e[37m'
gl_hong='\033[31m'
gl_lv='\033[32m'
gl_huang='\033[33m'
gl_lan='\033[34m'
gl_bai='\033[0m'
gl_zi='\033[35m'
gl_kjlan='\033[96m'

# ---------- 全局常量与缓存 ----------
UNKNOWN='unknown'
IPINFO_URL='https://ipinfo.io/json'
IPINFO_JSON=''
IPINFO_REQUESTED=0

# 中国大陆运营商/云厂商出口在 ipinfo org 字段里的特征串(仅在 country 字段取不到时兜底)。
# 只用 CHINANET/mobile/unicom/telecom 这类关键词会漏判 CMNET、CERNET 和云厂商出口
# (阿里云、腾讯云等都不含这些词), 也会误判名字里带 Telecom/Mobile 的境外运营商。
# 因此判定顺序见 is_china_isp(): 以 country == CN 为准, org 特征串仅作兜底。
CHINA_ORG_PATTERN='CHINANET|CHINA[[:space:]]?TELECOM|CHINA[[:space:]]?UNICOM|CHINA[[:space:]]?MOBILE|CHINA[[:space:]]?NETCOM|CHINA[[:space:]]?BROADNET|CHINA[[:space:]]?RAILWAY|CMNET|CNCGROUP|CERNET|CHINA[[:space:]]?EDU|ALIYUN|ALIBABA|TENCENT|HUAWEI[[:space:]]?CLOUD|UCLOUD|KINGSOFT|BAIDU|TIETONG'

# ---------- 通用小工具 ----------

# 命令是否存在(所有可选命令都必须先经过这里)
has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

# ---------- 网络信息: 单次请求 + 本地解析 ----------

fetch_ipinfo() {
    # 整个面板只在这里请求一次 ipinfo.io/json 并缓存结果, 避免分别取 ip/org/IPv6
    # 导致的数据不一致和多余耗时; 失败时 IPINFO_JSON 保持为空, 由 ip_address()
    # 统一转成 unknown。
    if [ "$IPINFO_REQUESTED" = '1' ]; then
        return 0
    fi
    IPINFO_REQUESTED=1
    # curl 必须带 -f, 否则 HTTP 4xx/5xx 的错误页会被当成数据解析;
    # wget 作为 curl 缺失时的后备, -T 15 同时限制 DNS/连接/读取超时。
    if has_cmd curl; then
        IPINFO_JSON=$(curl -fsSL --connect-timeout 5 --max-time 15 "$IPINFO_URL" 2>/dev/null)
    elif has_cmd wget; then
        IPINFO_JSON=$(wget -q -T 15 --tries=2 -O - "$IPINFO_URL" 2>/dev/null)
    fi
    # 个别代理会返回 CRLF, 去掉 CR 以免影响解析
    IPINFO_JSON=$(printf '%s' "$IPINFO_JSON" | tr -d '\r')
    return 0
}

json_value() {
    # 从缓存的 JSON 中取出键 $1 的值。只用 sed/awk 家族, 因为 jq 在很多
    # 最小化系统上并不存在。
    #   * 取“第一个”出现的键(即顶层字段), 避免付费版 JSON 里 asn/company/abuse
    #     等嵌套对象中的同名字段覆盖顶层值;
    #   * 输出去掉两侧引号、空白和结尾逗号; 键不存在时输出空字符串。
    printf '%s' "$IPINFO_JSON" | tr -d '\n\r' | awk -v key="$1" '
        {
            needle = "\"" key "\""
            pos = index($0, needle)
            if (pos == 0) exit
            rest = substr($0, pos + length(needle))
            if (rest !~ /^[[:space:]]*:/) exit
            sub(/^[[:space:]]*:[[:space:]]*/, "", rest)
            if (substr(rest, 1, 1) == "\"") {
                rest = substr(rest, 2)
                q = index(rest, "\"")
                if (q > 0) rest = substr(rest, 1, q - 1)
                print rest
                exit
            }
            # 值不是字符串(数字/布尔/null, 或嵌套对象/数组):
            # 数字等按原样返回, 对象/数组视为取不到, 避免返回残缺的 JSON 片段。
            if (substr(rest, 1, 1) == "{" || substr(rest, 1, 1) == "[") exit
            sub(/[,}].*$/, "", rest)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", rest)
            if (rest != "" && rest != "null") print rest
            exit
        }'
}

is_china_isp() {
    # 判断“是否中国大陆出口”(决定 IPv4 显示公网地址还是本机地址)。
    # $1 = ipinfo country 字段, $2 = ipinfo org 字段(sed/awk 解析后的纯文本)。
    # 返回 0 表示是中国大陆出口, 1 表示不是。
    # 判定顺序:
    #   1) country == CN: 最可靠, 来自同一次 ipinfo 请求, 云厂商/机房出口也覆盖;
    #   2) country 缺失时, 用 org 里的中国大陆运营商/云厂商特征串兜底
    #      (CHINA_ORG_PATTERN, 见文件顶部注释)。
    local country="$1"
    local org="$2"
    if [ "$country" = 'CN' ]; then
        return 0
    fi
    if [ -n "$org" ] && printf '%s' "$org" | grep -Eqi "$CHINA_ORG_PATTERN"; then
        return 0
    fi
    return 1
}

get_local_ip() {
    # 本机 IPv4(纯本地查询, 不联网): iproute2 -> hostname -I -> ifconfig;
    # 全部拿不到时返回 unknown, 保证调用方永远有值可显示。
    # 用 awk 定位 "src" 后面的地址, 不依赖 GNU grep 的 -P(PCRE) 选项。
    local addr=''
    if has_cmd ip; then
        addr=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit } }')
        if [ -z "$addr" ]; then
            addr=$(ip -4 -o addr show scope global 2>/dev/null | awk '{ split($4, a, "/"); print a[1]; exit }')
        fi
    fi
    if [ -z "$addr" ] && has_cmd hostname; then
        addr=$(hostname -I 2>/dev/null | tr ' ' '\n' | awk '/^[0-9.]+$/ { print; exit }')
    fi
    if [ -z "$addr" ] && has_cmd ifconfig; then
        addr=$(ifconfig 2>/dev/null | awk '/inet / { if ($2 != "127.0.0.1" && $2 !~ /^127\./) { print $2; exit } }')
    fi
    if [ -z "$addr" ]; then
        addr=$UNKNOWN
    fi
    printf '%s' "$addr"
}

get_local_ipv6() {
    # 本机全局 IPv6(纯本地查询); 没有则返回 unknown
    local addr=''
    if has_cmd ip; then
        addr=$(ip -6 -o addr show scope global 2>/dev/null | awk '{ split($4, a, "/"); if (a[1] !~ /^fe80/) { print a[1]; exit } }')
    fi
    if [ -z "$addr" ] && has_cmd ifconfig; then
        addr=$(ifconfig 2>/dev/null | awk '/inet6/ && $2 !~ /^fe80/ && $2 != "::1" { print $2; exit }')
    fi
    if [ -z "$addr" ]; then
        addr=$UNKNOWN
    fi
    printf '%s' "$addr"
}

ip_address() {
    # 集中设置面板所有网络字段(isp_info / geo_info / ipv4_address / ipv6_address),
    # 保证它们都不会是空字符串。
    fetch_ipinfo

    local public_ip='' country='' city='' org='' local4='' local6=''
    public_ip=$(json_value ip)
    country=$(json_value country)
    city=$(json_value city)
    org=$(json_value org)

    # 运营商: 取不到时回落 unknown, 不留空值
    if [ -n "$org" ]; then
        isp_info=$org
    else
        isp_info=$UNKNOWN
    fi

    # 地理位置
    if [ -z "$country" ] && [ -z "$city" ]; then
        geo_info=$UNKNOWN
    elif [ -z "$city" ]; then
        geo_info=$country
    elif [ -z "$country" ]; then
        geo_info=$city
    else
        geo_info="$country $city"
    fi

    local4=$(get_local_ip)
    local6=$(get_local_ipv6)

    if is_china_isp "$country" "$org"; then
        # 中国大陆出口通常是运营商 NAT/共享地址, 对本机排障意义不大, 直接显示本机地址;
        # country/org 都取不到时同样回落到本机地址或 unknown, 不留空值。
        ipv4_address=$local4
    else
        # 拿不到公网 IPv4 时回落到本机地址, 但必须标注清楚, 否则内网地址会被误读成
        # 公网地址(ipinfo 请求失败时"运营商"一行同时会显示 unknown)。
        local ipv4_note=''
        case "$public_ip" in
            '')
                ipv4_note='本机地址, 公网 IP 未获取'
                ;;
            *:*)
                ipv4_note='本机地址, 公网出口为 IPv6'
                ;;
            *)
                ipv4_note=''
                ;;
        esac
        if [ -z "$ipv4_note" ]; then
            ipv4_address=$public_ip
        elif [ "$local4" = "$UNKNOWN" ]; then
            ipv4_address=$UNKNOWN
        else
            ipv4_address="$local4 ($ipv4_note)"
        fi
    fi

    # IPv6: 优先用本次请求返回的公网 IPv6, 否则看本机是否有全局 IPv6 地址。
    # 没有 IPv6 出口时明确显示 unknown, 避免整行空白。
    case "$public_ip" in
        *:*)
            ipv6_address=$public_ip
            ;;
        *)
            if [ "$local6" != "$UNKNOWN" ]; then
                ipv6_address=$local6
            else
                ipv6_address=$UNKNOWN
            fi
            ;;
    esac
    return 0
}

# ---------- 各项系统信息 ----------

get_hostname() {
    # uname -n 可能不存在: 逐级回退 uname -> hostname -> /proc/sys/kernel/hostname
    local value=''
    if has_cmd uname; then
        value=$(uname -n 2>/dev/null)
    fi
    if [ -z "$value" ] && has_cmd hostname; then
        value=$(hostname 2>/dev/null)
    fi
    if [ -z "$value" ] && [ -r /proc/sys/kernel/hostname ]; then
        read -r value < /proc/sys/kernel/hostname
    fi
    if [ -z "$value" ] && [ -r /etc/hostname ]; then
        read -r value < /etc/hostname
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_kernel() {
    local value=''
    if has_cmd uname; then
        value=$(uname -r 2>/dev/null)
    fi
    if [ -z "$value" ] && [ -r /proc/version ]; then
        value=$(awk '{ print $3; exit }' /proc/version 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_arch() {
    local value=''
    if has_cmd uname; then
        value=$(uname -m 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_os_info() {
    # /etc/os-release 可能缺失(极简容器), 依次回退 /usr/lib/os-release -> /etc/issue
    local info='' file=''
    for file in /etc/os-release /usr/lib/os-release; do
        if [ -r "$file" ]; then
            info=$(awk '/^PRETTY_NAME=/ { sub(/^PRETTY_NAME=/, ""); gsub(/^"|"$/, ""); print; exit }' "$file" 2>/dev/null)
        fi
        if [ -n "$info" ]; then
            break
        fi
    done
    if [ -z "$info" ] && [ -r /etc/issue ]; then
        # /etc/issue 可能不存在, 所以先判 -r; 同时去掉 \\n \\l 之类的转义序列
        info=$(awk 'NR == 1 { sub(/\\[a-zA-Z].*$/, ""); sub(/[[:space:]]+$/, ""); print; exit }' /etc/issue 2>/dev/null)
    fi
    if [ -z "$info" ]; then
        info=$UNKNOWN
    fi
    printf '%s' "$info"
}

get_cpu_model() {
    # lscpu 可能不存在: 回退 /proc/cpuinfo(x86 用 model name,
    # ARM 用 Hardware/Model/cpu model)
    local model=''
    if has_cmd lscpu; then
        model=$(lscpu 2>/dev/null | awk -F':[[:space:]]*' '/^Model name:/ { print $2; exit }')
    fi
    if [ -z "$model" ] && [ -r /proc/cpuinfo ]; then
        model=$(awk -F':[[:space:]]*' '/^model name|^Model|^Hardware|^cpu model/ { print $2; exit }' /proc/cpuinfo 2>/dev/null)
    fi
    if [ -z "$model" ]; then
        model=$UNKNOWN
    fi
    printf '%s' "$model"
}

get_cpu_cores() {
    local value=''
    if has_cmd nproc; then
        value=$(nproc 2>/dev/null)
    fi
    if [ -z "$value" ] && has_cmd getconf; then
        value=$(getconf _NPROCESSORS_ONLN 2>/dev/null)
    fi
    if [ -z "$value" ] && [ -r /proc/cpuinfo ]; then
        value=$(awk '/^processor[[:space:]]*:/ { n++ } END { if (n > 0) print n }' /proc/cpuinfo 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_cpu_freq() {
    # ARM 的 /proc/cpuinfo 往往没有 cpu MHz 行, 字段位置也不固定, 所以:
    #   1) 在 cpu MHz 行里取第一个数值(不依赖字段位置);
    #   2) 取不到再用 lscpu 的 CPU MHz / CPU max MHz;
    #   3) 仍然取不到(ARM 常见)显示 unknown。
    local mhz=''
    if [ -r /proc/cpuinfo ]; then
        mhz=$(awk -F':[[:space:]]*' '
            tolower($1) ~ /^cpu[[:space:]]*mhz/ {
                line = $2
                gsub(/[^0-9.]/, " ", line)
                n = split(line, parts, " ")
                for (i = 1; i <= n; i++) {
                    if (parts[i] ~ /^[0-9]/ && parts[i] + 0 > 0) {
                        print parts[i]
                        exit
                    }
                }
            }' /proc/cpuinfo 2>/dev/null)
    fi
    if [ -z "$mhz" ] && has_cmd lscpu; then
        mhz=$(lscpu 2>/dev/null | awk -F':[[:space:]]*' '/CPU max MHz|CPU MHz/ { print $2; exit }')
    fi
    if [ -z "$mhz" ]; then
        printf '%s' "$UNKNOWN"
        return 0
    fi
    # >= 1000 MHz 用 GHz 显示(1 位小数), 否则用 MHz
    awk -v m="$mhz" 'BEGIN {
        if (m + 0 <= 0) {
            print "unknown"
            exit
        }
        if (m + 0 >= 1000) {
            printf "%.1f GHz", (m + 0) / 1000
        } else {
            printf "%.0f MHz", m + 0
        }
    }'
}

get_cpu_usage() {
    # 采样 /proc/stat 两次(间隔 1 秒)计算整体 CPU 占用。
    # 直接 read 第一行(聚合 cpu 行), 并对空值/全 0(除零)做保护, 失败时输出 unknown。
    if [ ! -r /proc/stat ]; then
        printf '%s' "$UNKNOWN"
        return 0
    fi
    local cpu_label='' u1='' n1='' s1='' i1='' w1='' q1='' sq1='' st1=''
    local u2='' n2='' s2='' i2='' w2='' q2='' sq2='' st2=''
    local busy1='' idle1='' busy2='' idle2='' total='' delta_busy=''
    read -r cpu_label u1 n1 s1 i1 w1 q1 sq1 st1 guest guest_nice < /proc/stat
    sleep 1
    read -r cpu_label u2 n2 s2 i2 w2 q2 sq2 st2 guest guest_nice < /proc/stat
    # busy = user + nice + system + irq + softirq + steal; idle = idle + iowait
    busy1=$((u1 + n1 + s1 + q1 + sq1 + st1))
    idle1=$((i1 + w1))
    busy2=$((u2 + n2 + s2 + q2 + sq2 + st2))
    idle2=$((i2 + w2))
    delta_busy=$((busy2 - busy1))
    total=$((busy2 + idle2 - busy1 - idle1))
    case "$delta_busy" in
        ''|*[!0-9]*)
            printf '%s' "$UNKNOWN"
            return 0
            ;;
    esac
    case "$total" in
        ''|*[!0-9]*|0)
            printf '%s' "$UNKNOWN"
            return 0
            ;;
    esac
    awk -v b="$delta_busy" -v t="$total" 'BEGIN { printf "%.0f", b * 100 / t }'
    return 0
}

get_load() {
    # 优先用 uptime 输出; uptime 缺失或输出无法解析时用 /proc/loadavg
    local value=''
    if has_cmd uptime; then
        # 不依赖字段位置与语言之外的差异, 只取 "load average:" 之后的内容
        value=$(uptime 2>/dev/null | sed -n 's/.*load average[s]*:[[:space:]]*//p')
    fi
    if [ -z "$value" ] && [ -r /proc/loadavg ]; then
        value=$(awk '{ print $1, $2, $3; exit }' /proc/loadavg 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_mem_info() {
    # 物理内存: free 缺失时回退 /proc/meminfo(单位 kB -> MB)
    local info=''
    if has_cmd free; then
        info=$(free -b 2>/dev/null | awk 'NR == 2 { printf "%.2f/%.2fM (%.2f%%)", $3 / 1024 / 1024, $2 / 1024 / 1024, ($2 > 0 ? $3 * 100 / $2 : 0) }')
    fi
    if [ -z "$info" ] && [ -r /proc/meminfo ]; then
        info=$(awk '
            /^MemTotal:/ { total = $2 }
            /^MemAvailable:/ { avail = $2; have_avail = 1 }
            /^MemFree:/ { free_mem = $2 }
            /^Buffers:/ { buffers = $2 }
            /^Cached:/ { cached = $2 }
            END {
                if (total > 0) {
                    if (have_avail == 1) {
                        used = total - avail
                    } else {
                        used = total - free_mem - buffers - cached
                    }
                    printf "%.2f/%.2fM (%.2f%%)", used / 1024, total / 1024, used * 100 / total
                }
            }' /proc/meminfo 2>/dev/null)
    fi
    if [ -z "$info" ]; then
        info=$UNKNOWN
    fi
    printf '%s' "$info"
}

get_swap_info() {
    # 虚拟内存: 除法前必须判 total, 否则交换分区为 0 时会除零
    local info=''
    if has_cmd free; then
        info=$(free -m 2>/dev/null | awk 'NR == 3 { used = $3; total = $2; pct = (total > 0) ? used * 100 / total : 0; printf "%dM/%dM (%d%%)", used, total, pct }')
    fi
    if [ -z "$info" ] && [ -r /proc/meminfo ]; then
        info=$(awk '
            /^SwapTotal:/ { total = $2 }
            /^SwapFree:/ { swap_free = $2 }
            END {
                if (total > 0) {
                    used = total - swap_free
                    printf "%dM/%dM (%d%%)", used / 1024, total / 1024, used * 100 / total
                } else {
                    printf "0M/0M (0%%)"
                }
            }' /proc/meminfo 2>/dev/null)
    fi
    if [ -z "$info" ]; then
        info=$UNKNOWN
    fi
    printf '%s' "$info"
}

read_fs_record() {
    # 用 `df -P -h <路径>` 由 df 自己解析该路径所在的文件系统, 对 btrfs 子卷、
    # overlayfs(容器)、LVM、bind mount 都成立; -P 同时保证设备名过长时不折行。
    # 表头行的第 5 字段正好是 `Use%`, 也满足 `$5 ~ /%$/`, 必须用 NR > 1 跳过,
    # 否则会输出表头字段名而不是真实占用。数据行固定为:
    #   设备 容量 已用 可用 百分比 挂载点
    # 结果写入全局变量 FS_USAGE / FS_MOUNT / FS_DEVICE, 失败返回 1。
    FS_USAGE=''
    FS_MOUNT=''
    FS_DEVICE=''
    local line='' rest=''
    line=$(df -P -h "$1" 2>/dev/null | awk 'NR > 1 && $5 ~ /%$/ {
        mount = $6
        for (i = 7; i <= NF; i++) {
            mount = mount " " $i
        }
        printf "%s/%s (%s)|%s|%s", $3, $2, $5, mount, $1
        exit
    }')
    if [ -z "$line" ]; then
        return 1
    fi
    FS_USAGE=${line%%|*}
    rest=${line#*|}
    FS_DEVICE=${rest##*|}
    FS_MOUNT=${rest%%|*}
    return 0
}

get_disk_info() {
    local result='' root_mount='' root_device='' var_mount='' var_device=''
    if ! read_fs_record /; then
        printf '%s' "$UNKNOWN"
        return 0
    fi
    result=$FS_USAGE
    root_mount=$FS_MOUNT
    root_device=$FS_DEVICE
    # /var 常常单独分区。只在它确实是“另一个文件系统”时才追加, 避免重复显示:
    #   * 挂载点与 / 相同 -> 同一个文件系统;
    #   * 设备名相同且是真实块设备(/dev/...) -> 同一文件系统的 bind mount;
    #   * overlay/none/tmpfs 这类伪设备名不参与比较(不同挂载点可能同名)。
    if [ -d /var ] && read_fs_record /var; then
        var_mount=$FS_MOUNT
        var_device=$FS_DEVICE
        if [ "$var_mount" != "$root_mount" ]; then
            case "$root_device" in
                /dev/*)
                    if [ "$var_device" = "$root_device" ]; then
                        printf '%s' "$result"
                        return 0
                    fi
                    ;;
            esac
            result="$result | /var: $FS_USAGE"
        fi
    fi
    printf '%s' "$result"
}

get_dns_info() {
    # /etc/resolv.conf 可能不存在(或指向 systemd-resolved 的本地存根)
    local value='' upstream=''
    if [ -r /etc/resolv.conf ]; then
        value=$(awk '/^[[:space:]]*nameserver[[:space:]]+/ { printf "%s ", $2 }' /etc/resolv.conf 2>/dev/null)
        value=${value% }
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    elif [ "$value" = '127.0.0.53' ] && has_cmd resolvectl; then
        # Ubuntu 22.04+ 默认用 systemd-resolved, 存根地址本身没有信息量,
        # 顺带把真实上游 DNS 也显示出来(取不到就保持原样)。
        upstream=$(resolvectl status 2>/dev/null | awk '/DNS Servers:/ { sub(/^[^:]*:[[:space:]]*/, ""); printf "%s ", $0 }')
        upstream=${upstream% }
        if [ -n "$upstream" ]; then
            value="$value (systemd-resolved 上游: $upstream)"
        fi
    fi
    printf '%s' "$value"
}

get_sysctl() {
    # sysctl 缺失时直接读 /proc/sys 下的同名文件(net.ipv4.x -> /proc/sys/net/ipv4/x)
    local value='' path=''
    if has_cmd sysctl; then
        value=$(sysctl -n "$1" 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        path="/proc/sys/$(printf '%s' "$1" | tr '.' '/')"
        if [ -r "$path" ]; then
            read -r value < "$path"
        fi
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

output_status() {
    # 网卡累计收发流量(全局变量 rx / tx)。
    # 只统计物理网卡命名(eth/ens/enp/eno+数字): 网桥、bond、
    # docker0/veth 等虚拟接口的流量与会话重复, 计入会翻倍。
    rx=$UNKNOWN
    tx=$UNKNOWN
    if [ ! -r /proc/net/dev ]; then
        return 0
    fi
    local output=''
    output=$(awk 'BEGIN { rx_total = 0; tx_total = 0 }
        $1 ~ /^(eth|ens|enp|eno)[0-9]+/ {
            rx_total += $2
            tx_total += $10
        }
        END {
            rx_units = "Bytes";
            tx_units = "Bytes";
            if (rx_total >= 1024) { rx_total /= 1024; rx_units = "K"; }
            if (rx_total >= 1024) { rx_total /= 1024; rx_units = "M"; }
            if (rx_total >= 1024) { rx_total /= 1024; rx_units = "G"; }
            if (tx_total >= 1024) { tx_total /= 1024; tx_units = "K"; }
            if (tx_total >= 1024) { tx_total /= 1024; tx_units = "M"; }
            if (tx_total >= 1024) { tx_total /= 1024; tx_units = "G"; }
            printf "%.2f%s %.2f%s", rx_total, rx_units, tx_total, tx_units;
        }' /proc/net/dev 2>/dev/null)
    if [ -n "$output" ]; then
        read -r rx tx <<< "$output"
    fi
    if [ -z "$rx" ]; then
        rx=$UNKNOWN
    fi
    if [ -z "$tx" ]; then
        tx=$UNKNOWN
    fi
    return 0
}

count_connections() {
    # 用 NR > 1 去掉表头行(不依赖 ss 的 -H 选项, 老版本 iproute2 没有);
    # ss 不存在时退回 netstat, 两者都没有(或执行失败)显示 unknown。
    local type="$1" count='' raw=''
    if [ "$type" != 't' ] && [ "$type" != 'u' ]; then
        printf '%s' "$UNKNOWN"
        return 0
    fi
    if has_cmd ss; then
        raw=$(ss "-$type" 2>/dev/null)
        if [ $? -eq 0 ]; then
            count=$(printf '%s\n' "$raw" | awk 'NR > 1 { n++ } END { print n + 0 }')
        fi
    elif has_cmd netstat; then
        # netstat 的表头不以 tcp/udp 开头, 按行首协议名过滤即可
        raw=$(netstat "-${type}n" 2>/dev/null)
        if [ $? -eq 0 ]; then
            count=$(printf '%s\n' "$raw" | awk '/^tcp|^udp/ { n++ } END { print n + 0 }')
        fi
    fi
    if [ -z "$count" ]; then
        count=$UNKNOWN
    fi
    printf '%s' "$count"
}

get_uptime() {
    local value=''
    if [ -r /proc/uptime ]; then
        value=$(awk -F. '{
            run_days = int($1 / 86400);
            run_hours = int(($1 % 86400) / 3600);
            run_minutes = int(($1 % 3600) / 60);
            if (run_days > 0) printf "%d天 ", run_days;
            if (run_hours > 0) printf "%d时 ", run_hours;
            printf "%d分", run_minutes;
        }' /proc/uptime 2>/dev/null)
    fi
    if [ -z "$value" ] && has_cmd uptime; then
        value=$(uptime -p 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

get_current_time() {
    local value=''
    if has_cmd date; then
        value=$(date '+%Y-%m-%d %I:%M %p' 2>/dev/null)
    fi
    if [ -z "$value" ]; then
        value=$UNKNOWN
    fi
    printf '%s' "$value"
}

current_timezone() {
    # timedatectl 在容器/最小化系统里可能缺失或没有输出, /etc/issue 也可能不存在,
    # 因此逐级回退:
    #   Alpine(/etc/issue, 先判 -r) -> timedatectl -> date -> /etc/timezone。
    local tz=''
    if [ -r /etc/issue ] && grep -qi 'alpine' /etc/issue 2>/dev/null; then
        tz=$(date '+%Z %z' 2>/dev/null)
    elif has_cmd timedatectl; then
        tz=$(timedatectl 2>/dev/null | awk -F':[[:space:]]*' '/Time zone/ { print $2; exit }')
        if [ -z "$tz" ]; then
            tz=$(date '+%Z %z' 2>/dev/null)
        fi
    else
        tz=$(date '+%Z %z' 2>/dev/null)
    fi
    if [ -z "$tz" ] && [ -r /etc/timezone ]; then
        read -r tz < /etc/timezone
    fi
    if [ -z "$tz" ]; then
        tz=$UNKNOWN
    fi
    printf '%s' "$tz"
}

# ---------- 面板 ----------

linux_info() {
    local cpu_info='' cpu_usage_percent='' cpu_usage_display='' cpu_cores='' cpu_freq=''
    local mem_info='' swap_info='' disk_info='' load='' dns_addresses=''
    local cpu_arch='' host_name='' kernel_version='' congestion_algorithm='' queue_algorithm=''
    local os_info='' current_time='' timezone='' runtime='' tcp_count='' udp_count=''

    echo -e "${gl_kjlan}正在查询系统信息……${gl_bai}"

    # 网络信息(单次请求)最先执行, 让用户在等待网络时就先看到提示。
    ip_address

    cpu_info=$(get_cpu_model)
    cpu_usage_percent=$(get_cpu_usage)
    cpu_cores=$(get_cpu_cores)
    cpu_freq=$(get_cpu_freq)
    mem_info=$(get_mem_info)
    swap_info=$(get_swap_info)
    disk_info=$(get_disk_info)
    load=$(get_load)
    dns_addresses=$(get_dns_info)
    cpu_arch=$(get_arch)
    host_name=$(get_hostname)
    kernel_version=$(get_kernel)
    congestion_algorithm=$(get_sysctl net.ipv4.tcp_congestion_control)
    queue_algorithm=$(get_sysctl net.core.default_qdisc)
    os_info=$(get_os_info)
    output_status
    current_time=$(get_current_time)
    runtime=$(get_uptime)
    timezone=$(current_timezone)
    tcp_count=$(count_connections t)
    udp_count=$(count_connections u)

    # 取不到 CPU 占用率时不显示 "unknown%"
    case "$cpu_usage_percent" in
        ''|"$UNKNOWN")
            cpu_usage_display=$UNKNOWN
            ;;
        *)
            cpu_usage_display="${cpu_usage_percent}%"
            ;;
    esac

    echo -e "系统信息查询"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}主机名:         ${gl_bai}$host_name"
    echo -e "${gl_kjlan}系统版本:       ${gl_bai}$os_info"
    echo -e "${gl_kjlan}Linux版本:      ${gl_bai}$kernel_version"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}CPU架构:        ${gl_bai}$cpu_arch"
    echo -e "${gl_kjlan}CPU型号:        ${gl_bai}$cpu_info"
    echo -e "${gl_kjlan}CPU核心数:      ${gl_bai}$cpu_cores"
    echo -e "${gl_kjlan}CPU频率:        ${gl_bai}$cpu_freq"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}CPU占用:        ${gl_bai}$cpu_usage_display"
    echo -e "${gl_kjlan}系统负载:       ${gl_bai}$load"
    echo -e "${gl_kjlan}TCP|UDP连接数:  ${gl_bai}$tcp_count|$udp_count"
    echo -e "${gl_kjlan}物理内存:       ${gl_bai}$mem_info"
    echo -e "${gl_kjlan}虚拟内存:       ${gl_bai}$swap_info"
    echo -e "${gl_kjlan}硬盘占用:       ${gl_bai}$disk_info"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}总接收:         ${gl_bai}$rx"
    echo -e "${gl_kjlan}总发送:         ${gl_bai}$tx"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}网络算法:       ${gl_bai}$congestion_algorithm $queue_algorithm"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}运营商:         ${gl_bai}$isp_info"
    echo -e "${gl_kjlan}IPv4地址:       ${gl_bai}$ipv4_address"
    echo -e "${gl_kjlan}IPv6地址:       ${gl_bai}$ipv6_address"
    echo -e "${gl_kjlan}DNS地址:        ${gl_bai}$dns_addresses"
    echo -e "${gl_kjlan}地理位置:       ${gl_bai}$geo_info"
    echo -e "${gl_kjlan}系统时间:       ${gl_bai}$timezone $current_time"
    echo -e "${gl_kjlan}-------------"
    echo -e "${gl_kjlan}运行时长:       ${gl_bai}$runtime"
    echo
}

# ---------- 入口 ----------
linux_info
)

# ---------- inline_swap：虚拟内存 ----------
inline_swap() (
# ============================================================
# 虚拟内存（swapfile）
# 只管理 /swapfile 单文件 swap，不会对块设备执行 swapoff/wipefs/mkswap。
# 创建前检查磁盘空间；fallocate 不可用时回退 dd；改 /etc/fstab 前先备份。
# ============================================================

set -uo pipefail

GL_HUANG='\033[33m'
GL_LV='\033[32m'
GL_HONG='\033[31m'
GL_BAI='\033[0m'

SWAPFILE='/swapfile'
FSTAB='/etc/fstab'
FSTAB_ENTRY="${SWAPFILE} none swap sw 0 0"
# 允许的最大值（MB），防止误输入 99999999 写满磁盘
MAX_SWAP_MB=1048576
MIN_SWAP_MB=64

info() { echo -e "${GL_HUANG}$1${GL_BAI}"; }
ok()   { echo -e "${GL_LV}$1${GL_BAI}"; }
err()  { echo -e "${GL_HONG}$1${GL_BAI}" >&2; }

root_use() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        err '请以 root 用户运行菜单（例如 sudo bash menu.sh）。'
        exit 1
    fi
}

# ---------- 查询 ----------
swap_total_mb() {
    free -m 2>/dev/null | awk 'NR==3{print $2+0}'
}

swap_used_mb() {
    free -m 2>/dev/null | awk 'NR==3{print $3+0}'
}

swap_info_line() {
    local total used percent
    total="$(swap_total_mb)"
    used="$(swap_used_mb)"
    if [ "$total" -eq 0 ]; then
        percent=0
    else
        percent=$((used * 100 / total))
    fi
    printf '%dM/%dM (%d%%)' "$used" "$total" "$percent"
}

# 根分区可用空间（MB）
root_avail_mb() {
    df -Pk / 2>/dev/null | awk 'NR==2{printf "%d", $4/1024}'
}

root_fstype() {
    df -PT / 2>/dev/null | awk 'NR==2{print $2}'
}

fstab_has_swapfile() {
    grep -qsE "^[[:space:]]*${SWAPFILE}[[:space:]]" "$FSTAB"
}

# 检查是否存在非 /swapfile 的块设备 swap，仅提示不处理
other_block_swaps() {
    awk 'NR>1 && $1 ~ /^\/dev\// {print $1}' /proc/swaps 2>/dev/null
}

# ---------- 核心操作 ----------
create_swapfile() {
    local size_mb="$1"
    local fstype avail need_mb

    # 参数校验
    case "$size_mb" in
        ''|*[!0-9]*)
            err "虚拟内存大小必须是纯数字（单位 MB），收到：'${size_mb}'"
            return 1
            ;;
    esac
    size_mb="$((10#${size_mb}))"
    if [ "$size_mb" -lt "$MIN_SWAP_MB" ] || [ "$size_mb" -gt "$MAX_SWAP_MB" ]; then
        err "大小必须在 ${MIN_SWAP_MB}-${MAX_SWAP_MB} MB 之间，收到：${size_mb}"
        return 1
    fi

    fstype="$(root_fstype)"
    avail="$(root_avail_mb)"
    if [ -z "$avail" ]; then
        err '无法读取根分区可用空间，已中止。'
        return 1
    fi
    # 需要额外预留 64M（文件系统元数据/日志）
    need_mb=$((size_mb + 64))
    if [ "$avail" -lt "$need_mb" ]; then
        err "根分区可用空间不足：需要约 ${need_mb}M，当前仅 ${avail}M。"
        err '已中止，未做任何修改。'
        return 1
    fi
    info "根分区文件系统：${fstype:-未知}，可用 ${avail}M，将创建 ${size_mb}M 的 ${SWAPFILE}"

    # 提示其它块设备 swap（不做任何破坏性操作）
    local blocks
    blocks="$(other_block_swaps)"
    if [ -n "$blocks" ]; then
        info "检测到以下块设备 swap（本选项不会改动它们）："
        printf '  %s\n' $blocks
    fi

    # 关闭并删除旧 swapfile
    if [ -e "$SWAPFILE" ]; then
        if swapon --show=NAME --noheadings 2>/dev/null | grep -Fxq "$SWAPFILE"; then
            swapoff "$SWAPFILE" 2>/dev/null || { err "无法关闭 ${SWAPFILE}（可能仍在使用）。"; return 1; }
        fi
        rm -f -- "$SWAPFILE" || { err "无法删除旧 ${SWAPFILE}。"; return 1; }
    fi

    # 创建文件：fallocate 快，但 btrfs/zfs 上受限，失败则回退 dd
    local created=no
    if command -v fallocate >/dev/null 2>&1; then
        if fallocate -l "${size_mb}M" "$SWAPFILE" 2>/dev/null; then
            created=yes
        fi
    fi
    if [ "$created" = 'no' ]; then
        info 'fallocate 不可用或不支持该文件系统，改用 dd 方式（较慢，请耐心等待）...'
        local count
        count=$((size_mb * 1024))
        if ! dd if=/dev/zero of="$SWAPFILE" bs=1024 count="$count" status=none; then
            err 'dd 创建 swapfile 失败。'
            rm -f -- "$SWAPFILE"
            return 1
        fi
        created=yes
    fi

    chmod 600 "$SWAPFILE" || { err 'chmod 600 失败。'; return 1; }
    if ! mkswap -f "$SWAPFILE" >/dev/null; then
        err 'mkswap 失败。'
        rm -f -- "$SWAPFILE"
        return 1
    fi
    if ! swapon "$SWAPFILE"; then
        err 'swapon 失败，请检查内核是否支持 swapfile 及 SELinux/AppArmor 策略。'
        return 1
    fi

    # 写入 fstab（先备份，再保证是独立完整的一行）
    local stamp
    stamp="$(date +%Y%m%d-%H%M%S)"
    if [ -f "$FSTAB" ]; then
        cp -a "$FSTAB" "${FSTAB}.bak.${stamp}" 2>/dev/null || {
            err "备份 ${FSTAB} 失败，为避免破坏启动配置已中止（swap 已生效但未持久化）。"
            return 1
        }
        info "已备份：${FSTAB}.bak.${stamp}"
    fi

    # 删除旧的 /swapfile 条目
    sed -i -E "\|^[[:space:]]*${SWAPFILE}[[:space:]]|d" "$FSTAB"

    # 若文件末尾无换行，先补一个换行，避免与新条目拼接成一行
    if [ -s "$FSTAB" ] && [ -n "$(tail -c1 "$FSTAB")" ]; then
        printf '\n' >> "$FSTAB"
    fi
    printf '%s\n' "$FSTAB_ENTRY" >> "$FSTAB"

    # 校验 fstab 语法（可用时）
    if command -v findmnt >/dev/null 2>&1; then
        if ! findmnt --verify >/dev/null 2>&1; then
            info '提示：findmnt --verify 报告 fstab 存在告警，请执行 findmnt --verify 查看。'
        fi
    fi

    ok "虚拟内存已设置为 ${size_mb}M（${SWAPFILE}），并已写入 ${FSTAB}。"
    return 0
}

show_status() {
    echo -e "${GL_HUANG}当前虚拟内存: $(swap_info_line)${GL_BAI}"
    if command -v swapon >/dev/null 2>&1; then
        echo
        swapon --show 2>/dev/null || true
    fi
    echo
    if fstab_has_swapfile; then
        ok "${FSTAB} 中已有 ${SWAPFILE} 条目。"
    else
        info "${FSTAB} 中没有 ${SWAPFILE} 条目（重启后不会自动启用）。"
    fi
    local blocks
    blocks="$(other_block_swaps)"
    if [ -n "$blocks" ]; then
    info '检测到块设备 swap（本选项不会改动）：'
        printf '  %s\n' $blocks
    fi
}

swap_menu() {
    root_use
    while true; do
        echo '设置虚拟内存'
        echo -e "当前虚拟内存: ${GL_HUANG}$(swap_info_line)${GL_BAI}"
        echo '------------------------'
        echo '1. 分配1024M         2. 分配2048M         3. 分配4096M         4. 自定义大小'
        echo '5. 查看当前 swap 状态'
        echo '------------------------'
        echo '0. 返回上一级选单'
        echo '------------------------'
        read -r -e -p '请输入你的选择: ' choice || return 0
        case "$choice" in
            1) create_swapfile 1024 ;;
            2) create_swapfile 2048 ;;
            3) create_swapfile 4096 ;;
            4)
                local new_swap
                read -r -e -p '请输入虚拟内存大小（单位M，64-1048576）: ' new_swap || continue
                create_swapfile "$new_swap"
                ;;
            5) show_status ;;
            0|'') break ;;
            *) err '无效选项。'; sleep 1 ;;
        esac
        echo
        read -r -p '按回车键继续...' _ || true
    done
}

swap_menu
)

# ---------- inline_ufw：ufw 防火墙 ----------
inline_ufw() (
# ============================================================
# ufw 防火墙
# 交互菜单：启停、放行/删除规则、默认策略、日志级别、备份与恢复、重装/卸载。
# 约定：umask 077 只影响本模块创建的文件（备份 0600、备份目录 0700）；
#       恢复备份后显式修正 /etc/ufw 下文件的属主与权限。
# ============================================================

set -o pipefail
umask 077

readonly LOG_FILE="${UFW_MANAGER_LOG:-/var/log/ufw-manager.log}"
readonly BACKUP_DIR="${UFW_MANAGER_BACKUP_DIR:-/var/backups/ufw-manager}"
readonly LOCK_FILE="/run/lock/ufw-manager.lock"
UFW_BIN=""

log_msg() {
    local message="$1"
    printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$message" >> "$LOG_FILE" 2>/dev/null || true
}

pause_screen() {
    read -r -p "按回车键继续..." _ || true
}

die() {
    echo "错误：$1" >&2
    exit 1
}

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    die "请以 root 用户运行菜单，例如：sudo bash $0"
fi

# 防止同一台主机同时修改规则，避免规则编号和状态互相覆盖。
if command -v flock >/dev/null 2>&1; then
    exec 9>"$LOCK_FILE" || die "无法创建锁文件：$LOCK_FILE"
    flock -n 9 || die "已有另一个 UFW 管理脚本正在运行"
fi

detect_package_manager() {
    if command -v apt-get >/dev/null 2>&1; then
        printf '%s\n' apt
    elif command -v dnf >/dev/null 2>&1; then
        printf '%s\n' dnf
    elif command -v yum >/dev/null 2>&1; then
        printf '%s\n' yum
    elif command -v pacman >/dev/null 2>&1; then
        printf '%s\n' pacman
    elif command -v zypper >/dev/null 2>&1; then
        printf '%s\n' zypper
    else
        printf '%s\n' unknown
    fi
}

refresh_ufw_path() {
    UFW_BIN="$(command -v ufw 2>/dev/null || true)"
}

check_ufw_installed() {
    refresh_ufw_path
    if [[ -z "$UFW_BIN" ]]; then
        echo "UFW 尚未安装，请先选择“安装 UFW”。"
        pause_screen
        return 1
    fi
    return 0
}

# 统一执行 UFW 命令并记录修改操作；所有参数通过数组传递，避免 Shell 重新解析。
ufw_change() {
    local rendered
    printf -v rendered '%q ' "$@"
    if "$UFW_BIN" "$@"; then
        log_msg "SUCCESS ufw $rendered"
        return 0
    fi
    log_msg "FAILED ufw $rendered"
    echo "操作失败，请检查上面的 UFW 错误信息。" >&2
    return 1
}

backup_ufw() {
    local stamp archive
    [[ -d /etc/ufw ]] || { echo "未找到 /etc/ufw，无法备份。" >&2; return 1; }
    mkdir -p "$BACKUP_DIR" || { echo "无法创建备份目录：$BACKUP_DIR" >&2; return 1; }
    chmod 700 "$BACKUP_DIR" || true
    stamp="$(date '+%Y%m%d-%H%M%S-%N')"
    archive="$BACKUP_DIR/ufw-$stamp.tar.gz"
    if tar -czf "$archive" -C /etc ufw; then
        chmod 600 "$archive" || true
        log_msg "BACKUP $archive"
        echo "规则已备份到：$archive"
        return 0
    fi
    echo "备份失败，已取消后续操作。" >&2
    return 1
}

restore_ufw_backup() {
    check_ufw_installed || return
    [[ -d "$BACKUP_DIR" ]] || { echo "没有找到备份目录：$BACKUP_DIR"; pause_screen; return; }

    local -a backups=()
    mapfile -t backups < <(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'ufw-*.tar.gz' -printf '%f\n' | sort -r)
    if (( ${#backups[@]} == 0 )); then
        echo "没有找到 UFW 备份。"
        pause_screen
        return
    fi
    echo "可用备份："
    local i=1
    local item
    for item in "${backups[@]}"; do
        printf '  %d. %s\n' "$i" "$item"
        ((i++))
    done

    local choice selected archive_entries
    read -r -p "请选择备份编号：" choice
    [[ "$choice" =~ ^[0-9]{1,5}$ && 10#$choice -ge 1 && 10#$choice -le ${#backups[@]} ]] || {
        echo "备份编号无效。"
        pause_screen
        return
    }
    selected="${backups[$((10#$choice - 1))]}"
    local archive="$BACKUP_DIR/$selected"

    # 只允许恢复本选项生成的 /etc/ufw 相对路径，拒绝绝对路径和目录穿越条目。
    archive_entries="$(tar -tzf "$archive" 2>/dev/null)" || {
        echo "备份文件损坏或不是有效的 tar.gz。" >&2
        pause_screen
        return
    }
    while IFS= read -r item; do
        [[ "$item" == ufw/* && "$item" != *..* ]] || {
            echo "备份包含不安全路径，已拒绝恢复。" >&2
            pause_screen
            return
        }
    done <<< "$archive_entries"

    read -r -p "恢复前会先备份当前配置，确认恢复？请输入 RESTORE：" choice
    [[ "$choice" == RESTORE ]] || { echo "操作已取消。"; pause_screen; return; }
    backup_ufw || { pause_screen; return; }
    # 不用 --no-same-permissions：否则 ufw 自身要求的权限位会被 umask 077 改写
    if tar -xzf "$archive" -C /etc --no-same-owner && ufw_change reload; then
        # 修正属主与权限（ufw 要求 /etc/ufw 内文件属 root，且脚本需可执行）
        chown -R root:root /etc/ufw 2>/dev/null || true
        chmod 755 /etc/ufw 2>/dev/null || true
        find /etc/ufw -maxdepth 1 -type d -exec chmod 755 {} + 2>/dev/null || true
        find /etc/ufw -maxdepth 1 -type f -name '*.rules' -exec chmod 640 {} + 2>/dev/null || true
        find /etc/ufw -maxdepth 1 -type f -name '*.conf' -exec chmod 640 {} + 2>/dev/null || true
        find /etc/ufw -maxdepth 2 -type f -name '*.init' -exec chmod 755 {} + 2>/dev/null || true
        find /etc/ufw -maxdepth 2 -type f -name '*.rules' -path '*/before*' -exec chmod 640 {} + 2>/dev/null || true
        log_msg "RESTORE $archive"
        echo "备份已恢复，UFW 规则已重载。"
    else
        echo "恢复或重载失败，请检查当前配置。" >&2
    fi
    pause_screen
}

delete_ufw_backup() {
    check_ufw_installed || return
    [[ -d "$BACKUP_DIR" ]] || { echo "没有找到备份目录：$BACKUP_DIR"; pause_screen; return; }

    local -a backups=()
    mapfile -t backups < <(find "$BACKUP_DIR" -maxdepth 1 -type f -name 'ufw-*.tar.gz' -printf '%f\n' | sort -r)
    if (( ${#backups[@]} == 0 )); then
        echo "没有找到 UFW 备份。"
        pause_screen
        return
    fi

    echo "可删除的备份："
    local i=1 item
    for item in "${backups[@]}"; do
        printf '  %d. %s\n' "$i" "$item"
        ((i++))
    done

    local choice selected archive
    read -r -p "请选择要删除的备份编号：" choice
    [[ "$choice" =~ ^[0-9]{1,5}$ && 10#$choice -ge 1 && 10#$choice -le ${#backups[@]} ]] || {
        echo "备份编号无效。"
        pause_screen
        return
    }
    selected="${backups[$((10#$choice - 1))]}"
    archive="$BACKUP_DIR/$selected"
    read -r -p "将永久删除 $selected，请输入 DELETE 确认：" choice
    [[ "$choice" == DELETE ]] || { echo "操作已取消。"; pause_screen; return; }

    if rm -f -- "$archive" && [[ ! -e "$archive" ]]; then
        log_msg "DELETE_BACKUP $archive"
        echo "备份已删除：$selected"
    else
        echo "备份删除失败：$selected" >&2
    fi
    pause_screen
}

install_ufw() {
    refresh_ufw_path
    if [[ -n "$UFW_BIN" ]]; then
        echo "UFW 已安装：$UFW_BIN"
        pause_screen
        return 0
    fi

    local package_manager
    package_manager="$(detect_package_manager)"
    echo "检测到包管理器：$package_manager"
    case "$package_manager" in
        apt)
            if ! apt-get update; then
                echo "警告：apt-get update 失败，仍尝试安装。" >&2
            fi
            if ! DEBIAN_FRONTEND=noninteractive apt-get install -y ufw; then
                echo "ufw 安装命令返回非零，请查看上方 apt 输出。" >&2
            fi
            ;;
        dnf)
            dnf install -y ufw
            ;;
        yum)
            yum install -y ufw
            ;;
        pacman)
            pacman -S --noconfirm ufw
            ;;
        zypper)
            zypper --non-interactive install ufw
            ;;
        *)
            echo "无法识别包管理器，请手动安装 ufw。" >&2
            pause_screen
            return 1
            ;;
    esac

    refresh_ufw_path
    if [[ -n "$UFW_BIN" ]]; then
        echo "UFW 安装成功。"
        log_msg "INSTALL package_manager=$package_manager"
    else
        echo "安装命令执行后仍未找到 ufw，请检查安装结果。" >&2
        pause_screen
        return 1
    fi
    pause_screen
}

uninstall_firewall() {
    check_ufw_installed || return
    echo "警告：这会禁用 UFW、删除软件包，并清除防火墙配置。"
    read -r -p "请输入 UNINSTALL 确认：" confirm
    [[ "$confirm" == "UNINSTALL" ]] || { echo "操作已取消。"; pause_screen; return; }
    backup_ufw || { pause_screen; return; }

    if ! ufw_change --force disable; then
        echo "无法确认 UFW 已禁用，已停止卸载。" >&2
        pause_screen
        return
    fi

    local package_manager
    package_manager="$(detect_package_manager)"
    case "$package_manager" in
        apt) apt-get purge -y ufw ;;
        dnf) dnf remove -y ufw ;;
        yum) yum remove -y ufw ;;
        pacman) pacman -Rns --noconfirm ufw ;;
        zypper) zypper --non-interactive remove ufw ;;
        *) echo "无法识别包管理器，未删除软件包。" >&2; pause_screen; return 1 ;;
    esac
    refresh_ufw_path
    if [[ -z "$UFW_BIN" ]]; then
        log_msg "UNINSTALL package_manager=$package_manager"
        echo "UFW 已卸载。"
    else
        echo "卸载命令完成，但仍能找到 ufw，请检查包管理器状态。" >&2
    fi
    pause_screen
}

valid_port_number() {
    local number="$1"
    [[ "$number" =~ ^[0-9]{1,5}$ ]] || return 1
    (( 10#$number >= 1 && 10#$number <= 65535 ))
}

valid_port_spec() {
    local port_spec="$1" first last
    if [[ "$port_spec" =~ ^[0-9]{1,5}$ ]]; then
        valid_port_number "$port_spec"
        return
    fi
    if [[ "$port_spec" =~ ^([0-9]{1,5}):([0-9]{1,5})$ ]]; then
        first="${BASH_REMATCH[1]}"
        last="${BASH_REMATCH[2]}"
        valid_port_number "$first" && valid_port_number "$last" && (( 10#$first <= 10#$last ))
        return
    fi
    return 1
}

valid_source() {
    local source="$1"
    [[ "$source" == "any" ]] && return 0
    # 先限制字符集，UFW 负责进一步验证地址和掩码是否合法。
    [[ "$source" =~ ^[0-9A-Fa-f:.]+(/[0-9]{1,3})?$ ]]
}

valid_comment() {
    local comment="$1"
    [[ ${#comment} -le 120 ]] || return 1
    [[ "$comment" != *$'\r'* && "$comment" != *$'\n'* ]]
}

list_ports() {
    check_ufw_installed || return
    echo "当前 UFW 规则："
    "$UFW_BIN" status numbered
    pause_screen
}

open_port() {
    check_ufw_installed || return
    local port_spec proto_choice proto source comment
    read -r -p "请输入端口或范围（例如 22 或 8000:8080）：" port_spec
    if ! valid_port_spec "$port_spec"; then
        echo "端口必须是 1-65535，范围格式为 起始:结束。"
        pause_screen
        return
    fi

    echo "1. TCP"
    echo "2. UDP"
    echo "3. TCP 和 UDP"
    read -r -p "请选择协议 [1-3]（默认 1）：" proto_choice
    case "${proto_choice:-1}" in
        1) proto=tcp ;;
        2) proto=udp ;;
        3) proto=both ;;
        *) echo "无效协议选择。"; pause_screen; return ;;
    esac

    read -r -p "来源地址（留空表示任意来源，或输入 IPv4/IPv6/CIDR）：" source
    source="${source:-any}"
    if ! valid_source "$source"; then
        echo "来源地址格式不受支持。" >&2
        pause_screen
        return
    fi
    read -r -p "规则备注（可选，最多 120 字符）：" comment
    if ! valid_comment "$comment"; then
        echo "备注过长或包含控制字符。" >&2
        pause_screen
        return
    fi

    local args=()
    if [[ "$source" == "any" ]]; then
        if [[ "$proto" == both ]]; then
            args=(allow "$port_spec")
        else
            args=(allow "$port_spec/$proto")
        fi
    else
        args=(allow from "$source" to any port "$port_spec")
        [[ "$proto" == both ]] || args+=(proto "$proto")
    fi
    [[ -n "$comment" ]] && args+=(comment "$comment")

    if ufw_change "${args[@]}"; then
        echo "规则已添加。"
    fi
    pause_screen
}

allow_application() {
    check_ufw_installed || return
    echo "可用应用配置："
    "$UFW_BIN" app list
    local app
    read -r -p "请输入应用配置名称（例如 OpenSSH）：" app
    [[ -n "$app" && ${#app} -le 100 ]] || { echo "应用名称无效。"; pause_screen; return; }
    if "$UFW_BIN" app info "$app" >/dev/null 2>&1; then
        ufw_change allow "$app" && echo "应用规则已添加。"
    else
        echo "未找到应用配置：$app" >&2
    fi
    pause_screen
}

allow_from_source() {
    check_ufw_installed || return
    local source port_spec proto_choice proto comment

    read -r -p "请输入来源地址（IPv4/IPv6/CIDR）：" source
    if ! valid_source "$source" || [[ "$source" == "any" ]]; then
        echo "来源地址无效；此功能要求指定具体来源地址。" >&2
        pause_screen
        return
    fi

    read -r -p "请输入目标端口或端口范围（例如 22 或 8000:8080）：" port_spec
    if ! valid_port_spec "$port_spec"; then
        echo "端口必须是 1-65535，范围格式为 起始:结束。" >&2
        pause_screen
        return
    fi

    echo "1. TCP"
    echo "2. UDP"
    echo "3. TCP 和 UDP"
    read -r -p "请选择协议 [1-3]（默认 1）：" proto_choice
    case "${proto_choice:-1}" in
        1) proto=tcp ;;
        2) proto=udp ;;
        3) proto=both ;;
        *) echo "无效协议选择。"; pause_screen; return ;;
    esac

    read -r -p "规则备注（可选，最多 120 字符）：" comment
    if ! valid_comment "$comment"; then
        echo "备注过长或包含控制字符。" >&2
        pause_screen
        return
    fi

    local args=(allow from "$source" to any port "$port_spec")
    [[ "$proto" == both ]] || args+=(proto "$proto")
    [[ -n "$comment" ]] && args+=(comment "$comment")
    if ufw_change "${args[@]}"; then
        echo "已添加来源 $source 到端口 $port_spec 的允许规则。"
    fi
    pause_screen
}

delete_rule_by_number() {
    check_ufw_installed || return
    echo "当前规则列表："
    "$UFW_BIN" status numbered
    local number
    read -r -p "请输入要删除的规则编号：" number
    [[ "$number" =~ ^[0-9]{1,5}$ && 10#$number -gt 0 ]] || { echo "规则编号无效。"; pause_screen; return; }
    read -r -p "确认删除规则 $number？（y/N）：" confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "操作已取消。"; pause_screen; return; }
    if ufw_change --force delete "$number"; then
        echo "规则 $number 已删除。"
    fi
    pause_screen
}

enable_firewall() {
    check_ufw_installed || return
    read -r -p "确认启用 UFW？（y/N）：" confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "操作已取消。"; pause_screen; return; }
    if ufw_change --force enable; then
        echo "防火墙已启用。"
    fi
    pause_screen
}

disable_firewall() {
    check_ufw_installed || return
    read -r -p "禁用后主机将暂时失去 UFW 保护，确认？（y/N）：" confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "操作已取消。"; pause_screen; return; }
    if ufw_change --force disable; then
        echo "防火墙已禁用。"
    fi
    pause_screen
}

show_status() {
    check_ufw_installed || return
    "$UFW_BIN" status verbose
    pause_screen
}

set_default_policy() {
    check_ufw_installed || return
    echo "1. 拒绝进入（推荐）"
    echo "2. 允许进入"
    read -r -p "进入策略 [1-2]（默认 1）：" incoming_choice
    echo "1. 允许出去（推荐）"
    echo "2. 拒绝出去"
    read -r -p "出去策略 [1-2]（默认 1）：" outgoing_choice
    local incoming=deny outgoing=allow
    [[ "${incoming_choice:-1}" == 2 ]] && incoming=allow
    [[ "${outgoing_choice:-1}" == 2 ]] && outgoing=deny
    read -r -p "将设置 incoming=$incoming、outgoing=$outgoing，确认？（y/N）：" confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "操作已取消。"; pause_screen; return; }
    ufw_change default "$incoming" incoming || { pause_screen; return; }
    if ufw_change default "$outgoing" outgoing; then
        echo "默认策略已更新。"
    fi
    pause_screen
}

set_logging() {
    check_ufw_installed || return
    echo "可选级别：off、low、medium、high、full"
    local level
    read -r -p "请输入日志级别：" level
    case "$level" in
        off|low|medium|high|full) ;;
        *) echo "无效日志级别。"; pause_screen; return ;;
    esac
    if ufw_change logging "$level"; then
        echo "UFW 日志级别已设为：$level"
    fi
    pause_screen
}

reload_firewall() {
    check_ufw_installed || return
    if ufw_change reload; then
        echo "UFW 规则已重载。"
    fi
    pause_screen
}

reset_firewall() {
    check_ufw_installed || return
    echo "警告：重置会删除所有 UFW 规则并恢复默认配置。"
    read -r -p "请输入 RESET 确认：" confirm
    [[ "$confirm" == RESET ]] || { echo "操作已取消。"; pause_screen; return; }
    backup_ufw || { pause_screen; return; }
    if ufw_change --force reset; then
        echo "UFW 已重置并保持禁用状态。"
    fi
    pause_screen
}

show_menu() {
    echo "UFW 防火墙管理"
    echo "=============================================="
    echo "  1. 查看规则（带编号）"
    echo "  2. 开放端口/端口范围"
    echo "  3. 允许应用配置"
    echo "  4. 自定义来源放行端口"
    echo "  5. 删除规则"
    echo "  6. 启用防火墙"
    echo "  7. 禁用防火墙"
    echo "  8. 查看状态"
    echo "  9. 设置默认策略"
    echo " 10. 设置日志级别"
    echo " 11. 备份当前规则"
    echo " 12. 恢复规则备份"
    echo " 13. 删除规则备份"
    echo " 14. 重载规则"
    echo " 15. 重置 UFW"
    echo " 16. 安装 UFW"
    echo " 17. 卸载 UFW"
    echo "  0. 退出"
    echo "=============================================="
    printf '请选择操作 [0-17]: '
}

while true; do
    show_menu
    read -r choice || exit 0
    case "$choice" in
        1) list_ports ;;
        2) open_port ;;
        3) allow_application ;;
        4) allow_from_source ;;
        5) delete_rule_by_number ;;
        6) enable_firewall ;;
        7) disable_firewall ;;
        8) show_status ;;
        9) set_default_policy ;;
        10) set_logging ;;
        11) check_ufw_installed && backup_ufw; pause_screen ;;
        12) restore_ufw_backup ;;
        13) delete_ufw_backup ;;
        14) reload_firewall ;;
        15) reset_firewall ;;
        16) install_ufw ;;
        17) uninstall_firewall ;;
        0) echo "返回上级菜单。"; exit 0 ;;
        *) echo "无效选项，请重新选择。"; sleep 1 ;;
    esac
done
)

# ---------- inline_ipquality：IP 质量检测 ----------
# 来源：https://github.com/xykt/IPQuality（ip.sh v2026-12-25）
# 上游脚本假定未开启 set -u，这里在子 shell 内关掉，避免未定义变量中断检测
inline_ipquality() (
set +u
script_version="v2026-12-25"
check_bash(){
if ((BASH_VERSINFO[0]<4));then
echo "ERROR: Bash version is lower than 4.0!"
echo "Tips: Run the following script to automatically upgrade Bash."
echo "bash <(curl -sL https://raw.githubusercontent.com/xykt/IPQuality/main/ref/upgrade_bash.sh)"
exit 1
fi
}
check_bash
Font_B="\033[1m"
Font_D="\033[2m"
Font_I="\033[3m"
Font_U="\033[4m"
Font_Black="\033[30m"
Font_Red="\033[31m"
Font_Green="\033[32m"
Font_Yellow="\033[33m"
Font_Blue="\033[34m"
Font_Purple="\033[35m"
Font_Cyan="\033[36m"
Font_White="\033[37m"
Back_Black="\033[40m"
Back_Red="\033[41m"
Back_Green="\033[42m"
Back_Yellow="\033[43m"
Back_Blue="\033[44m"
Back_Purple="\033[45m"
Back_Cyan="\033[46m"
Back_White="\033[47m"
Font_Suffix="\033[0m"
Font_LineClear="\033[2K"
Font_LineUp="\033[1A"
declare IP=""
declare IPhide
declare fullIP=0
declare YY="cn"
declare -A maxmind
declare -A ipinfo
declare -A scamalytics
declare -A ipregistry
declare -A ipapi
declare -A abuseipdb
declare -A ip2location
declare -A dbip
declare -A ipwhois
declare -A ipdata
declare -A tiktok
declare -A disney
declare -A netflix
declare -A youtube
declare -A amazon
declare -A hbomax
declare -A iqiyi
declare -A reddit
declare -A chatgpt
declare -A claude
declare -A gemini
declare -A metaai
declare -A grok
declare -A wikipedia
declare IPV4
declare IPV6
declare IPV4check=1
declare IPV6check=1
declare IPV4work=0
declare IPV6work=0
declare ERRORcode=0
declare shelp
declare -A swarn
declare -A sinfo
declare -A shead
declare -A sbasic
declare -A stype
declare -A sscore
declare -A sfactor
declare -A smedia
declare -A smail
declare -A smailstatus
declare -A stail
declare mode_no=0
declare mode_yes=0
declare mode_lite=0
declare mode_json=0
declare mode_menu=0
declare mode_output=0
declare mode_privacy=0
declare ipjson
declare ibar=0
declare bar_pid
declare ibar_step=0
declare main_pid=$$
declare PADDING=""
declare useNIC=""
declare usePROXY=""
declare CurlARG=""
declare UA_Browser
declare rawgithub
declare Media_Cookie
declare IATA_Database
declare ISO3166_Data=""
shelp_lines=(
"IP QUALITY CHECK SCRIPT IP质量体检脚本"
"Interactive Interface:  bash <(curl -sL https://IP.Check.Place) -EM"
"交互界面：              bash <(curl -sL https://IP.Check.Place) -M"
"Parameters 参数运行: bash <(curl -sL https://IP.Check.Place) [-4] [-6] [-f] [-h] [-i iface] [-j] [-l language] [-n] [-o outputpath] [-p] [-x proxy] [-y] [-E] [-M]"
"            -4                             Test IPv4                                  测试IPv4"
"            -6                             Test IPv6                                  测试IPv6"
"            -f                             Show full IP on reports                    报告展示完整IP地址"
"            -h                             Help information                           帮助信息"
"            -i eth0                        Specify network interface                  指定检测网卡"
"               ipaddress                   Specify outbound IP Address                指定检测出口IP"
"            -j                             JSON output                                JSON输出"
"            -l cn|en|jp|es|de|fr|ru|pt     Specify script language                    指定报告语言"
"            -n                             No OS or dependencies check                跳过系统检测及依赖安装"
"            -o /path/to/file.ansi          Output ANSI report to file                 输出ANSI报告至文件"
"               /path/to/file.json          Output JSON result to file                 输出JSON结果至文件"
"               /path/to/file.anyother      Output plain text report to file           输出纯文本报告至文件"
"            -p                             Privacy mode - no generate report link     隐私模式：不生成报告链接"
"            -x http://usr:pwd@proxyurl:p   Specify http proxy                         指定http代理"
"               https://usr:pwd@proxyurl:p  Specify https proxy                        指定https代理"
"               socks5://usr:pwd@proxyurl:p Specify socks5 proxy                       指定socks5代理"
"            -y                             Install dependencies without interupt      自动安装依赖"
"            -E                             Specify English Output                     指定英文输出"
"            -M                             Run with Interactive Interface             交互界面方式运行")
shelp=$(printf "%s\n" "${shelp_lines[@]}")
set_language(){
case "$YY" in
"en"|"jp"|"es"|"de"|"fr"|"ru"|"pt")swarn[1]="ERROR: Unsupported parameters!"
swarn[2]="ERROR: IP address format error!"
swarn[3]="ERROR: Dependent programs are missing. Please run as root or install sudo!"
swarn[4]="ERROR: Parameter -4 conflicts with -i or -6!"
swarn[6]="ERROR: Parameter -6 conflicts with -i or -4!"
swarn[7]="ERROR: The specified network interface or outbound IP is invalid or does not exist!"
swarn[8]="ERROR: The specified proxy parameter is invalid or not working!"
swarn[10]="ERROR: Output file already exist!"
swarn[11]="ERROR: Output file is not writable!"
swarn[40]="ERROR: IPv4 is not available!"
swarn[60]="ERROR: IPv6 is not available!"
sinfo[database]="Checking IP database "
sinfo[media]="Checking stream media "
sinfo[ai]="Checking AI provider "
sinfo[mail]="Connecting Email server "
sinfo[dnsbl]="Checking Blacklist database "
sinfo[ldatabase]=21
sinfo[lmedia]=22
sinfo[lai]=21
sinfo[lmail]=24
sinfo[ldnsbl]=28
shead[title]="IP QUALITY CHECK REPORT: "
shead[title_lite]="IP QUALITY CHECK REPORT(LITE): "
shead[ver]="Version: $script_version"
shead[time_raw]=$(date -u +"%Y-%m-%d %H:%M:%S UTC")
shead[time]="Report Time: ${shead[time_raw]}"
shead[ltitle]=25
shead[ltitle_lite]=31
shead[ptime]=$(printf '%7s' '')
sbasic[title]="1. Basic Information (${Font_I}Maxmind Database$Font_Suffix)"
sbasic[title_lite]="1. Basic Information (${Font_I}IPinfo Database$Font_Suffix)"
sbasic[asn]="ASN:                    "
sbasic[noasn]="Not Assigned"
sbasic[org]="Organization:           "
sbasic[location]="Location:               "
sbasic[map]="Map:                    "
sbasic[city]="City:                   "
sbasic[country]="Actual Region:          "
sbasic[regcountry]="Registered Region:      "
sbasic[continent]="Continent:              "
sbasic[timezone]="Time Zone:              "
sbasic[type]="IP Type:                "
sbasic[type0]=" Geo-consistent "
sbasic[type1]=" Geo-discrepant "
stype[business]=" $Back_Yellow$Font_White$Font_B Business $Font_Suffix "
stype[isp]="   $Back_Green$Font_White$Font_B ISP $Font_Suffix    "
stype[hosting]=" $Back_Red$Font_White$Font_B Hosting $Font_Suffix  "
stype[education]="$Back_Yellow$Font_White$Font_B Education $Font_Suffix "
stype[government]="$Back_Yellow$Font_White$Font_B Government $Font_Suffix"
stype[banking]=" $Back_Yellow$Font_White$Font_B Banking $Font_Suffix  "
stype[organization]="$Back_Yellow$Font_White${Font_B}Organization$Font_Suffix"
stype[military]=" $Back_Yellow$Font_White$Font_B Military $Font_Suffix "
stype[library]=" $Back_Yellow$Font_White$Font_B Library $Font_Suffix  "
stype[cdn]="   $Back_Red$Font_White$Font_B CDN $Font_Suffix    "
stype[lineisp]=" $Back_Green$Font_White$Font_B Line ISP $Font_Suffix "
stype[mobile]="$Back_Green$Font_White$Font_B Mobile ISP $Font_Suffix"
stype[spider]="$Back_Red$Font_White$Font_B Web Spider $Font_Suffix"
stype[reserved]=" $Back_Yellow$Font_White$Font_B Reserved $Font_Suffix "
stype[other]="  $Back_Yellow$Font_White$Font_B Other $Font_Suffix   "
stype[title]="2. IP Type"
stype[db]="Database:  "
stype[usetype]="Usage:     "
stype[comtype]="Company:   "
sscore[verylow]="$Font_Green${Font_B}VeryLow$Font_Suffix"
sscore[low]="$Font_Green${Font_B}Low$Font_Suffix"
sscore[medium]="$Font_Yellow${Font_B}Medium$Font_Suffix"
sscore[high]="$Font_Red${Font_B}High$Font_Suffix"
sscore[veryhigh]="$Font_Red${Font_B}VeryHigh$Font_Suffix"
sscore[elevated]="$Font_Yellow${Font_B}Elevated$Font_Suffix"
sscore[suspicious]="$Font_Yellow${Font_B}Suspicious$Font_Suffix"
sscore[risky]="$Font_Red${Font_B}Risky$Font_Suffix"
sscore[highrisk]="$Font_Red${Font_B}HighRisk$Font_Suffix"
sscore[dos]="$Font_Red${Font_B}DoS$Font_Suffix"
sscore[colon]=": "
sscore[title]="3. Risk Score"
sscore[range]="${Font_Cyan}Levels:         $Font_I$Font_White${Back_Green}VeryLow     Low $Back_Yellow     Medium     $Back_Red High   VeryHigh$Font_Suffix"
sfactor[title]="4. Risk Factors"
sfactor[factor]="DB:  "
sfactor[countrycode]="Region: "
sfactor[proxy]="Proxy:  "
sfactor[tor]="Tor:    "
sfactor[vpn]="VPN:    "
sfactor[server]="Server: "
sfactor[abuser]="Abuser: "
sfactor[robot]="Robot:  "
sfactor[yes]="$Font_Red$Font_B Yes$Font_Suffix"
sfactor[no]="$Font_Green$Font_B No $Font_Suffix"
sfactor[na]="$Font_Green$Font_B N/A$Font_Suffix"
smedia[yes]="  $Back_Green$Font_White Yes $Font_Suffix  "
smedia[no]=" $Back_Red$Font_White Block $Font_Suffix "
smedia[bad]="$Back_Red$Font_White Failed $Font_Suffix "
smedia[pending]="$Back_Yellow$Font_White Pending $Font_Suffix"
smedia[cn]=" $Back_Red$Font_White China $Font_Suffix "
smedia[noprem]="$Back_Red$Font_White NoPrem. $Font_Suffix"
smedia[org]="$Back_Yellow$Font_White NF.Only $Font_Suffix"
smedia[web]="$Back_Yellow$Font_White WebOnly $Font_Suffix"
smedia[app]="$Back_Yellow$Font_White APPOnly $Font_Suffix"
smedia[idc]="  $Back_Yellow$Font_White IDC $Font_Suffix  "
smedia[limited]="$Back_Yellow$Font_White Limited $Font_Suffix"
smedia[captcha]="$Back_Yellow$Font_White CAPTCHA $Font_Suffix"
smedia[noipv6]="$Back_Yellow$Font_White No IPv6 $Font_Suffix"
smedia[readonly]="$Back_Yellow$Font_White RdOnly $Font_Suffix "
smedia[native]="$Back_Green$Font_White Native $Font_Suffix "
smedia[dns]="$Back_Yellow$Font_White ViaDNS $Font_Suffix "
smedia[nodata]="         "
smedia[title]="5. Accessibility check for media and AI services"
smedia[meida]="Service: "
smedia[status]="Status:  "
smedia[region]="Region:  "
smedia[type]="Type:    "
smail[title]="6. Email service availability and blacklist detection"
smail[port]="Local Port 25 Outbound: "
smail[yes]="${Font_Green}Available$Font_Suffix"
smail[no]="${Font_Red}Blocked$Font_Suffix"
smail[occupied]="${Font_Yellow}Occupied$Font_Suffix"
smail[blocked]="${Font_Red}Remote Port 25 unreachable​$Font_Suffix"
smail[provider]="Conn: "
smail[dnsbl]="DNSBL database: "
smail[available]="$Font_Suffix${Font_Cyan}Active $Font_B"
smail[clean]="$Font_Suffix${Font_Green}Clean $Font_B"
smail[marked]="$Font_Suffix${Font_Yellow}Marked $Font_B"
smail[blacklisted]="$Font_Suffix${Font_Red}Blacklisted $Font_B"
stail[stoday]="IP Checks Today: "
stail[stotal]="; Total: "
;;
"cn")swarn[1]="错误：不支持的参数！"
swarn[2]="错误：IP地址格式错误！"
swarn[3]="错误：未安装依赖程序，请以root执行此脚本，或者安装sudo命令！"
swarn[4]="错误：参数-4与-i/-6冲突！"
swarn[6]="错误：参数-6与-i/-4冲突！"
swarn[7]="错误：指定的网卡或出口IP不存在！"
swarn[8]="错误：指定的代理服务器不可用！"
swarn[10]="错误：输出文件已存在！"
swarn[11]="错误：输出文件不可写！"
swarn[40]="错误：IPV4不可用！"
swarn[60]="错误：IPV6不可用！"
sinfo[database]="正在检测IP数据库 "
sinfo[media]="正在检测流媒体服务商 "
sinfo[ai]="正在检测AI服务商 "
sinfo[mail]="正在连接邮件服务商 "
sinfo[dnsbl]="正在检测黑名单数据库 "
sinfo[ldatabase]=17
sinfo[lmedia]=21
sinfo[lai]=17
sinfo[lmail]=19
sinfo[ldnsbl]=21
shead[title]="IP质量体检报告："
shead[title_lite]="IP质量体检报告(Lite)："
shead[ver]="脚本版本：$script_version"
shead[time_raw]=$(TZ="Asia/Shanghai" date +"%Y-%m-%d %H:%M:%S CST")
shead[time]="报告时间：${shead[time_raw]}"
shead[ltitle]=16
shead[ltitle_lite]=22
shead[ptime]=$(printf '%8s' '')
sbasic[title]="一、基础信息（${Font_I}Maxmind 数据库$Font_Suffix）"
sbasic[title_lite]="一、基础信息（${Font_I}IPinfo 数据库$Font_Suffix）"
sbasic[asn]="自治系统号：            "
sbasic[noasn]="未分配"
sbasic[org]="组织：                  "
sbasic[location]="坐标：                  "
sbasic[map]="地图：                  "
sbasic[city]="城市：                  "
sbasic[country]="使用地：                "
sbasic[regcountry]="注册地：                "
sbasic[continent]="洲际：                  "
sbasic[timezone]="时区：                  "
sbasic[type]="IP类型：                "
sbasic[type0]=" 原生IP "
sbasic[type1]=" 广播IP "
stype[business]="   $Back_Yellow$Font_White$Font_B 商业 $Font_Suffix   "
stype[isp]="   $Back_Green$Font_White$Font_B 家宽 $Font_Suffix   "
stype[hosting]="   $Back_Red$Font_White$Font_B 机房 $Font_Suffix   "
stype[education]="   $Back_Yellow$Font_White$Font_B 教育 $Font_Suffix   "
stype[government]="   $Back_Yellow$Font_White$Font_B 政府 $Font_Suffix   "
stype[banking]="   $Back_Yellow$Font_White$Font_B 银行 $Font_Suffix   "
stype[organization]="   $Back_Yellow$Font_White$Font_B 组织 $Font_Suffix   "
stype[military]="   $Back_Yellow$Font_White$Font_B 军队 $Font_Suffix   "
stype[library]="  $Back_Yellow$Font_White$Font_B 图书馆 $Font_Suffix  "
stype[cdn]="   $Back_Red$Font_White$Font_B CDN $Font_Suffix    "
stype[lineisp]="   $Back_Green$Font_White$Font_B 家宽 $Font_Suffix   "
stype[mobile]="   $Back_Green$Font_White$Font_B 手机 $Font_Suffix   "
stype[spider]="   $Back_Red$Font_White$Font_B 蜘蛛 $Font_Suffix   "
stype[reserved]="   $Back_Yellow$Font_White$Font_B 保留 $Font_Suffix   "
stype[other]="   $Back_Yellow$Font_White$Font_B 其他 $Font_Suffix   "
stype[title]="二、IP类型属性"
stype[db]="数据库：   "
stype[usetype]="使用类型： "
stype[comtype]="公司类型： "
sscore[verylow]="$Font_Green$Font_B极低风险$Font_Suffix"
sscore[low]="$Font_Green$Font_B低风险$Font_Suffix"
sscore[medium]="$Font_Yellow$Font_B中风险$Font_Suffix"
sscore[high]="$Font_Red$Font_B高风险$Font_Suffix"
sscore[veryhigh]="$Font_Red$Font_B极高风险$Font_Suffix"
sscore[elevated]="$Font_Yellow$Font_B较高风险$Font_Suffix"
sscore[suspicious]="$Font_Yellow$Font_B可疑IP$Font_Suffix"
sscore[risky]="$Font_Red$Font_B存在风险$Font_Suffix"
sscore[highrisk]="$Font_Red$Font_B高风险$Font_Suffix"
sscore[dos]="$Font_Red$Font_B建议封禁$Font_Suffix"
sscore[colon]="："
sscore[title]="三、风险评分"
sscore[range]="$Font_Cyan风险等级：      $Font_I$Font_White$Back_Green极低         低 $Back_Yellow      中等      $Back_Red 高         极高$Font_Suffix"
sfactor[title]="四、风险因子"
sfactor[factor]="库： "
sfactor[countrycode]="地区：  "
sfactor[proxy]="代理：  "
sfactor[tor]="Tor：   "
sfactor[vpn]="VPN：   "
sfactor[server]="服务器："
sfactor[abuser]="滥用：  "
sfactor[robot]="机器人："
sfactor[yes]="$Font_Red$Font_B 是 $Font_Suffix"
sfactor[no]="$Font_Green$Font_B 否 $Font_Suffix"
sfactor[na]="$Font_Green$Font_B 无 $Font_Suffix"
smedia[yes]=" $Back_Green$Font_White 解锁 $Font_Suffix  "
smedia[no]=" $Back_Red$Font_White 屏蔽 $Font_Suffix  "
smedia[bad]=" $Back_Red$Font_White 失败 $Font_Suffix  "
smedia[pending]="$Back_Yellow$Font_White 待支持 $Font_Suffix "
smedia[cn]=" $Back_Red$Font_White 中国 $Font_Suffix  "
smedia[noprem]="$Back_Red$Font_White 禁会员 $Font_Suffix "
smedia[org]="$Back_Yellow$Font_White 仅自制 $Font_Suffix "
smedia[web]="$Back_Yellow$Font_White 仅网页 $Font_Suffix "
smedia[app]=" $Back_Yellow$Font_White 仅APP $Font_Suffix "
smedia[idc]=" $Back_Yellow$Font_White 机房 $Font_Suffix  "
smedia[limited]="$Back_Yellow$Font_White 受约束 $Font_Suffix "
smedia[captcha]="$Back_Yellow$Font_White 需验证 $Font_Suffix "
smedia[noipv6]="$Back_Yellow$Font_White 无IPv6 $Font_Suffix "
smedia[readonly]=" $Back_Yellow$Font_White 只读 $Font_Suffix  "
smedia[native]=" $Back_Green$Font_White 原生 $Font_Suffix  "
smedia[dns]="  $Back_Yellow$Font_White DNS $Font_Suffix  "
smedia[nodata]="         "
smedia[title]="五、流媒体及AI服务解锁检测"
smedia[meida]="服务商： "
smedia[status]="状态：   "
smedia[region]="地区：   "
smedia[type]="方式：   "
smail[title]="六、邮局连通性及黑名单检测"
smail[port]="本地25端口出站："
smail[yes]="$Font_Green可用$Font_Suffix"
smail[no]="$Font_Red阻断$Font_Suffix"
smail[occupied]="$Font_Yellow占用$Font_Suffix"
smail[blocked]="$Font_Red远端25端口不可达​$Font_Suffix"
smail[provider]="通信："
smail[dnsbl]="IP地址黑名单数据库："
smail[available]="$Font_Suffix$Font_Cyan有效 $Font_B"
smail[clean]="$Font_Suffix$Font_Green正常 $Font_B"
smail[marked]="$Font_Suffix$Font_Yellow已标记 $Font_B"
smail[blacklisted]="$Font_Suffix$Font_Red黑名单 $Font_B"
stail[stoday]="今日IP检测量："
stail[stotal]="；总检测量："
;;
*)echo -ne "ERROR: Language not supported!"
esac
}
countRunTimes(){
local RunTimes=$(curl $CurlARG -s --max-time 10 "https://hits.xykt.de/ip?action=hit" 2>&1)
stail[today]=$(echo "$RunTimes"|jq '.daily')
stail[total]=$(echo "$RunTimes"|jq '.total')
}
show_progress_bar(){
show_progress_bar_ "$@" 1>&2
}
show_progress_bar_(){
local bar="\u280B\u2819\u2839\u2838\u283C\u2834\u2826\u2827\u2807\u280F"
local n=${#bar}
while sleep 0.1;do
if ! kill -0 $main_pid 2>/dev/null;then
echo -ne ""
exit
fi
echo -ne "\r$Font_Cyan$Font_B[$IP]# $1$Font_Cyan$Font_B$(printf '%*s' "$2" ''|tr ' ' '.') ${bar:ibar++*6%n:6} $(printf '%02d%%' $ibar_step) $Font_Suffix"
done
}
kill_progress_bar(){
kill "$bar_pid" 2>/dev/null&&echo -ne "\r"
}
install_dependencies(){
if ! jq --version >/dev/null 2>&1||! curl --version >/dev/null 2>&1||! bc --version >/dev/null 2>&1||! nc -h >/dev/null 2>&1||! dig -v >/dev/null 2>&1;then
echo "Detecting operating system..."
if [ "$(uname)" == "Darwin" ];then
install_packages "brew" "brew install" "no_sudo"
elif [ -f /etc/os-release ];then
. /etc/os-release
if [ $(id -u) -ne 0 ]&&! sudo -v >/dev/null 2>&1;then
ERRORcode=3
fi
case $ID in
ubuntu|debian|linuxmint)install_packages "apt" "apt-get install -y"
;;
rhel|centos|almalinux|rocky|anolis)if
[ "$(echo $VERSION_ID|cut -d '.' -f1)" -ge 8 ]
then
install_packages "dnf" "dnf install -y"
else
install_packages "yum" "yum install -y"
fi
;;
arch|manjaro)install_packages "pacman" "pacman -S --noconfirm"
;;
alpine)install_packages "apk" "apk add"
;;
fedora)install_packages "dnf" "dnf install -y"
;;
alinux)install_packages "yum" "yum install -y"
;;
suse|opensuse*)install_packages "zypper" "zypper install -y"
;;
void)install_packages "xbps" "xbps-install -Sy"
;;
*)echo "Unsupported distribution: $ID"
exit 1
esac
elif [ -n "$PREFIX" ];then
install_packages "pkg" "pkg install"
else
echo "Cannot detect distribution because /etc/os-release is missing."
exit 1
fi
fi
}
install_packages(){
local package_manager=$1
local install_command=$2
local no_sudo=$3
echo "Using package manager: $package_manager"
echo -e "Lacking necessary dependencies, $Font_I${Font_Cyan}jq curl bc netcat dnsutils iproute$Font_Suffix will be installed using $Font_I$Font_Cyan$package_manager$Font_Suffix."
if [[ $mode_yes -eq 0 ]];then
prompt=$(printf "Continue? (${Font_Green}y$Font_Suffix/${Font_Red}n$Font_Suffix): ")
read -p "$prompt" choice
case "$choice" in
y|Y|yes|Yes|YES)echo "Continue to execute script..."
;;
n|N|no|No|NO)echo "Script exited."
exit 0
;;
*)echo "Invalid input, script exited."
exit 1
esac
else
echo -e "Detected parameter $Font_Green-y$Font_Suffix. Continue installation..."
fi
if [ "$no_sudo" == "no_sudo" ]||[ $(id -u) -eq 0 ];then
local usesudo=""
else
local usesudo="sudo"
fi
case $package_manager in
apt)$usesudo apt update
$usesudo $install_command jq curl bc netcat-openbsd dnsutils iproute2
;;
dnf|yum)$usesudo $install_command epel-release
$usesudo $package_manager makecache
$usesudo $install_command jq curl bc nmap-ncat bind-utils iproute
;;
pacman)$usesudo pacman -Sy
$usesudo $install_command jq curl bc gnu-netcat bind-tools iproute2
;;
apk)$usesudo apk update
$usesudo $install_command jq curl bc netcat-openbsd grep bind-tools iproute2
;;
pkg)$usesudo $package_manager update
$usesudo $package_manager $install_command jq curl bc netcat dnsutils iproute
;;
brew)eval "$(/opt/homebrew/bin/brew shellenv)"
$install_command jq curl bc netcat bind
;;
zypper)$usesudo zypper refresh
$usesudo $install_command jq curl bc netcat bind-utils iproute2
;;
xbps)$usesudo xbps-install -Sy
$usesudo $install_command jq curl bc netcat bind-utils iproute2
esac
}
declare -A browsers=(
[Chrome]="145.0.0.0 144.0.0.0 143.0.0.0 142.0.0.0 141.0.0.0 140.0.0.0"
[Firefox]="147.0 146.0 145.0 144.0 143.0 142.0 141.0 140.0")
generate_random_user_agent(){
local browsers_keys=(${!browsers[@]})
local random_browser_index=$((RANDOM%${#browsers_keys[@]}))
local browser=${browsers_keys[random_browser_index]}
case $browser in
Chrome)local versions=(${browsers[Chrome]})
local version=${versions[RANDOM%${#versions[@]}]}
UA_Browser="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$version Safari/537.36"
;;
Firefox)local versions=(${browsers[Firefox]})
local version=${versions[RANDOM%${#versions[@]}]}
UA_Browser="Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:$version) Gecko/20100101 Firefox/$version"
esac
}
adapt_locale(){
local ifunicode=$(printf '\u2800')
[[ ${#ifunicode} -gt 3 ]]&&export LC_CTYPE=en_US.UTF-8 2>/dev/null
}
check_connectivity(){
local url="https://www.google.com/generate_204"
local timeout=2
local http_code
http_code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout "$timeout" "$url" 2>/dev/null)
if [[ $http_code == "204" ]];then
rawgithub="https://github.com/xykt/IPQuality/raw/"
return 0
else
rawgithub="https://testingcf.jsdelivr.net/gh/xykt/IPQuality@"
return 1
fi
}
is_valid_ipv4(){
local ip=$1
if [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]];then
IFS='.' read -r -a octets <<<"$ip"
for octet in "${octets[@]}";do
if ((octet<0||octet>255));then
IPV4work=0
return 1
fi
done
IPV4work=1
return 0
else
IPV4work=0
return 1
fi
}
get_ipv4(){
local response
IPV4=""
local API_NET=("ipinfo.io/ip" "myip.check.place" "ip.sb" "ping0.cc" "icanhazip.com" "api64.ipify.org" "ifconfig.co" "ident.me")
for p in "${API_NET[@]}";do
response=$(curl $CurlARG -s4 --max-time 2 "$p")
if [[ $? -eq 0 && $response =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]];then
IPV4="$response"
break
fi
done
}
hide_ipv4(){
if [[ -n $1 ]];then
IFS='.' read -r -a ip_parts <<<"$1"
IPhide="${ip_parts[0]}.${ip_parts[1]}.*.*"
else
IPhide=""
fi
}
is_valid_ipv6(){
local ip=$1
if [[ $ip =~ ^([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,7}:$ || $ip =~ ^:([0-9a-fA-F]{1,4}:){1,7}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,5}(:[0-9a-fA-F]{1,4}){1,2}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,4}(:[0-9a-fA-F]{1,4}){1,3}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,3}(:[0-9a-fA-F]{1,4}){1,4}$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,2}(:[0-9a-fA-F]{1,4}){1,5}$ || $ip =~ ^[0-9a-fA-F]{1,4}:((:[0-9a-fA-F]{1,4}){1,6})$ || $ip =~ ^:((:[0-9a-fA-F]{1,4}){1,7}|:)$ || $ip =~ ^fe80:(:[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]{1,}$ || $ip =~ ^::(ffff(:0{1,4}){0,1}:){0,1}(([0-9]{1,3}\.){3}[0-9]{1,3})$ || $ip =~ ^([0-9a-fA-F]{1,4}:){1,4}:(([0-9]{1,3}\.){3}[0-9]{1,3})$ ]];then
IPV6work=1
return 0
else
IPV6work=0
return 1
fi
}
get_ipv6(){
local response
IPV6=""
local API_NET=("myip.check.place" "ip.sb" "ping0.cc" "icanhazip.com" "api64.ipify.org" "ifconfig.co" "ident.me")
for p in "${API_NET[@]}";do
response=$(curl $CurlARG -s6k --max-time 2 "$p")
response="${response%$'\n'}"
if [[ $? -eq 0 && $response =~ ^[0-9a-fA-F:]+$ && $response == *:* ]];then
IPV6="$response"
break
fi
done
}
hide_ipv6(){
if [[ -n $1 ]];then
local expanded_ip=$(echo "$1"|sed 's/::/:0000:0000:0000:0000:0000:0000:0000:0000:/g'|cut -d ':' -f1-8)
IFS=':' read -r -a ip_parts <<<"$expanded_ip"
while [ ${#ip_parts[@]} -lt 8 ];do
ip_parts+=(0000)
done
IPhide="${ip_parts[0]:-0}:${ip_parts[1]:-0}:${ip_parts[2]:-0}:*:*:*:*:*"
IPhide=$(echo "$IPhide"|sed 's/:0\{1,\}/:/g'|sed 's/::\+/:/g')
else
IPhide=""
fi
}
calculate_display_width(){
local string="$1"
local length=0
local char
for ((i=0; i<${#string}; i++));do
char=$(echo "$string"|od -An -N1 -tx1 -j $((i))|tr -d ' ')
if [ "$(printf '%d\n' 0x$char)" -gt 127 ];then
length=$((length+2))
i=$((i+1))
else
length=$((length+1))
fi
done
echo "$length"
}
calc_padding(){
local input_text="$1"
local total_width=$2
local title_length=$(calculate_display_width "$input_text")
local left_padding=$(((total_width-title_length)/2))
if [[ $left_padding -gt 0 ]];then
PADDING=$(printf '%*s' $left_padding)
else
PADDING=""
fi
}
generate_dms(){
local lat=$1
local lon=$2
if [[ -z $lat || $lat == "null" || -z $lon || $lon == "null" ]];then
echo ""
return
fi
convert_single(){
local coord=$1
local direction=$2
local fixed_coord=$(echo "$coord"|sed 's/\.$/.0/')
local degrees=$(echo "$fixed_coord"|cut -d'.' -f1)
local fractional="0.$(echo "$fixed_coord"|cut -d'.' -f2)"
local minutes=$(echo "$fractional * 60"|bc -l|cut -d'.' -f1)
local seconds_fractional="0.$(echo "$fractional * 60"|bc -l|cut -d'.' -f2)"
local seconds=$(echo "$seconds_fractional * 60"|bc -l|awk '{printf "%.0f", $1}')
echo "$degrees°$minutes′$seconds″$direction"
}
local lat_dir='N'
if [[ $(echo "$lat < 0"|bc -l) -eq 1 ]];then
lat_dir='S'
lat=$(echo "$lat * -1"|bc -l)
fi
local lon_dir='E'
if [[ $(echo "$lon < 0"|bc -l) -eq 1 ]];then
lon_dir='W'
lon=$(echo "$lon * -1"|bc -l)
fi
local lat_dms=$(convert_single $lat $lat_dir)
local lon_dms=$(convert_single $lon $lon_dir)
echo "$lon_dms, $lat_dms"
}
generate_googlemap_url(){
local lat=$1
local lon=$2
local radius=$3
if [[ -z $lat || $lat == "null" || -z $lon || $lon == "null" || -z $radius || $radius == "null" ]];then
echo ""
return
fi
local zoom_level=15
if [[ $radius -gt 1000 ]];then
zoom_level=12
elif [[ $radius -gt 500 ]];then
zoom_level=13
elif [[ $radius -gt 250 ]];then
zoom_level=14
fi
echo "https://check.place/$lat,$lon,$zoom_level,$YY"
}
db_maxmind(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}Maxmind $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
maxmind=()
local RESPONSE=$(curl $CurlARG -Ls -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?lang=$YY")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
if [[ -z $RESPONSE ]];then
mode_lite=1
else
mode_lite=0
fi
maxmind[asn]=$(echo "$RESPONSE"|jq -r '.ASN.AutonomousSystemNumber')
maxmind[org]=$(echo "$RESPONSE"|jq -r '.ASN.AutonomousSystemOrganization')
maxmind[city]=$(echo "$RESPONSE"|jq -r '.City.Name')
maxmind[post]=$(echo "$RESPONSE"|jq -r '.City.PostalCode')
maxmind[lat]=$(echo "$RESPONSE"|jq -r '.City.Latitude')
maxmind[lon]=$(echo "$RESPONSE"|jq -r '.City.Longitude')
maxmind[rad]=$(echo "$RESPONSE"|jq -r '.City.AccuracyRadius')
maxmind[continentcode]=$(echo "$RESPONSE"|jq -r '.City.Continent.Code')
maxmind[continent]=$(echo "$RESPONSE"|jq -r '.City.Continent.Name')
maxmind[citycountrycode]=$(echo "$RESPONSE"|jq -r '.City.Country.IsoCode')
maxmind[citycountry]=$(echo "$RESPONSE"|jq -r '.City.Country.Name')
maxmind[timezone]=$(echo "$RESPONSE"|jq -r '.City.Location.TimeZone')
maxmind[subcode]=$(echo "$RESPONSE"|jq -r 'if .City.Subdivisions | length > 0 then .City.Subdivisions[0].IsoCode else "N/A" end')
maxmind[sub]=$(echo "$RESPONSE"|jq -r 'if .City.Subdivisions | length > 0 then .City.Subdivisions[0].Name else "N/A" end')
maxmind[countrycode]=$(echo "$RESPONSE"|jq -r '.Country.IsoCode')
maxmind[country]=$(echo "$RESPONSE"|jq -r '.Country.Name')
maxmind[regcountrycode]=$(echo "$RESPONSE"|jq -r '.Country.RegisteredCountry.IsoCode')
maxmind[regcountry]=$(echo "$RESPONSE"|jq -r '.Country.RegisteredCountry.Name')
if [[ $YY != "en" ]];then
local backup_response=$(curl $CurlARG -s -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?lang=en")
[[ ${maxmind[asn]} == "null" ]]&&maxmind[asn]=$(echo "$backup_response"|jq -r '.ASN.AutonomousSystemNumber')
[[ ${maxmind[org]} == "null" ]]&&maxmind[org]=$(echo "$backup_response"|jq -r '.ASN.AutonomousSystemOrganization')
[[ ${maxmind[city]} == "null" ]]&&maxmind[city]=$(echo "$backup_response"|jq -r '.City.Name')
[[ ${maxmind[post]} == "null" ]]&&maxmind[post]=$(echo "$backup_response"|jq -r '.City.PostalCode')
[[ ${maxmind[lat]} == "null" ]]&&maxmind[lat]=$(echo "$backup_response"|jq -r '.City.Latitude')
[[ ${maxmind[lon]} == "null" ]]&&maxmind[lon]=$(echo "$backup_response"|jq -r '.City.Longitude')
[[ ${maxmind[rad]} == "null" ]]&&maxmind[rad]=$(echo "$backup_response"|jq -r '.City.AccuracyRadius')
[[ ${maxmind[continentcode]} == "null" ]]&&maxmind[continentcode]=$(echo "$backup_response"|jq -r '.City.Continent.Code')
[[ ${maxmind[continent]} == "null" ]]&&maxmind[continent]=$(echo "$backup_response"|jq -r '.City.Continent.Name')
[[ ${maxmind[citycountrycode]} == "null" ]]&&maxmind[citycountrycode]=$(echo "$backup_response"|jq -r '.City.Country.IsoCode')
[[ ${maxmind[citycountry]} == "null" ]]&&maxmind[citycountry]=$(echo "$backup_response"|jq -r '.City.Country.Name')
[[ ${maxmind[timezone]} == "null" ]]&&maxmind[timezone]=$(echo "$backup_response"|jq -r '.City.Location.TimeZone')
[[ ${maxmind[subcode]} == "null" ]]&&maxmind[subcode]=$(echo "$backup_response"|jq -r 'if .City.Subdivisions | length > 0 then .City.Subdivisions[0].IsoCode else "N/A" end')
[[ ${maxmind[sub]} == "null" ]]&&maxmind[sub]=$(echo "$backup_response"|jq -r 'if .City.Subdivisions | length > 0 then .City.Subdivisions[0].Name else "N/A" end')
[[ ${maxmind[countrycode]} == "null" ]]&&maxmind[countrycode]=$(echo "$backup_response"|jq -r '.Country.IsoCode')
[[ ${maxmind[country]} == "null" ]]&&maxmind[country]=$(echo "$backup_response"|jq -r '.Country.Name')
[[ ${maxmind[regcountrycode]} == "null" ]]&&maxmind[regcountrycode]=$(echo "$backup_response"|jq -r '.Country.RegisteredCountry.IsoCode')
[[ ${maxmind[regcountry]} == "null" ]]&&maxmind[regcountry]=$(echo "$backup_response"|jq -r '.Country.RegisteredCountry.Name')
fi
if [[ ${maxmind[lat]} != "null" && ${maxmind[lon]} != "null" ]];then
maxmind[dms]=$(generate_dms "${maxmind[lat]}" "${maxmind[lon]}")
maxmind[map]=$(generate_googlemap_url "${maxmind[lat]}" "${maxmind[lon]}" "${maxmind[rad]}")
else
maxmind[dms]="null"
maxmind[map]="null"
fi
}
db_ipinfo(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}IPinfo $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-7-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ipinfo=()
if [[ $IP == *:* ]];then
local RESPONSE=$(curl -Ls -m 10 "https://ipinfo.io/widget/demo/$IP")
else
local RESPONSE=$(curl $CurlARG -Ls -m 10 "https://ipinfo.io/widget/demo/$IP")
fi
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
ipinfo[usetype]=$(echo "$RESPONSE"|jq -r '.data.asn.type')
ipinfo[comtype]=$(echo "$RESPONSE"|jq -r '.data.company.type')
shopt -s nocasematch
case ${ipinfo[usetype]} in
"business")ipinfo[susetype]="${stype[business]}"
;;
"isp")ipinfo[susetype]="${stype[isp]}"
;;
"hosting")ipinfo[susetype]="${stype[hosting]}"
;;
"education")ipinfo[susetype]="${stype[education]}"
;;
*)ipinfo[susetype]="${stype[other]}"
esac
case ${ipinfo[comtype]} in
"business")ipinfo[scomtype]="${stype[business]}"
;;
"isp")ipinfo[scomtype]="${stype[isp]}"
;;
"hosting")ipinfo[scomtype]="${stype[hosting]}"
;;
"education")ipinfo[scomtype]="${stype[education]}"
;;
*)ipinfo[scomtype]="${stype[other]}"
esac
shopt -u nocasematch
ipinfo[countrycode]=$(echo "$RESPONSE"|jq -r '.data.country')
ipinfo[proxy]=$(echo "$RESPONSE"|jq -r '.data.privacy.proxy')
ipinfo[tor]=$(echo "$RESPONSE"|jq -r '.data.privacy.tor')
ipinfo[vpn]=$(echo "$RESPONSE"|jq -r '.data.privacy.vpn')
ipinfo[server]=$(echo "$RESPONSE"|jq -r '.data.privacy.hosting')
local ISO3166=$(curl -sL -m 10 "${rawgithub}main/ref/iso3166.json")
ipinfo[asn]=$(echo "$RESPONSE"|jq -r '.data.asn.asn'|sed 's/^AS//')
ipinfo[org]=$(echo "$RESPONSE"|jq -r '.data.asn.name')
ipinfo[city]=$(echo "$RESPONSE"|jq -r '.data.city')
ipinfo[post]=$(echo "$RESPONSE"|jq -r '.data.postal')
ipinfo[timezone]=$(echo "$RESPONSE"|jq -r '.data.timezone')
local tmp_str=$(echo "$RESPONSE"|jq -r '.data.loc')
ipinfo[lat]=$(echo "$tmp_str"|cut -d',' -f1)
ipinfo[lon]=$(echo "$tmp_str"|cut -d',' -f2)
ipinfo[countrycode]=$(echo "$RESPONSE"|jq -r '.data.country')
ipinfo[country]=$(echo "$ISO3166"|jq --arg code "${ipinfo[countrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .name')
ipinfo[continent]=$(echo "$ISO3166"|jq --arg code "${ipinfo[countrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .region')
ipinfo[regcountrycode]=$(echo "$RESPONSE"|jq -r '.data.abuse.country')
ipinfo[regcountry]=$(echo "$ISO3166"|jq --arg code "${ipinfo[regcountrycode]}" -r '.[] | select(.["alpha-2"] == $code) | .name')
if [[ ${ipinfo[lat]} != "null" && ${ipinfo[lon]} != "null" ]];then
ipinfo[dms]=$(generate_dms "${ipinfo[lat]}" "${ipinfo[lon]}")
ipinfo[map]=$(generate_googlemap_url "${ipinfo[lat]}" "${ipinfo[lon]}" "1001")
else
ipinfo[dms]="null"
ipinfo[map]="null"
fi
}
db_scamalytics(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}Scamalytics $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-12-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
scamalytics=()
local RESPONSE=$(curl $CurlARG -sL -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?db=scamalytics")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
scamalytics[countrycode]=$(echo "$RESPONSE"|jq -r '.external_datasources.maxmind_geolite2.ip_country_code')
scamalytics[proxy]=$(echo "$RESPONSE"|jq -r '.external_datasources.firehol.is_proxy')
scamalytics[tor]=$(echo "$RESPONSE"|jq -r '.external_datasources.x4bnet.is_tor')
scamalytics[vpn]=$(echo "$RESPONSE"|jq -r '.scamalytics.scamalytics_proxy.is_vpn')
scamalytics[server]=$(echo "$RESPONSE"|jq -r '.scamalytics.scamalytics_proxy.is_datacenter')
scamalytics[abuser]=$(echo "$RESPONSE"|jq -r '.scamalytics.is_blacklisted_external')
scamalytics[robot1]=$(echo "$RESPONSE"|jq -r '.external_datasources.x4bnet.is_blacklisted_spambot')
scamalytics[robot2]=$(echo "$RESPONSE"|jq -r '.external_datasources.x4bnet.is_bot_operamini')
scamalytics[robot3]=$(echo "$RESPONSE"|jq -r '.external_datasources.x4bnet.is_bot_semrush')
[[ ${scamalytics[robot1]} == "true" || ${scamalytics[robot2]} == "true" || ${scamalytics[robot3]} == "true" ]]&&scamalytics[robot]="true"
[[ ${scamalytics[robot1]} == "false" && ${scamalytics[robot2]} == "false" && ${scamalytics[robot3]} == "false" ]]&&scamalytics[robot]="false"
scamalytics[score]=$(echo "$RESPONSE"|jq -r '.scamalytics.scamalytics_score')
if [[ ${scamalytics[score]} -lt 20 ]];then
scamalytics[risk]="${sscore[low]}"
elif [[ ${scamalytics[score]} -lt 60 ]];then
scamalytics[risk]="${sscore[medium]}"
elif [[ ${scamalytics[score]} -lt 90 ]];then
scamalytics[risk]="${sscore[high]}"
elif [[ ${scamalytics[score]} -ge 90 ]];then
scamalytics[risk]="${sscore[veryhigh]}"
fi
}
db_ipregistry(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}ipregistry $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-11-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ipregistry=()
local tmpgo="sb69ksjcajfs4c"
local REGISTRY_HTML
REGISTRY_HTML=$(curl $CurlARG -sL -$1 -m 10 -H "User-Agent: $UA_Browser" "https://ipregistry.co")
if [[ -n $REGISTRY_HTML ]];then
if [[ $REGISTRY_HTML =~ apiKey=\"([a-zA-Z0-9]+)\" ]];then
tmpgo="${BASH_REMATCH[1]}"
fi
fi
local RESPONSE
RESPONSE=$(curl $CurlARG -sS -$1 --compressed -m 10 \
-H "authority: api.ipregistry.co" \
-H "origin: https://ipregistry.co" \
-H "referer: https://ipregistry.co/" \
-H "User-Agent: $UA_Browser" \
"https://api.ipregistry.co/$IP?hostname=true&key=$tmpgo")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
ipregistry[usetype]=$(echo "$RESPONSE"|jq -r '.connection.type')
ipregistry[comtype]=$(echo "$RESPONSE"|jq -r '.company.type')
shopt -s nocasematch
case ${ipregistry[usetype]} in
"business")ipregistry[susetype]="${stype[business]}"
;;
"isp")ipregistry[susetype]="${stype[isp]}"
;;
"hosting")ipregistry[susetype]="${stype[hosting]}"
;;
"education")ipregistry[susetype]="${stype[education]}"
;;
"government")ipregistry[susetype]="${stype[government]}"
;;
*)ipregistry[susetype]="${stype[other]}"
esac
case ${ipregistry[comtype]} in
"business")ipregistry[scomtype]="${stype[business]}"
;;
"isp")ipregistry[scomtype]="${stype[isp]}"
;;
"hosting")ipregistry[scomtype]="${stype[hosting]}"
;;
"education")ipregistry[scomtype]="${stype[education]}"
;;
"government")ipregistry[scomtype]="${stype[government]}"
;;
*)ipregistry[scomtype]="${stype[other]}"
esac
shopt -u nocasematch
ipregistry[countrycode]=$(echo "$RESPONSE"|jq -r '.location.country.code')
ipregistry[proxy]=$(echo "$RESPONSE"|jq -r '.security.is_proxy')
ipregistry[tor1]=$(echo "$RESPONSE"|jq -r '.security.is_tor')
ipregistry[tor2]=$(echo "$RESPONSE"|jq -r '.security.is_tor_exit')
[[ ${ipregistry[tor1]} == "true" || ${ipregistry[tor2]} == "true" ]]&&ipregistry[tor]="true"
[[ ${ipregistry[tor1]} == "false" && ${ipregistry[tor2]} == "false" ]]&&ipregistry[tor]="false"
ipregistry[vpn]=$(echo "$RESPONSE"|jq -r '.security.is_vpn')
ipregistry[server]=$(echo "$RESPONSE"|jq -r '.security.is_cloud_provider')
ipregistry[abuser]=$(echo "$RESPONSE"|jq -r '.security.is_abuser')
}
db_ipapi(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}ipapi $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-6-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ipapi=()
local RESPONSE=$(curl $CurlARG -sL -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?db=ipapi")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
[[ -z $RESPONSE ]]&&return 1
ipapi[usetype]=$(echo "$RESPONSE"|jq -r '.asn.type')
ipapi[comtype]=$(echo "$RESPONSE"|jq -r '.company.type')
shopt -s nocasematch
case ${ipapi[usetype]} in
"business")ipapi[susetype]="${stype[business]}"
;;
"isp")ipapi[susetype]="${stype[isp]}"
;;
"hosting")ipapi[susetype]="${stype[hosting]}"
;;
"education")ipapi[susetype]="${stype[education]}"
;;
"government")ipapi[susetype]="${stype[government]}"
;;
"banking")ipapi[susetype]="${stype[banking]}"
;;
*)ipapi[susetype]="${stype[other]}"
esac
case ${ipapi[comtype]} in
"business")ipapi[scomtype]="${stype[business]}"
;;
"isp")ipapi[scomtype]="${stype[isp]}"
;;
"hosting")ipapi[scomtype]="${stype[hosting]}"
;;
"education")ipapi[scomtype]="${stype[education]}"
;;
"government")ipapi[scomtype]="${stype[government]}"
;;
"banking")ipapi[scomtype]="${stype[banking]}"
;;
*)ipapi[scomtype]="${stype[other]}"
esac
ipapi[scoretext]=$(echo "$RESPONSE"|jq -r '.company.abuser_score')
ipapi[scorenum]=$(echo "${ipapi[scoretext]}"|awk '{print $1}')
ipapi[risktext]=$(echo "${ipapi[scoretext]}"|awk -F'[()]' '{print $2}')
[[ -n ${ipapi[scorenum]} ]]&&ipapi[score]=$(awk "BEGIN {printf \"%.2f%%\", ${ipapi[scorenum]} * 100}")
case ${ipapi[risktext]} in
"Very Low")ipapi[risk]="${sscore[verylow]}"
;;
"Low")ipapi[risk]="${sscore[low]}"
;;
"Elevated")ipapi[risk]="${sscore[elevated]}"
;;
"High")ipapi[risk]="${sscore[high]}"
;;
"Very High")ipapi[risk]="${sscore[veryhigh]}"
esac
shopt -u nocasematch
ipapi[countrycode]=$(echo "$RESPONSE"|jq -r '.location.country_code')
ipapi[proxy]=$(echo "$RESPONSE"|jq -r '.is_proxy')
ipapi[tor]=$(echo "$RESPONSE"|jq -r '.is_tor')
ipapi[vpn]=$(echo "$RESPONSE"|jq -r '.is_vpn')
ipapi[server]=$(echo "$RESPONSE"|jq -r '.is_datacenter')
ipapi[abuser]=$(echo "$RESPONSE"|jq -r '.is_abuser')
ipapi[robot]=$(echo "$RESPONSE"|jq -r '.is_crawler')
}
db_abuseipdb(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}AbuseIPDB $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-10-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
abuseipdb=()
local RESPONSE=$(curl $CurlARG -sL -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?db=abuseipdb")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
abuseipdb[usetype]=$(echo "$RESPONSE"|jq -r '.data.usageType')
shopt -s nocasematch
case ${abuseipdb[usetype]} in
"Commercial")abuseipdb[susetype]="${stype[business]}"
;;
"Data Center/Web Hosting/Transit")abuseipdb[susetype]="${stype[hosting]}"
;;
"University/College/School")abuseipdb[susetype]="${stype[education]}"
;;
"Government")abuseipdb[susetype]="${stype[government]}"
;;
"banking")abuseipdb[susetype]="${stype[banking]}"
;;
"Organization")abuseipdb[susetype]="${stype[organization]}"
;;
"Military")abuseipdb[susetype]="${stype[military]}"
;;
"Library")abuseipdb[susetype]="${stype[library]}"
;;
"Content Delivery Network")abuseipdb[susetype]="${stype[cdn]}"
;;
"Fixed Line ISP")abuseipdb[susetype]="${stype[lineisp]}"
;;
"Mobile ISP")abuseipdb[susetype]="${stype[mobile]}"
;;
"Search Engine Spider")abuseipdb[susetype]="${stype[spider]}"
;;
"Reserved")abuseipdb[susetype]="${stype[reserved]}"
;;
*)abuseipdb[susetype]="${stype[other]}"
esac
shopt -u nocasematch
abuseipdb[score]=$(echo "$RESPONSE"|jq -r '.data.abuseConfidenceScore')
if [[ ${abuseipdb[score]} -lt 25 ]];then
abuseipdb[risk]="${sscore[low]}"
elif [[ ${abuseipdb[score]} -lt 75 ]];then
abuseipdb[risk]="${sscore[high]}"
elif [[ ${abuseipdb[score]} -ge 75 ]];then
abuseipdb[risk]="${sscore[dos]}"
fi
}
db_ip2location(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}IP2LOCATION $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-12-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ip2location=()
local RESPONSE=$(curl $CurlARG -sL -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?db=ip2location")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
ip2location[usetype]=$(echo "$RESPONSE"|jq -r '.usage_type')
ip2location[comtype]=$(echo "$RESPONSE"|jq -r '.as_info.as_usage_type')
shopt -s nocasematch
local first_use="${ip2location[usetype]%%/*}"
case $first_use in
"COM")ip2location[susetype]="${stype[business]}"
;;
"DCH")ip2location[susetype]="${stype[hosting]}"
;;
"EDU")ip2location[susetype]="${stype[education]}"
;;
"GOV")ip2location[susetype]="${stype[government]}"
;;
"ORG")ip2location[susetype]="${stype[organization]}"
;;
"MIL")ip2location[susetype]="${stype[military]}"
;;
"LIB")ip2location[susetype]="${stype[library]}"
;;
"CDN")ip2location[susetype]="${stype[cdn]}"
;;
"ISP")ip2location[susetype]="${stype[lineisp]}"
;;
"MOB")ip2location[susetype]="${stype[mobile]}"
;;
"SES")ip2location[susetype]="${stype[spider]}"
;;
"RSV")ip2location[susetype]="${stype[reserved]}"
;;
*)ip2location[susetype]="${stype[other]}"
esac
first_use="${ip2location[comtype]%%/*}"
case $first_use in
"COM")ip2location[scomtype]="${stype[business]}"
;;
"DCH")ip2location[scomtype]="${stype[hosting]}"
;;
"EDU")ip2location[scomtype]="${stype[education]}"
;;
"GOV")ip2location[scomtype]="${stype[government]}"
;;
"ORG")ip2location[scomtype]="${stype[organization]}"
;;
"MIL")ip2location[scomtype]="${stype[military]}"
;;
"LIB")ip2location[scomtype]="${stype[library]}"
;;
"CDN")ip2location[scomtype]="${stype[cdn]}"
;;
"ISP")ip2location[scomtype]="${stype[lineisp]}"
;;
"MOB")ip2location[scomtype]="${stype[mobile]}"
;;
"SES")ip2location[scomtype]="${stype[spider]}"
;;
"RSV")ip2location[scomtype]="${stype[reserved]}"
;;
*)ip2location[scomtype]="${stype[other]}"
esac
shopt -u nocasematch
ip2location[countrycode]=$(echo "$RESPONSE"|jq -r '.country_code')
ip2location[proxy0]=$(echo "$RESPONSE"|jq -r '.is_proxy')
ip2location[proxy1]=$(echo "$RESPONSE"|jq -r '.proxy.is_public_proxy')
ip2location[proxy2]=$(echo "$RESPONSE"|jq -r '.proxy.is_web_proxy')
[[ ${ip2location[proxy0]} == "true" || ${ip2location[proxy1]} == "true" || ${ip2location[proxy2]} == "true" ]]&&ip2location[proxy]="true"
[[ ${ip2location[proxy0]} == "false" && ${ip2location[proxy1]} == "false" && ${ip2location[proxy2]} == "false" ]]&&ip2location[proxy]="false"
ip2location[tor]=$(echo "$RESPONSE"|jq -r '.proxy.is_tor')
ip2location[vpn]=$(echo "$RESPONSE"|jq -r '.proxy.is_vpn')
ip2location[server]=$(echo "$RESPONSE"|jq -r '.proxy.is_data_center')
ip2location[abuser]=$(echo "$RESPONSE"|jq -r '.proxy.is_spammer')
ip2location[robot1]=$(echo "$RESPONSE"|jq -r '.proxy.is_web_crawler')
ip2location[robot2]=$(echo "$RESPONSE"|jq -r '.proxy.is_scanner')
ip2location[robot3]=$(echo "$RESPONSE"|jq -r '.proxy.is_botnet')
[[ ${ip2location[robot1]} == "true" || ${ip2location[robot2]} == "true" || ${ip2location[robot3]} == "true" ]]&&ip2location[robot]="true"
[[ ${ip2location[robot1]} == "false" && ${ip2location[robot2]} == "false" && ${ip2location[robot3]} == "false" ]]&&ip2location[robot]="false"
ip2location[score]=$(echo "$RESPONSE"|jq -r '.fraud_score')
if [[ ${ip2location[score]} -lt 33 ]];then
ip2location[risk]="${sscore[low]}"
elif [[ ${ip2location[score]} -lt 66 ]];then
ip2location[risk]="${sscore[medium]}"
elif [[ ${ip2location[score]} -ge 66 ]];then
ip2location[risk]="${sscore[high]}"
fi
}
db_dbip(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}DB-IP $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-6-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
dbip=()
local tmpcurlarg="$CurlARG"
if [[ $IP == *:* ]];then
tmpcurlarg=""
fi
local RESPONSE=$(curl $tmpcurlarg -sL -m 10 -H 'accept: */*' -H 'accept-language: en-US,en;q=0.9' -H 'content-type: text/html;charset=UTF-8' -H 'dnt: 1' -H 'user-agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36' "https://db-ip.com/api/core/")
local tmpurl=$(echo "$RESPONSE"|sed -n 's/.*data-api-key="\([^"]*\)".*/\1/p'|head -n 1)
RESPONSE=$(curl $tmpcurlarg -sL -m 10 -H 'accept: */*' -H 'accept-language: en-US,en;q=0.9' -H 'content-type: text/plain;charset=UTF-8' -H 'dnt: 1' -H 'origin: https://db-ip.com' -H 'priority: u=1, i' -H 'referer: https://db-ip.com/' -H 'sec-ch-ua: "Not=A?Brand";v="99", "Google Chrome";v="151", "Chromium";v="151"' -H 'sec-ch-ua-mobile: ?0' -H 'sec-ch-ua-platform: "Windows"' -H 'sec-fetch-dest: empty' -H 'sec-fetch-mode: cors' -H 'sec-fetch-site: same-site' -H 'user-agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36' --data-raw '[["11.49","EUR"],["139.90","EUR"],["699.90","EUR"]]' "https://api.db-ip.com/v2/$tmpurl/self?convertCurrencies")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
dbip[robot]=$(echo "$RESPONSE"|jq -r '.isCrawler')
dbip[proxy]=$(echo "$RESPONSE"|jq -r '.isProxy')
dbip[risktext]=$(echo "$RESPONSE"|jq -r '.threatLevel')
dbip[countrycode]=$(echo "$RESPONSE"|jq -r '.countryCode')
shopt -s nocasematch
case ${dbip[risktext]} in
"low")dbip[risk]="${sscore[low]}"
dbip[score]=0
;;
"medium")dbip[risk]="${sscore[medium]}"
dbip[score]=50
;;
"high")dbip[risk]="${sscore[high]}"
dbip[score]=100
esac
shopt -u nocasematch
}
db_ipwhois(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}IPWHOIS $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ipwhois=()
local RESPONSEBASE=$(curl $CurlARG -sL -$1 -m 10 "https://ipwhois.io/documentation?do=live_demo&ip=$IP&lang=en" -H "User-Agent: $UA_Browser" -H "Accept: */*" -H "Accept-Language: en-US,en;q=0.9" -H "Referer: https://ipwhois.io/" -H 'sec-ch-ua-mobile: ?0' -H 'sec-ch-ua-platform: "Windows"' -H 'sec-fetch-dest: empty' -H 'sec-fetch-mode: cors' -H 'sec-fetch-site: same-origin')
local RESPONSE=$(echo "$RESPONSEBASE"|jq -r '.html'|base64 -d|sed -E 's/<\/?span[^>]*>//g; s/<[^>]+>[^<]*<\/[^>]+>//g'|sed -E 's/^([[:space:]]*)([a-z_]+)[[:space:]]*\{/\1"\2": {/g')
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
ipwhois[countrycode]=$(echo "$RESPONSE"|jq -r '.country_code')
ipwhois[proxy]=$(echo "$RESPONSE"|jq -r '.security.proxy')
ipwhois[tor]=$(echo "$RESPONSE"|jq -r '.security.tor')
ipwhois[vpn]=$(echo "$RESPONSE"|jq -r '.security.vpn')
ipwhois[server]=$(echo "$RESPONSE"|jq -r '.security.hosting')
}
db_ipdata(){
local temp_info="$Font_Cyan$Font_B${sinfo[database]}${Font_I}ipdata $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-7-${sinfo[ldatabase]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
ipdata=()
local RESPONSE=$(curl $CurlARG -sL -$1 -m 10 "https://api-by-xycs-1-license.check.place/$IP?db=ipdata")
echo "$RESPONSE"|jq . >/dev/null 2>&1||RESPONSE=""
ipdata[countrycode]=$(echo "$RESPONSE"|jq -r '.country_code')
ipdata[proxy]=$(echo "$RESPONSE"|jq -r '.threat.is_proxy')
ipdata[tor]=$(echo "$RESPONSE"|jq -r '.threat.is_tor')
ipdata[server]=$(echo "$RESPONSE"|jq -r '.threat.is_datacenter')
ipdata[abuser1]=$(echo "$RESPONSE"|jq -r '.threat.is_threat')
ipdata[abuser2]=$(echo "$RESPONSE"|jq -r '.threat.is_known_abuser')
ipdata[abuser3]=$(echo "$RESPONSE"|jq -r '.threat.is_known_attacker')
[[ ${ipdata[abuser1]} == "true" || ${ipdata[abuser2]} == "true" || ${ipdata[abuser3]} == "true" ]]&&ipdata[abuser]="true"
[[ ${ipdata[abuser1]} == "false" && ${ipdata[abuser2]} == "false" && ${ipdata[abuser3]} == "false" ]]&&ipdata[abuser]="false"
}
function check_ip_valide(){
local IPPattern='^(\<([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\>\.){3}\<([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\>$'
IP="$1"
if [[ $IP =~ $IPPattern ]];then
return 0
else
return 1
fi
}
function calc_ip_net(){
sip="$1"
snetmask="$2"
check_ip_valide "$sip"
if [ $? -ne 0 ];then
echo ""
return 1
fi
local ipFIELD1=$(echo "$sip"|cut -d. -f1)
local ipFIELD2=$(echo "$sip"|cut -d. -f2)
local ipFIELD3=$(echo "$sip"|cut -d. -f3)
local ipFIELD4=$(echo "$sip"|cut -d. -f4)
local netmaskFIELD1=$(echo "$snetmask"|cut -d. -f1)
local netmaskFIELD2=$(echo "$snetmask"|cut -d. -f2)
local netmaskFIELD3=$(echo "$snetmask"|cut -d. -f3)
local netmaskFIELD4=$(echo "$snetmask"|cut -d. -f4)
local tmpret1=$((ipFIELD1&netmaskFIELD1))
local tmpret2=$((ipFIELD2&netmaskFIELD2))
local tmpret3=$((ipFIELD3&netmaskFIELD3))
local tmpret4=$((ipFIELD4&netmaskFIELD4))
echo "$tmpret1.$tmpret2.$tmpret3.$tmpret4"
}
function Check_DNS_IP(){
if [ "$1" != "${1#*[0-9].[0-9]}" ];then
if [ "$(calc_ip_net "$1" 255.0.0.0)" == "10.0.0.0" ];then
echo 0
elif [ "$(calc_ip_net "$1" 255.240.0.0)" == "172.16.0.0" ];then
echo 0
elif [ "$(calc_ip_net "$1" 255.255.0.0)" == "169.254.0.0" ];then
echo 0
elif [ "$(calc_ip_net "$1" 255.255.0.0)" == "192.168.0.0" ];then
echo 0
elif [ "$(calc_ip_net "$1" 255.255.255.0)" == "$(calc_ip_net "$2" 255.255.255.0)" ];then
echo 0
else
echo 1
fi
elif [ "$1" != "${1#*[0-9a-fA-F]:*}" ];then
if [ "${1:0:3}" == "fe8" ];then
echo 0
elif [ "${1:0:3}" == "FE8" ];then
echo 0
elif [ "${1:0:2}" == "fc" ];then
echo 0
elif [ "${1:0:2}" == "FC" ];then
echo 0
elif [ "${1:0:2}" == "fd" ];then
echo 0
elif [ "${1:0:2}" == "FD" ];then
echo 0
elif [ "${1:0:2}" == "ff" ];then
echo 0
elif [ "${1:0:2}" == "FF" ];then
echo 0
else
echo 1
fi
else
echo 1
fi
}
function Check_DNS_1(){
local resultdns=$(nslookup $1)
local resultinlines=(${resultdns//$'\n'/ })
for i in ${resultinlines[*]};do
if [[ $i == "Name:" ]];then
local resultdnsindex=$((resultindex+3))
break
fi
local resultindex=$((resultindex+1))
done
echo $(Check_DNS_IP ${resultinlines[$resultdnsindex]} ${resultinlines[1]})
}
function Check_DNS_2(){
local resultdnstext=$(dig $1|grep "ANSWER:")
local resultdnstext=${resultdnstext#*"ANSWER: "}
local resultdnstext=${resultdnstext%", AUTHORITY:"*}
if [ "$resultdnstext" == "0" ]||[ "$resultdnstext" == "1" ]||[ "$resultdnstext" == "2" ];then
echo 0
else
echo 1
fi
}
function Check_DNS_3(){
local resultdnstext=$(dig "test$RANDOM$RANDOM.$1"|grep "ANSWER:")
local resultdnstext=${resultdnstext#*"ANSWER: "}
local resultdnstext=${resultdnstext%", AUTHORITY:"*}
if [ "$resultdnstext" == "0" ]||[ -z "$resultdnstext" ];then
echo 1
else
echo 0
fi
}
function Get_Unlock_Type(){
while [ $# -ne 0 ];do
if [ "$1" = "0" ];then
echo "${smedia[dns]}"
return
fi
shift
done
echo "${smedia[native]}"
}
function MediaUnlockTest_TikTok(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}TikTok $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-7-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
tiktok=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.tiktok.com";then
tiktok[ustatus]="${smedia[noipv6]}"
tiktok[uregion]="${smedia[nodata]}"
tiktok[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="tiktok.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result3=$(Check_DNS_3 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result3)
local Ftmpresult=""
local rc=0
Ftmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sL -m 10 "https://www.tiktok.com/")||rc=$?
if [[ $1 == "6" && $rc -eq 6 ]];then
tiktok[ustatus]="${smedia[noipv6]}"
tiktok[uregion]="${smedia[nodata]}"
tiktok[utype]="${smedia[nodata]}"
return
fi
[[ $Ftmpresult == *"Please wait..."* ]]&&Ftmpresult=$(curl -$1 $useNIC $usePROXY --user-agent "$UA_Browser" -sL -m 10 "https://www.tiktok.com/explore")
if [[ $Ftmpresult == "curl"* ]];then
tiktok[ustatus]="${smedia[no]}"
tiktok[uregion]="${smedia[nodata]}"
tiktok[utype]="${smedia[nodata]}"
return
fi
local FRegion=$(echo $Ftmpresult|grep '"region":'|sed 's/.*"region"//'|cut -f2 -d'"')
if [ -n "$FRegion" ];then
tiktok[ustatus]="${smedia[yes]}"
local ttpadding=$((7-${#FRegion}))
local ttleft=$((ttpadding/2))
local ttright=$((ttpadding-ttleft))
tiktok[uregion]="$(printf "%*s%s%*s" "$ttleft" "" "[$FRegion]" "$ttright" "")"
tiktok[utype]="$resultunlocktype"
return
fi
local STmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sL -m 10 -H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9" -H "Accept-Encoding: gzip" -H "Accept-Language: en" "https://www.tiktok.com"|gunzip 2>/dev/null)
[[ $Ftmpresult == *"Please wait..."* ]]&&STmpresult=$(curl -$1 $useNIC $usePROXY --user-agent "$UA_Browser" -sL -m 10 -H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.9" -H "Accept-Encoding: gzip" -H "Accept-Language: en" "https://www.tiktok.com/explore"|gunzip 2>/dev/null)
local SRegion=$(echo $STmpresult|grep '"region":'|sed 's/.*"region"//'|cut -f2 -d'"')
if [ -n "$SRegion" ];then
tiktok[ustatus]="${smedia[idc]}"
local ttWidth=7
local ttpadding=$((7-${#SRegion}))
local ttleft=$((ttpadding/2))
local ttright=$((ttpadding-ttleft))
tiktok[uregion]="$(printf "%*s%s%*s" "$ttleft" "" "[$SRegion]" "$ttright" "")"
tiktok[utype]="$resultunlocktype"
return
else
tiktok[ustatus]="${smedia[bad]}"
tiktok[uregion]="${smedia[nodata]}"
tiktok[utype]="${smedia[nodata]}"
return
fi
}
function MediaUnlockTest_DisneyPlus(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Disney+ $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
disney=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "disney.api.edge.bamgrid.com";then
disney[ustatus]="${smedia[noipv6]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="disneyplus.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result3=$(Check_DNS_3 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result3)
local PreAssertion=""
local rc=0
PreAssertion=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -s --max-time 10 -X POST "https://disney.api.edge.bamgrid.com/devices" -H "authorization: Bearer ZGlzbmV5JmJyb3dzZXImMS4wLjA.Cu56AgSfBTDag5NiRA81oLHkDZfu5L3CKadnefEAY84" -H "content-type: application/json; charset=UTF-8" -d '{"deviceFamily":"browser","applicationRuntime":"chrome","deviceProfile":"windows","attributes":{}}' 2>&1)||rc=$?
if [[ $1 == "6" ]]&&[[ $rc -eq 6 || -z $PreAssertion || $PreAssertion == "curl"* ]];then
disney[ustatus]="${smedia[noipv6]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
elif [[ $PreAssertion == "curl"* ]];then
disney[ustatus]="${smedia[bad]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
if ! (echo "$PreAssertion"|jq . >/dev/null 2>&1&&echo "$TokenContent"|jq . >/dev/null 2>&1);then
disney[ustatus]="${smedia[bad]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
local assertion=$(echo $PreAssertion|jq -r '.assertion')
local PreDisneyCookie=$(echo "$Media_Cookie"|sed -n '1p')
local disneycookie=$(echo $PreDisneyCookie|sed "s/DISNEYASSERTION/$assertion/g")
local TokenContent=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -s --max-time 10 -X POST "https://disney.api.edge.bamgrid.com/token" -H "authorization: Bearer ZGlzbmV5JmJyb3dzZXImMS4wLjA.Cu56AgSfBTDag5NiRA81oLHkDZfu5L3CKadnefEAY84" -d "$disneycookie" 2>&1)
local isBanned=$(echo $TokenContent|jq -r 'select(.error_description == "forbidden-location") | .error_description')
local is403=$(echo $TokenContent|grep '403 ERROR')
if [ -n "$isBanned" ]||[ -n "$is403" ];then
disney[ustatus]="${smedia[no]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
local fakecontent=$(echo "$Media_Cookie"|sed -n '8p')
local refreshToken=$(echo $TokenContent|jq -r '.refresh_token')
local disneycontent=$(echo $fakecontent|sed "s/ILOVEDISNEY/$refreshToken/g")
local tmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -X POST -sSL --max-time 10 "https://disney.api.edge.bamgrid.com/graph/v1/device/graphql" -H "authorization: ZGlzbmV5JmJyb3dzZXImMS4wLjA.Cu56AgSfBTDag5NiRA81oLHkDZfu5L3CKadnefEAY84" -d "$disneycontent" 2>&1)
if ! (echo "$tmpresult"|jq . >/dev/null 2>&1);then
disney[ustatus]="${smedia[bad]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
local previewcheck=$(curl $CurlARG -$1 -s -o /dev/null -L --max-time 10 -w '%{url_effective}\n' "https://disneyplus.com"|grep preview)
local isUnavailable=$(echo $previewcheck|grep 'unavailable')
local region=$(echo $tmpresult|jq -r '.extensions.sdk.session.location.countryCode')
local inSupportedLocation=$(echo $tmpresult|jq -r '.extensions.sdk.session.inSupportedLocation')
if [[ $region == "JP" ]];then
disney[ustatus]="${smedia[yes]}"
disney[uregion]="  [JP]   "
disney[utype]="$resultunlocktype"
return
elif [ -n "$region" ]&&[[ $inSupportedLocation == "false" ]]&&[ -z "$isUnavailable" ];then
disney[ustatus]="${smedia[pending]}"
disney[uregion]="  [$region]   "
disney[utype]="$resultunlocktype"
return
elif [ -n "$region" ]&&[ -n "$isUnavailable" ];then
disney[ustatus]="${smedia[no]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
elif [ -n "$region" ]&&[[ $inSupportedLocation == "true" ]];then
disney[ustatus]="${smedia[yes]}"
disney[uregion]="  [$region]   "
disney[utype]="$resultunlocktype"
return
elif [ -z "$region" ];then
disney[ustatus]="${smedia[no]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
else
disney[ustatus]="${smedia[bad]}"
disney[uregion]="${smedia[nodata]}"
disney[utype]="${smedia[nodata]}"
return
fi
}
function MediaUnlockTest_Netflix(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Netflix $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
netflix=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.netflix.com";then
netflix[ustatus]="${smedia[noipv6]}"
netflix[uregion]="${smedia[nodata]}"
netflix[utype]="${smedia[nodata]}"
return
fi
local result1=$(Check_DNS_1 "www.netflix.com")
local result2=$(Check_DNS_2 "www.netflix.com")
local result3=$(Check_DNS_3 "netflix.com")
local resultunlocktype=$(Get_Unlock_Type $result1 $result2 $result3)
local result1="" result2=""
local rc1=0 rc2=0
result1=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -fsL -X GET --max-time 10 --tlsv1.3 "https://www.netflix.com/title/81280792" 2>&1)||rc1=$?
result2=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -fsL -X GET --max-time 10 --tlsv1.3 "https://www.netflix.com/title/70143836" 2>&1)||rc2=$?
if [[ $1 == "6" && ($rc1 -eq 6 || $rc2 -eq 6) ]];then
netflix[ustatus]="${smedia[noipv6]}"
netflix[uregion]="${smedia[nodata]}"
netflix[utype]="${smedia[nodata]}"
return
fi
if [ -z "$result1" ]||[ -z "$result2" ];then
netflix[ustatus]="${smedia[bad]}"
netflix[uregion]="${smedia[nodata]}"
netflix[utype]="${smedia[nodata]}"
return
fi
region=$(echo "$result1"|sed -n 's/.*"id":"\([^"]*\)".*"countryName":"[^"]*".*/\1/p'|head -n1)
[[ -n $region ]]&&region=$(echo "$result2"|sed -n 's/.*"id":"\([^"]*\)".*"countryName":"[^"]*".*/\1/p'|head -n1)
result1=$(echo $result1|grep 'Oh no!')
result2=$(echo $result2|grep 'Oh no!')
if [ -n "$result1" ]&&[ -n "$result2" ];then
netflix[ustatus]="${smedia[org]}"
netflix[uregion]="  [$region]   "
netflix[utype]="$resultunlocktype"
return
fi
if [ -z "$result1" ]||[ -z "$result2" ];then
netflix[ustatus]="${smedia[yes]}"
netflix[uregion]="  [$region]   "
netflix[utype]="$resultunlocktype"
return
fi
netflix[ustatus]="${smedia[no]}"
netflix[uregion]="${smedia[nodata]}"
netflix[utype]="${smedia[nodata]}"
}
function MediaUnlockTest_YouTube_Premium(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Youtube $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
youtube=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.youtube.com";then
youtube[ustatus]="${smedia[noipv6]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="www.youtube.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result3=$(Check_DNS_3 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result3)
local tmpresult=""
local rc=0
tmpresult=$(curl $CurlARG -$1 --max-time 10 -sSL -H "Accept-Language: en" -b "YSC=BiCUU3-5Gdk; CONSENT=YES+cb.20220301-11-p0.en+FX+700; GPS=1; VISITOR_INFO1_LIVE=4VwPMkB7W5A; PREF=tz=Asia.Shanghai; _gcl_au=1.1.1809531354.1646633279" "https://www.youtube.com/premium" 2>&1)||rc=$?
if [[ $1 == "6" && $rc -eq 6 ]];then
youtube[ustatus]="${smedia[noipv6]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="${smedia[nodata]}"
return
fi
if [[ $tmpresult == "curl"* ]];then
youtube[ustatus]="${smedia[bad]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="${smedia[nodata]}"
return
fi
local isCN=$(echo $tmpresult|grep 'www.google.cn')
if [ -n "$isCN" ];then
youtube[ustatus]="${smedia[cn]}"
youtube[uregion]="  $Font_Red[CN]$Font_Green   "
youtube[utype]="${smedia[nodata]}"
return
fi
local isNotAvailable=$(echo $tmpresult|grep 'Premium is not available in your country')
local region=$(echo $tmpresult|sed -n 's/.*"contentRegion":"\([^"]*\)".*/\1/p')
local isAvailable=$(echo $tmpresult|grep 'ad-free')
if [ -n "$isNotAvailable" ];then
youtube[ustatus]="${smedia[noprem]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="${smedia[nodata]}"
return
elif [ -n "$isAvailable" ]&&[ -n "$region" ];then
youtube[ustatus]="${smedia[yes]}"
youtube[uregion]="  [$region]   "
youtube[utype]="$resultunlocktype"
return
elif [ -z "$region" ]&&[ -n "$isAvailable" ];then
youtube[ustatus]="${smedia[yes]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="$resultunlocktype"
return
else
youtube[ustatus]="${smedia[bad]}"
youtube[uregion]="${smedia[nodata]}"
youtube[utype]="${smedia[nodata]}"
fi
}
function MediaUnlockTest_PrimeVideo_Region(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Amazon $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-7-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
amazon=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.primevideo.com";then
amazon[ustatus]="${smedia[noipv6]}"
amazon[uregion]="${smedia[nodata]}"
amazon[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="www.primevideo.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result3=$(Check_DNS_3 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result3)
local tmpresult=""
local rc=0
tmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sL --max-time 10 "https://www.primevideo.com" 2>&1)||rc=$?
if [[ $1 == "6" && ($rc -eq 6 || -z $tmpresult || $tmpresult == "curl"*) ]];then
amazon[ustatus]="${smedia[noipv6]}"
amazon[uregion]="${smedia[nodata]}"
amazon[utype]="${smedia[nodata]}"
return
fi
if [[ $tmpresult == "curl"* ]];then
amazon[ustatus]="${smedia[bad]}"
amazon[uregion]="${smedia[nodata]}"
amazon[utype]="${smedia[nodata]}"
return
fi
local result=$(echo $tmpresult|grep -o -E '"currentTerritory":\s*"[A-Z]{2}"'|head -n 1|cut -d'"' -f4)
if [ -n "$result" ];then
amazon[ustatus]="${smedia[yes]}"
amazon[uregion]="  [$result]   "
amazon[utype]="$resultunlocktype"
return
else
amazon[ustatus]="${smedia[no]}"
amazon[uregion]="${smedia[nodata]}"
amazon[utype]="${smedia[nodata]}"
return
fi
}
function MediaUnlockTest_Reddit(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Reddit $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-7-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
reddit=()
local checkunlockurl="reddit.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result2=$(Check_DNS_2 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result2)
local resp http_code html region
local resolve_opt=""
if [ "$1" = "6" ];then
local dual_ipv6
dual_ipv6=$(dig AAAA reddit.com +short|head -n 1)
[[ -z $dual_ipv6 ]]&&dual_ipv6=$(dig AAAA dualstack.reddit.map.fastly.net +short|head -n 1)
if [ -n "$dual_ipv6" ];then
resolve_opt="--resolve www.reddit.com:443:[$dual_ipv6]"
else
reddit[ustatus]="${smedia[noipv6]}"
reddit[uregion]="${smedia[nodata]}"
reddit[utype]="${smedia[nodata]}"
return
fi
fi
resp=$(curl $useNIC $usePROXY -$1 -fsL --http2 --user-agent "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36" -H 'Accept: */*' -H 'Accept-Language: zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7' -H 'Accept-Encoding: gzip, deflate, br, zstd' -H 'Referer: https://www.reddit.com/' -H 'Origin: https://www.reddit.com' -H 'Sec-CH-UA: "Google Chrome";v="136", "Chromium";v="136", "Not.A/Brand";v="99"' -H 'Sec-CH-UA-Mobile: ?0' -H 'Sec-CH-UA-Platform: "Windows"' -H 'Sec-Fetch-Dest: empty' -H 'Sec-Fetch-Mode: cors' -H 'Sec-Fetch-Site: same-origin' -H 'Priority: u=1, i' -H 'Connection: keep-alive' --compressed --max-time 10 $resolve_opt --write-out '\n%{http_code}' "https://www.reddit.com/svc/shreddit/reddit-chat")
http_code1=$(printf '%s' "$resp"|tail -n 1|tr -d '\r')
if [ "$http_code1" != "200" ];then
resp=$(curl $useNIC $usePROXY -$1 -fsL --http2 --tlsv1.3 --tls-max 1.3 --user-agent "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36" -H 'Accept: */*' -H 'Accept-Language: zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7' -H 'Accept-Encoding: gzip, deflate, br, zstd' -H 'Referer: https://www.reddit.com/' -H 'Origin: https://www.reddit.com' -H 'Sec-CH-UA: "Google Chrome";v="136", "Chromium";v="136", "Not.A/Brand";v="99"' -H 'Sec-CH-UA-Mobile: ?0' -H 'Sec-CH-UA-Platform: "Windows"' -H 'Sec-Fetch-Dest: empty' -H 'Sec-Fetch-Mode: cors' -H 'Sec-Fetch-Site: same-origin' -H 'Priority: u=1, i' -H 'Connection: keep-alive' --compressed --max-time 10 $resolve_opt --write-out '\n%{http_code}' "https://www.reddit.com/svc/shreddit/reddit-chat")
http_code2=$(printf '%s' "$resp"|tail -n 1|tr -d '\r')
fi
html=$(printf '%s' "$resp"|sed '$d')
if [[ $http_code1 == "200" || $http_code2 == "200" ]];then
region=$(grep -oE 'country="[^"]+"' <<<"$html"|sed -n 's/^country="\([^"]*\)"$/\1/p'|grep -m1 .)
fi
if [ "$http_code1" = "200" ];then
reddit[ustatus]="${smedia[yes]}"
reddit[uregion]="  [$region]   "
reddit[utype]="$resultunlocktype"
elif [ "$http_code2" = "200" ];then
reddit[ustatus]="${smedia[limited]}"
reddit[uregion]="  [$region]   "
reddit[utype]="$resultunlocktype"
elif [ "$http_code2" = "403" ];then
reddit[ustatus]="${smedia[no]}"
reddit[uregion]="${smedia[nodata]}"
reddit[utype]="${smedia[nodata]}"
else
reddit[ustatus]="${smedia[bad]}"
reddit[uregion]="${smedia[nodata]}"
reddit[utype]="${smedia[nodata]}"
fi
}
function OpenAITest(){
local temp_info="$Font_Cyan$Font_B${sinfo[ai]}${Font_I}ChatGPT $Font_Suffix"
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-8-${sinfo[lai]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
chatgpt=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "ios.chat.openai.com"&&! Check_IPv6_AAAA "api.openai.com";then
chatgpt[ustatus]="${smedia[noipv6]}"
chatgpt[uregion]="${smedia[nodata]}"
chatgpt[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="chat.openai.com"
local result1=$(Check_DNS_1 $checkunlockurl)
local result2=$(Check_DNS_2 $checkunlockurl)
local result3=$(Check_DNS_3 $checkunlockurl)
local checkunlockurl="ios.chat.openai.com"
local result4=$(Check_DNS_1 $checkunlockurl)
local result5=$(Check_DNS_2 $checkunlockurl)
local result6=$(Check_DNS_3 $checkunlockurl)
local checkunlockurl="api.openai.com"
local result7=$(Check_DNS_1 $checkunlockurl)
local result8=$(Check_DNS_3 $checkunlockurl)
local resultunlocktype=$(Get_Unlock_Type $result1 $result2 $result3 $result4 $result5 $result6 $result7 $result8)
local tmpresult1=$(curl $CurlARG -$1 -sS --max-time 10 'https://api.openai.com/compliance/cookie_requirements' -H 'authority: api.openai.com' -H 'accept: */*' -H 'accept-language: zh-CN,zh;q=0.9' -H 'authorization: Bearer null' -H 'content-type: application/json' -H 'origin: https://platform.openai.com' -H 'referer: https://platform.openai.com/' -H 'sec-ch-ua: "Microsoft Edge";v="119", "Chromium";v="119", "Not?A_Brand";v="24"' -H 'sec-ch-ua-mobile: ?0' -H 'sec-ch-ua-platform: "Windows"' -H 'sec-fetch-dest: empty' -H 'sec-fetch-mode: cors' -H 'sec-fetch-site: same-site' -H 'user-agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36 Edg/119.0.0.0' 2>&1)
local tmpresult2=$(curl $CurlARG -$1 -sS --max-time 10 'https://ios.chat.openai.com/' -H 'authority: ios.chat.openai.com' -H 'accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7' -H 'accept-language: zh-CN,zh;q=0.9' -H 'sec-ch-ua: "Microsoft Edge";v="119", "Chromium";v="119", "Not?A_Brand";v="24"' -H 'sec-ch-ua-mobile: ?0' -H 'sec-ch-ua-platform: "Windows"' -H 'sec-fetch-dest: document' -H 'sec-fetch-mode: navigate' -H 'sec-fetch-site: none' -H 'sec-fetch-user: ?1' -H 'upgrade-insecure-requests: 1' -H 'user-agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36 Edg/119.0.0.0' 2>&1)
local result1=$(echo $tmpresult1|grep unsupported_country)
local result2=$(echo $tmpresult2|grep VPN)
if [ -n "$result1" ];then
code=$(curl $CurlARG -$1 -o /dev/null -sS --max-time 10 \
'https://chatgpt.com/favicon.ico' \
-H 'accept: image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8' \
-H 'authority: chatgpt.com' \
-H 'accept: */*' \
-H 'accept-language: zh-CN,zh;q=0.9' \
-H 'authorization: Bearer null' \
-H 'content-type: application/json' \
-H 'origin: https://chatgpt.com' \
-H 'referer: https://chatgpt.com/' \
-H 'sec-ch-ua: "Microsoft Edge";v="119", "Chromium";v="119", "Not?A_Brand";v="24"' \
-H 'sec-ch-ua-mobile: ?0' \
-H 'sec-ch-ua-platform: "Windows"' \
-H 'sec-fetch-dest: empty' \
-H 'sec-fetch-mode: cors' \
-H 'sec-fetch-site: same-site' \
-H 'user-agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36 Edg/119.0.0.0' \
-w "%{http_code}" 2>&1)
[[ $code != "403" ]]&&result1=""
fi
local countryCode="$(curl $CurlARG --max-time 10 -sS https://chat.openai.com/cdn-cgi/trace 2>&1|grep "loc="|awk -F= '{print $2}')"
if [ -z "$result2" ]&&[ -z "$result1" ]&&[[ $tmpresult1 != "curl"* ]]&&[[ $tmpresult2 != "curl"* ]];then
chatgpt[ustatus]="${smedia[yes]}"
chatgpt[uregion]="  [$countryCode]   "
chatgpt[utype]="$resultunlocktype"
elif [ -n "$result2" ]&&[ -n "$result1" ];then
chatgpt[ustatus]="${smedia[no]}"
chatgpt[uregion]="${smedia[nodata]}"
chatgpt[utype]="${smedia[nodata]}"
elif [ -z "$result1" ]&&[ -n "$result2" ]&&[[ $tmpresult1 != "curl"* ]];then
chatgpt[ustatus]="${smedia[web]}"
chatgpt[uregion]="  [$countryCode]   "
chatgpt[utype]="$resultunlocktype"
elif [ -n "$result1" ]&&[ -z "$result2" ];then
chatgpt[ustatus]="${smedia[app]}"
chatgpt[uregion]="  [$countryCode]   "
chatgpt[utype]="$resultunlocktype"
elif [[ $tmpresult1 == "curl"* ]]&&[ -n "$result2" ];then
chatgpt[ustatus]="${smedia[no]}"
chatgpt[uregion]="${smedia[nodata]}"
chatgpt[utype]="${smedia[nodata]}"
elif [[ $1 -eq 6 ]]&&[ -z "$result2" ]&&[[ $tmpresult2 != "curl"* ]];then
chatgpt[ustatus]="${smedia[yes]}"
chatgpt[uregion]="  [$countryCode]   "
chatgpt[utype]="$resultunlocktype"
else
chatgpt[ustatus]="${smedia[bad]}"
chatgpt[uregion]="${smedia[nodata]}"
chatgpt[utype]="${smedia[nodata]}"
fi
}
function Format_Media_Region(){
local code="$1"
local tone="${2:-}"
if [[ -z $code || $code == "null" ]];then
printf "%s" "${smedia[nodata]}"
return
fi
((${#code}>7))&&code="${code:0:7}"
local pad=$((7-${#code}))
local left=$((pad/2))
local right=$((pad-left))
if [[ $tone == "red" ]];then
printf "%*s%s[%s]%s%*s" "$left" "" "$Font_Red" "$code" "$Font_Green" "$right" ""
else
printf "%*s[%s]%*s" "$left" "" "$code" "$right" ""
fi
}
function Check_IPv6_AAAA(){
local target_host="$1"
local aaaa_rec=""
if command -v dig >/dev/null 2>&1;then
aaaa_rec=$(dig +short +time=2 +tries=1 AAAA "$target_host" 2>/dev/null|awk '/:/ && !/\./ {print; exit}')
elif command -v getent >/dev/null 2>&1;then
aaaa_rec=$(getent ahostsv6 "$target_host" 2>/dev/null|awk '$1 ~ /:/ && $1 !~ /\./ {print $1; exit}')
fi
[[ -n $aaaa_rec ]]
}
function Check_DNS_Wildcard(){
local target_domain="$1"
local probe_host="ipq$RANDOM$RANDOM.$target_domain"
local local_ans
local_ans=$(dig +time=2 +tries=1 "$probe_host" 2>/dev/null|awk -F'ANSWER: |, AUTHORITY:' '/ANSWER:/ {print $2; exit}')
if [[ -z $local_ans || $local_ans == "0" ]];then
echo 1
return
fi
local pub_dns pub_ans
for pub_dns in "1.1.1.1" "8.8.8.8" "2606:4700:4700::1111";do
pub_ans=$(dig +time=2 +tries=1 "@$pub_dns" "$probe_host" 2>/dev/null|awk -F'ANSWER: |, AUTHORITY:' '/ANSWER:/ {print $2; exit}')
if [[ -n $pub_ans && $pub_ans != "0" ]];then
echo 1
return
fi
done
echo 0
}
function Resolve_ISO3_To_ISO2(){
local code3="${1^^}"
[[ ${#code3} -ne 3 ]]&&return
[[ $code3 == "XKX" ]]&&{
echo "XK"
return
}
local code2=""
if [[ -n $ISO3166_Data ]];then
code2=$(printf '%s' "$ISO3166_Data"|jq -r --arg c "$code3" '.[] | select(.["alpha-3"] == $c) | .["alpha-2"]' 2>/dev/null|head -n 1)
fi
if [[ -z $code2 ]];then
local -A fallback_a3=(
[USA]=US [GBR]=GB [JPN]=JP [CHN]=CN [HKG]=HK [MAC]=MO [TWN]=TW [SGP]=SG
[KOR]=KR [PRK]=KP [DEU]=DE [FRA]=FR [NLD]=NL [CAN]=CA [AUS]=AU [NZL]=NZ
[IND]=IN [RUS]=RU [BLR]=BY [UKR]=UA [ITA]=IT [ESP]=ES [CHE]=CH [AUT]=AT
[SWE]=SE [NOR]=NO [FIN]=FI [DNK]=DK [IRL]=IE [BEL]=BE [POL]=PL [PRT]=PT
[CZE]=CZ [TUR]=TR [ISR]=IL [ARE]=AE [SAU]=SA [IRN]=IR [SYR]=SY [CUB]=CU
[THA]=TH [VNM]=VN [MYS]=MY [IDN]=ID [PHL]=PH [BRA]=BR [MEX]=MX [ARG]=AR
[CHL]=CL [COL]=CO [ZAF]=ZA)
code2="${fallback_a3[$code3]:-}"
fi
[[ -n $code2 ]]&&echo "$code2"
}
function Resolve_Country_ISO2(){
local text="$1"
[[ -z $text ]]&&return
local token
token=$(printf '%s' "$text"|awk -F',' -v sq="'" '{
        s = $NF
        gsub(/’/, sq, s)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
        print s
    }')
local candidates=("$token")
if [[ $token == *" - "* ]];then
candidates+=("${token##* - }")
fi
local stripped
stripped=$(printf '%s' "$token"|sed -E 's/^[0-9-]+[[:space:]]+//; s/[[:space:]]+[0-9-]+$//')
if [[ -n $stripped && $stripped != "$token" ]];then
candidates+=("$stripped")
[[ $stripped == *" - "* ]]&&candidates+=("${stripped##* - }")
fi
local -A alias_map=(
["usa"]="US" ["united states"]="US" ["united states of america"]="US" ["u.s."]="US" ["u.s.a."]="US"
["uk"]="GB" ["united kingdom"]="GB" ["great britain"]="GB" ["england"]="GB" ["scotland"]="GB" ["wales"]="GB" ["northern ireland"]="GB"
["china"]="CN" ["mainland china"]="CN" ["prc"]="CN" ["people's republic of china"]="CN"
["hong kong"]="HK" ["hong kong sar"]="HK" ["hong kong sar china"]="HK"
["macau"]="MO" ["macao"]="MO" ["macau sar"]="MO" ["macao sar"]="MO" ["macao sar china"]="MO"
["taiwan"]="TW" ["chinese taipei"]="TW"
["south korea"]="KR" ["korea"]="KR" ["republic of korea"]="KR"
["north korea"]="KP" ["dprk"]="KP"
["russia"]="RU" ["russian federation"]="RU"
["vietnam"]="VN" ["viet nam"]="VN"
["czechia"]="CZ" ["czech republic"]="CZ"
["turkey"]="TR" ["turkiye"]="TR" ["türkiye"]="TR"
["uae"]="AE" ["united arab emirates"]="AE"
["the netherlands"]="NL" ["netherlands"]="NL" ["holland"]="NL"
["the philippines"]="PH" ["philippines"]="PH"
["the bahamas"]="BS" ["bahamas"]="BS"
["iran"]="IR" ["syria"]="SY" ["palestine"]="PS" ["palestinian territories"]="PS"
["moldova"]="MD" ["bolivia"]="BO" ["venezuela"]="VE" ["tanzania"]="TZ"
["laos"]="LA" ["brunei"]="BN" ["myanmar"]="MM" ["burma"]="MM" ["myanmar (burma)"]="MM"
["east timor"]="TL" ["timor-leste"]="TL"
["ivory coast"]="CI" ["cote d'ivoire"]="CI" ["côte d'ivoire"]="CI"
["kosovo"]="XK" ["dr congo"]="CD" ["drc"]="CD" ["congo - kinshasa"]="CD" ["congo - brazzaville"]="CG"
["macedonia"]="MK" ["north macedonia"]="MK" ["bosnia & herzegovina"]="BA"
["trinidad & tobago"]="TT" ["curacao"]="CW" ["curaçao"]="CW"
["reunion"]="RE" ["réunion"]="RE" ["aland islands"]="AX" ["åland islands"]="AX"
["vatican city"]="VA" ["u.s. virgin islands"]="VI" ["british virgin islands"]="VG"
["japan"]="JP" ["singapore"]="SG" ["germany"]="DE" ["france"]="FR" ["canada"]="CA"
["australia"]="AU" ["new zealand"]="NZ" ["india"]="IN" ["belarus"]="BY" ["ukraine"]="UA"
["italy"]="IT" ["spain"]="ES" ["switzerland"]="CH" ["austria"]="AT" ["sweden"]="SE"
["norway"]="NO" ["finland"]="FI" ["denmark"]="DK" ["ireland"]="IE" ["belgium"]="BE"
["poland"]="PL" ["portugal"]="PT" ["brazil"]="BR" ["mexico"]="MX" ["argentina"]="AR"
["thailand"]="TH" ["malaysia"]="MY" ["indonesia"]="ID" ["cuba"]="CU")
local cand lower hit=""
for cand in "${candidates[@]}";do
lower="${cand,,}"
if [[ -n ${alias_map[$lower]:-} ]];then
echo "${alias_map[$lower]}"
return
fi
if [[ ${#cand} -eq 2 && $cand =~ ^[A-Za-z]{2}$ ]];then
echo "${cand^^}"
return
fi
if [[ -n $ISO3166_Data ]];then
hit=$(printf '%s' "$ISO3166_Data"|jq -r --arg q "$lower" '
                .[] | select(
                    (.name | ascii_downcase) == $q or
                    (.name | ascii_downcase | startswith($q + ",")) or
                    (.name | ascii_downcase | startswith($q + " ("))
                ) | .["alpha-2"]
            ' 2>/dev/null|head -n 1)
if [[ -n $hit ]];then
echo "$hit"
return
fi
fi
done
}
function MediaUnlockTest_HBOMax(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}HBOMax $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-7-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
hbomax=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.max.com";then
hbomax[ustatus]="${smedia[noipv6]}"
hbomax[uregion]="${smedia[nodata]}"
hbomax[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="www.max.com"
local result1=$(Check_DNS_1 "$checkunlockurl")
local result3=$(Check_DNS_Wildcard "$checkunlockurl")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result3")
local tmpresult="" http_code="" payload="" region="" rc=0
tmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSLi --max-time 10 -w "\n%{http_code}" "https://www.max.com/" 2>/dev/null)||rc=$?
http_code=$(printf '%s\n' "$tmpresult"|tail -n 1|tr -d '\r')
payload=$(printf '%s\n' "$tmpresult"|sed '$d')
if [[ -z $http_code || $http_code == "000" ]]||[[ $1 == "6" && $rc -eq 6 ]];then
if [[ $1 == "6" ]];then
hbomax[ustatus]="${smedia[noipv6]}"
else
hbomax[ustatus]="${smedia[bad]}"
fi
hbomax[uregion]="${smedia[nodata]}"
hbomax[utype]="${smedia[nodata]}"
return
fi
if [[ $http_code == "403" || $http_code == "451" || $payload == *"geo-availability"* ]];then
hbomax[ustatus]="${smedia[no]}"
hbomax[uregion]="${smedia[nodata]}"
hbomax[utype]="${smedia[nodata]}"
return
fi
region=$(printf '%s\n' "$payload"|awk '{
        if (match($0, /countryCode=[A-Z][A-Z]/)) {
            print substr($0, RSTART + 12, 2)
            exit
        }
    }')
if [[ $http_code == "200" && -n $region ]];then
hbomax[ustatus]="${smedia[yes]}"
hbomax[uregion]="$(Format_Media_Region "$region")"
hbomax[utype]="$resultunlocktype"
else
hbomax[ustatus]="${smedia[no]}"
hbomax[uregion]="${smedia[nodata]}"
hbomax[utype]="${smedia[nodata]}"
fi
}
function MediaUnlockTest_iQiyi(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}iQiyi $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-6-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
iqiyi=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.iq.com";then
iqiyi[ustatus]="${smedia[noipv6]}"
iqiyi[uregion]="${smedia[nodata]}"
iqiyi[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="www.iq.com"
local result1=$(Check_DNS_1 "$checkunlockurl")
local result3=$(Check_DNS_Wildcard "$checkunlockurl")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result3")
local tmpheaders="" region="" rc=0
tmpheaders=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL -D - -o /dev/null --max-time 8 "https://www.iq.com/" 2>/dev/null)||rc=$?
region=$(printf '%s\n' "$tmpheaders"|awk '{
        if (match($0, /mod=[A-Za-z]+/)) {
            val = toupper(substr($0, RSTART + 4, RLENGTH - 4))
            if (val == "NTW") val = "TW"
            print val
            exit
        }
    }')
if [[ -n $region ]];then
iqiyi[ustatus]="${smedia[yes]}"
iqiyi[uregion]="$(Format_Media_Region "$region")"
iqiyi[utype]="$resultunlocktype"
else
if [[ $1 == "6" ]];then
iqiyi[ustatus]="${smedia[noipv6]}"
else
iqiyi[ustatus]="${smedia[bad]}"
fi
iqiyi[uregion]="${smedia[nodata]}"
iqiyi[utype]="${smedia[nodata]}"
fi
}
function ClaudeTest(){
local temp_info="$Font_Cyan$Font_B${sinfo[ai]}${Font_I}Claude $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-7-${sinfo[lai]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
claude=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "api.anthropic.com"&&! Check_IPv6_AAAA "claude.ai";then
claude[ustatus]="${smedia[noipv6]}"
claude[uregion]="${smedia[nodata]}"
claude[utype]="${smedia[nodata]}"
return
fi
local result1=$(Check_DNS_1 "claude.ai")
local result2=$(Check_DNS_Wildcard "claude.ai")
local result3=$(Check_DNS_1 "api.anthropic.com")
local result4=$(Check_DNS_Wildcard "api.anthropic.com")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result2" "$result3" "$result4")
local tmpresult="" http_code="" body="" final_url="" countryCode=""
tmpresult=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sS --max-time 8 -w "\n%{http_code}" "https://api.anthropic.com/v1/messages" 2>/dev/null||true)
http_code=$(printf '%s\n' "$tmpresult"|tail -n 1|tr -d '\r')
body=$(printf '%s\n' "$tmpresult"|sed '$d')
final_url=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL -o /dev/null --max-time 8 -w '%{url_effective}' "https://claude.ai/" 2>/dev/null||true)
countryCode=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sS --max-time 6 "https://claude.ai/cdn-cgi/trace" 2>/dev/null|awk -F= '/^loc=/ {gsub(/\r/, "", $2); print $2; exit}')
if [[ (-z $http_code || $http_code == "000") && -z $countryCode ]];then
claude[ustatus]="${smedia[bad]}"
claude[uregion]="${smedia[nodata]}"
claude[utype]="${smedia[nodata]}"
return
fi
if [[ $countryCode == "CN" ]];then
claude[ustatus]="${smedia[cn]}"
claude[uregion]="$(Format_Media_Region "CN" "red")"
claude[utype]="${smedia[nodata]}"
return
fi
if [[ $final_url == *"app-unavailable-in-region"* ]]||[[ $http_code == "403" && $body == *"forbidden"* ]]||[[ $countryCode =~ ^(HK|MO|RU|BY|IR|KP|SY|CU)$ ]];then
claude[ustatus]="${smedia[no]}"
claude[uregion]="$(Format_Media_Region "$countryCode" "red")"
claude[utype]="${smedia[nodata]}"
return
fi
case "$http_code" in
400|401|405)claude[ustatus]="${smedia[yes]}"
claude[uregion]="$(Format_Media_Region "$countryCode")"
claude[utype]="$resultunlocktype"
;;
403)claude[ustatus]="${smedia[no]}"
claude[uregion]="$(Format_Media_Region "$countryCode" "red")"
claude[utype]="${smedia[nodata]}"
;;
*)claude[ustatus]="${smedia[bad]}"
claude[uregion]="${smedia[nodata]}"
claude[utype]="${smedia[nodata]}"
esac
}
function GeminiTest(){
local temp_info="$Font_Cyan$Font_B${sinfo[ai]}${Font_I}Gemini $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-7-${sinfo[lai]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
gemini=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "gemini.google.com";then
gemini[ustatus]="${smedia[noipv6]}"
gemini[uregion]="${smedia[nodata]}"
gemini[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="gemini.google.com"
local result1=$(Check_DNS_1 "$checkunlockurl")
local result3=$(Check_DNS_Wildcard "$checkunlockurl")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result3")
local gcookie="CONSENT=YES+cb.20220301-11-p0.en+FX+700"
local rpc_resp="" page_resp="" page_body="" http_code="" final_url=""
local geo_text="" iso3_code="" countryCode=""
rpc_resp=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sS --max-time 10 \
-H "Accept-Language: en-US,en;q=0.9" -b "$gcookie" \
--data-urlencode 'f.req=[[["K4WWud","[[0],[\"en-US\"]]",null,"generic"]]]' \
"https://gemini.google.com/_/BardChatUi/data/batchexecute?rpcids=K4WWud&hl=en" 2>/dev/null||true)
page_resp=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL --max-time 10 \
-H "Accept-Language: en-US,en;q=0.9" -b "$gcookie" \
-w "\n%{http_code}\n%{url_effective}" \
"https://gemini.google.com/app?hl=en" 2>/dev/null||true)
if [[ -n $rpc_resp ]];then
local rpc_line
rpc_line=$(printf '%s\n' "$rpc_resp"|grep -m 1 '"K4WWud"'||true)
if [[ -n $rpc_line ]];then
geo_text=$(printf '%s' "$rpc_line"|jq -r '.[] | select(.[0]=="wrb.fr" and .[1]=="K4WWud") | .[2] | fromjson | .[0][0] // empty' 2>/dev/null|head -n 1||true)
[[ -z $geo_text ]]&&geo_text=$(printf '%s\n' "$rpc_line"|sed -n 's/.*\[\[\\"\([^\\"]*\)\\",\\"SWML_DESCRIPTION.*/\1/p'|head -n 1||true)
fi
fi
if [[ -n $page_resp ]];then
final_url=$(printf '%s\n' "$page_resp"|tail -n 1|tr -d '\r')
http_code=$(printf '%s\n' "$page_resp"|tail -n 2|head -n 1|tr -d '\r')
page_body=$(printf '%s\n' "$page_resp"|sed '$d'|sed '$d')
iso3_code=$(printf '%s\n' "$page_body"|awk '{
            if (match($0, /,2,1,200,"[A-Z][A-Z][A-Z]"/)) {
                print substr($0, RSTART + 10, 3)
                exit
            }
        }')
fi
[[ -n $geo_text ]]&&countryCode=$(Resolve_Country_ISO2 "$geo_text")
[[ -z $countryCode && -n $iso3_code ]]&&countryCode=$(Resolve_ISO3_To_ISO2 "$iso3_code")
if [[ -z $geo_text && -z $countryCode ]];then
local search_html search_loc
search_html=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL --max-time 6 \
-H "Accept-Language: en-US,en;q=0.9" -b "$gcookie" \
"https://www.google.com/?hl=en" 2>/dev/null||true)
search_loc=$(printf '%s\n' "$search_html"|sed -n 's/.*class="[^"]*O3yKUb[^"]*"[^>]*>[[:space:]]*\([^<]*\)[[:space:]]*<.*/\1/p'|head -n 1||true)
if [[ -n $search_loc ]];then
geo_text="$search_loc"
countryCode=$(Resolve_Country_ISO2 "$geo_text")
fi
fi
geo_text=$(printf '%s' "$geo_text"|tr -d '\r\n'|sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
if [[ -z $geo_text && -z $countryCode && (-z $http_code || $http_code == "000") ]];then
gemini[ustatus]="${smedia[bad]}"
gemini[uregion]="${smedia[nodata]}"
gemini[utype]="${smedia[nodata]}"
return
fi
if [[ $countryCode == "CN" || $final_url == *"google.cn"* ]];then
gemini[ustatus]="${smedia[cn]}"
gemini[uregion]="$(Format_Media_Region "CN" "red")"
gemini[utype]="${smedia[nodata]}"
elif [[ $final_url == *"google.com/sorry"* || $rpc_resp == *"google.com/sorry"* || $http_code == "429" ]];then
gemini[ustatus]="${smedia[captcha]}"
gemini[uregion]="$(Format_Media_Region "$countryCode")"
gemini[utype]="${smedia[nodata]}"
elif [[ $final_url =~ (/faq|unavailable|support\.google\.com) || $http_code =~ ^(403|451)$ || $countryCode =~ ^(HK|MO|RU|BY|IR|KP|SY|CU)$ ]];then
gemini[ustatus]="${smedia[no]}"
gemini[uregion]="$(Format_Media_Region "$countryCode" "red")"
gemini[utype]="${smedia[nodata]}"
elif [[ -n $geo_text || -n $countryCode || $http_code == "200" ]];then
gemini[ustatus]="${smedia[yes]}"
gemini[uregion]="$(Format_Media_Region "$countryCode")"
gemini[utype]="$resultunlocktype"
else
gemini[ustatus]="${smedia[bad]}"
gemini[uregion]="${smedia[nodata]}"
gemini[utype]="${smedia[nodata]}"
fi
}
function MetaAITest(){
local temp_info="$Font_Cyan$Font_B${sinfo[ai]}${Font_I}MetaAI $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-7-${sinfo[lai]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
metaai=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "www.meta.ai";then
metaai[ustatus]="${smedia[noipv6]}"
metaai[uregion]="${smedia[nodata]}"
metaai[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="www.meta.ai"
local result1=$(Check_DNS_1 "$checkunlockurl")
local result3=$(Check_DNS_Wildcard "$checkunlockurl")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result3")
local tmpresult="" http_code="" page_body="" ig_html="" countryCode="" allowed_flag=""
tmpresult=$(curl $CurlARG -$1 -sSL --max-time 10 -A "Twitterbot/1.0" \
-H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" \
-H "Accept-Language: en-US,en;q=0.9" \
-w "\n%{http_code}" "https://www.meta.ai/" 2>/dev/null||true)
ig_html=$(curl $CurlARG -$1 -sSL --max-time 10 \
-A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36" \
-H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" \
-H "Accept-Language: en-US,en;q=0.9" \
-H 'Sec-CH-UA: "Google Chrome";v="136", "Chromium";v="136", "Not.A/Brand";v="99"' \
-H "Sec-CH-UA-Mobile: ?0" -H 'Sec-CH-UA-Platform: "Windows"' \
-H "Sec-Fetch-Dest: document" -H "Sec-Fetch-Mode: navigate" -H "Sec-Fetch-Site: none" \
"https://www.instagram.com/" 2>/dev/null||true)
if [[ -n $ig_html ]];then
countryCode=$(printf '%s\n' "$ig_html"|awk '{
            if (match($0, /"PolarisSiteData",\[\],[{]"country_code":"[A-Z][A-Z]"/)) {
                print substr($0, RSTART + RLENGTH - 3, 2)
                exit
            }
        }')
if [[ -z $countryCode ]];then
countryCode=$(printf '%s\n' "$ig_html"|awk '{
                if (match($0, /"country_code":"[A-Z][A-Z]"/)) {
                    print substr($0, RSTART + RLENGTH - 3, 2)
                    exit
                }
            }')
fi
fi
if [[ -n $tmpresult ]];then
http_code=$(printf '%s\n' "$tmpresult"|tail -n 1|tr -d '\r')
page_body=$(printf '%s\n' "$tmpresult"|sed '$d')
fi
if [[ -n $page_body ]];then
allowed_flag=$(printf '%s\n' "$page_body"|awk '{
            if (match($0, /\\?"isAllowed\\?":(true|false)/)) {
                seg = substr($0, RSTART, RLENGTH)
                sub(/.*:/, "", seg)
                print seg
                exit
            }
        }')
if [[ -z $countryCode ]];then
local tos_cc
tos_cc=$(printf '%s\n' "$page_body"|awk '{
                if (match($0, /\\"isAllowed\\":[^,]*,\\"blockReason\\":[^,]*,\\"tosRegion\\":\\"[A-Z][A-Z]\\"/)) {
                    print substr($0, RSTART + RLENGTH - 4, 2)
                    exit
                }
            }')
[[ $tos_cc == "UK" ]]&&tos_cc="GB"
[[ -n $tos_cc && $tos_cc != "EU" ]]&&countryCode="$tos_cc"
fi
fi
if [[ $countryCode == "CN" ]];then
metaai[ustatus]="${smedia[cn]}"
metaai[uregion]="$(Format_Media_Region "CN" "red")"
metaai[utype]="${smedia[nodata]}"
return
fi
if [[ -z $http_code || $http_code == "000" ]];then
metaai[ustatus]="${smedia[bad]}"
metaai[uregion]="$(Format_Media_Region "$countryCode")"
metaai[utype]="${smedia[nodata]}"
return
fi
if [[ $countryCode =~ ^(HK|MO|RU|BY|IR|KP|SY|CU)$ ]]||[[ $allowed_flag == "false" || $page_body == *"AbraGeoBlockedErrorRoot"* || ${page_body,,} == *"not yet available in your country"* ]];then
metaai[ustatus]="${smedia[no]}"
metaai[uregion]="$(Format_Media_Region "$countryCode" "red")"
metaai[utype]="${smedia[nodata]}"
elif [[ $allowed_flag == "true" ]]||[[ $http_code == "200" && ($page_body == *"KadabraRootContainer"* || $page_body == *"AbraRoot"*) ]];then
metaai[ustatus]="${smedia[yes]}"
metaai[uregion]="$(Format_Media_Region "$countryCode")"
metaai[utype]="$resultunlocktype"
elif [[ $http_code == "403" || $http_code == "451" ]];then
metaai[ustatus]="${smedia[no]}"
metaai[uregion]="$(Format_Media_Region "$countryCode" "red")"
metaai[utype]="${smedia[nodata]}"
elif [[ $http_code == "429" ]];then
metaai[ustatus]="${smedia[limited]}"
metaai[uregion]="$(Format_Media_Region "$countryCode")"
metaai[utype]="${smedia[nodata]}"
else
metaai[ustatus]="${smedia[bad]}"
metaai[uregion]="${smedia[nodata]}"
metaai[utype]="${smedia[nodata]}"
fi
}
function GrokTest(){
local temp_info="$Font_Cyan$Font_B${sinfo[ai]}${Font_I}Grok $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-5-${sinfo[lai]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
grok=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "api.x.ai";then
grok[ustatus]="${smedia[noipv6]}"
grok[uregion]="${smedia[nodata]}"
grok[utype]="${smedia[nodata]}"
return
fi
local result1=$(Check_DNS_1 "grok.com")
local result2=$(Check_DNS_Wildcard "grok.com")
local result3=$(Check_DNS_1 "api.x.ai")
local result4=$(Check_DNS_Wildcard "api.x.ai")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result2" "$result3" "$result4")
local http_code="" countryCode=""
http_code=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sS -o /dev/null --max-time 8 -w '%{http_code}' "https://api.x.ai/v1/models" 2>/dev/null||true)
countryCode=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sS --max-time 6 "https://grok.com/cdn-cgi/trace" 2>/dev/null|awk -F= '/^loc=/ {gsub(/\r/, "", $2); print $2; exit}')
if [[ -z $http_code || $http_code == "000" ]];then
grok[ustatus]="${smedia[bad]}"
grok[uregion]="${smedia[nodata]}"
grok[utype]="${smedia[nodata]}"
return
fi
if [[ $countryCode == "CN" ]];then
grok[ustatus]="${smedia[cn]}"
grok[uregion]="$(Format_Media_Region "CN" "red")"
grok[utype]="${smedia[nodata]}"
return
fi
if [[ $countryCode =~ ^(RU|BY|IR|KP|SY|CU)$ ]]||[[ $http_code == "403" ]];then
grok[ustatus]="${smedia[no]}"
grok[uregion]="$(Format_Media_Region "$countryCode" "red")"
grok[utype]="${smedia[nodata]}"
return
fi
case "$http_code" in
200|400|401)grok[ustatus]="${smedia[yes]}"
grok[uregion]="$(Format_Media_Region "$countryCode")"
grok[utype]="$resultunlocktype"
;;
*)grok[ustatus]="${smedia[limited]}"
grok[uregion]="$(Format_Media_Region "$countryCode")"
grok[utype]="$resultunlocktype"
esac
}
function WebTest_Wikipedia(){
local temp_info="$Font_Cyan$Font_B${sinfo[media]}${Font_I}Wikipedia $Font_Suffix"
((ibar_step+=1))
show_progress_bar "$temp_info" $((40-10-${sinfo[lmedia]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
wikipedia=()
if [[ $1 == "6" ]]&&! Check_IPv6_AAAA "zh.wikipedia.org";then
wikipedia[ustatus]="${smedia[noipv6]}"
wikipedia[uregion]="${smedia[nodata]}"
wikipedia[utype]="${smedia[nodata]}"
return
fi
local checkunlockurl="zh.wikipedia.org"
local result1=$(Check_DNS_1 "$checkunlockurl")
local result3=$(Check_DNS_Wildcard "$checkunlockurl")
local resultunlocktype=$(Get_Unlock_Type "$result1" "$result3")
local hdr_file=""
hdr_file=$(mktemp 2>/dev/null||true)
local resp="" edit_code="" tmpresult="" reg="" rc=0
if [[ -n $hdr_file ]];then
resp=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL --max-time 10 -D "$hdr_file" -w "\n%{http_code}" 'https://zh.wikipedia.org/w/index.php?title=Wikipedia%3A%E6%B2%99%E7%9B%92&action=edit' 2>/dev/null)||rc=$?
reg=$(grep -i '^set-cookie:' "$hdr_file" 2>/dev/null|grep -ioE 'GeoIP=[A-Za-z]{2}([:;]|$)'|head -n 1|cut -d= -f2|cut -c1-2|tr '[:lower:]' '[:upper:]'||true)
rm -f "$hdr_file"
else
resp=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL --max-time 10 -w "\n%{http_code}" 'https://zh.wikipedia.org/w/index.php?title=Wikipedia%3A%E6%B2%99%E7%9B%92&action=edit' 2>/dev/null)||rc=$?
fi
[[ $reg == "XX" ]]&&reg=""
if [[ $1 == "6" && $rc -eq 6 ]];then
wikipedia[ustatus]="${smedia[noipv6]}"
wikipedia[uregion]="${smedia[nodata]}"
wikipedia[utype]="${smedia[nodata]}"
return
fi
edit_code=$(printf '%s\n' "$resp"|tail -n 1|tr -d '\r')
tmpresult=$(printf '%s\n' "$resp"|sed '$d')
if [[ -z $edit_code || $edit_code == "000" ]];then
wikipedia[ustatus]="${smedia[bad]}"
wikipedia[uregion]="$(Format_Media_Region "$reg")"
wikipedia[utype]="${smedia[nodata]}"
return
fi
local is_banned=""
[[ -n $tmpresult ]]&&is_banned=$(printf '%s\n' "$tmpresult"|grep -i 'Banned'||true)
if [[ $edit_code == "403" || ($edit_code == "200" && -n $is_banned) ]];then
local home_hdr_file="" home_code=""
home_hdr_file=$(mktemp 2>/dev/null||true)
if [[ -n $home_hdr_file ]];then
home_code=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL -o /dev/null --max-time 10 -D "$home_hdr_file" -w '%{http_code}' 'https://zh.wikipedia.org/' 2>/dev/null||true)
if [[ -z $reg ]];then
reg=$(grep -i '^set-cookie:' "$home_hdr_file" 2>/dev/null|grep -ioE 'GeoIP=[A-Za-z]{2}([:;]|$)'|head -n 1|cut -d= -f2|cut -c1-2|tr '[:lower:]' '[:upper:]'||true)
[[ $reg == "XX" ]]&&reg=""
fi
rm -f "$home_hdr_file"
else
home_code=$(curl $CurlARG -$1 --user-agent "$UA_Browser" -sSL -o /dev/null --max-time 10 -w '%{http_code}' 'https://zh.wikipedia.org/' 2>/dev/null||true)
fi
if [[ $home_code == "403" ]];then
wikipedia[ustatus]="${smedia[no]}"
wikipedia[uregion]="$(Format_Media_Region "$reg" "red")"
wikipedia[utype]="${smedia[nodata]}"
elif [[ $home_code == "200" ]];then
wikipedia[ustatus]="${smedia[readonly]}"
wikipedia[uregion]="$(Format_Media_Region "$reg")"
wikipedia[utype]="$resultunlocktype"
else
wikipedia[ustatus]="${smedia[bad]}"
wikipedia[uregion]="${smedia[nodata]}"
wikipedia[utype]="${smedia[nodata]}"
fi
elif [[ $edit_code == "200" && -n $tmpresult ]];then
wikipedia[ustatus]="${smedia[yes]}"
wikipedia[uregion]="$(Format_Media_Region "$reg")"
wikipedia[utype]="$resultunlocktype"
else
wikipedia[ustatus]="${smedia[bad]}"
wikipedia[uregion]="${smedia[nodata]}"
wikipedia[utype]="${smedia[nodata]}"
fi
}
get_sorted_mx_records(){
local domain=$1
dig +short MX $domain|sort -n|head -1|awk '{print $2}'
}
check_email_service(){
local service=$1
local port=25
local expected_response="220"
local domain=""
local host=""
local response=""
local success="false"
case $service in
"Gmail")domain="gmail.com";;
"Outlook")domain="outlook.com";;
"Yahoo")domain="yahoo.com";;
"Apple")domain="me.com";;
"MailRU")domain="mail.ru";;
"AOL")domain="aol.com";;
"GMX")domain="gmx.com";;
"MailCOM")domain="mail.com";;
"163")domain="163.com";;
"Sohu")domain="sohu.com";;
"Sina")domain="sina.com";;
"QQ")domain="qq.com";;
*)return
esac
if [[ -z $host ]];then
local mx_hosts=($(get_sorted_mx_records $domain))
for host in "${mx_hosts[@]}";do
response=$(timeout 5 bash -c "echo -e 'QUIT\r\n' | nc -s $IP -w4 $host $port 2>&1")
smail_response[$service]=$response
if [[ $response == *"$expected_response"* ]];then
success="true"
smail[$service]="$Font_Black+$Font_Suffix$Back_Green$Font_White$Font_B$service$Font_Suffix"
smailstatus[$service]="true"
smail[remote]=1
break
fi
done
else
response=$(timeout 5 bash -c "echo -e 'QUIT\r\n' | nc -s $IP -w4 $host $port 2>&1")
if [[ $response == *"$expected_response"* ]];then
success="true"
smail[$service]="$Font_Black+$Font_Suffix$Back_Green$Font_White$Font_B$service$Font_Suffix"
smailstatus[$service]="true"
smail[remote]=1
fi
fi
if [[ $success == "false" ]];then
smail[$service]="$Font_Black-$Font_Suffix$Back_Red$Font_White$Font_B$service$Font_Suffix"
smailstatus[$service]="false"
fi
}
check_mail(){
ss -tano|grep -q ":25\b"&&smail[local]=2||smail[local]=0
if [[ smail[local] -ne 2 && -z $usePROXY ]];then
local response=$(timeout 10 bash -c "echo -e 'QUIT\r\n' | nc -s $IP -p25 -w9 smtp.mailgun.org 25 2>&1")
[[ $response == *"220"* ]]&&smail[local]=1
fi
[[ -n $usePROXY ]]&&smail[local]=0
smail[remote]=0
services=("Gmail" "Outlook" "Yahoo" "Apple" "QQ" "MailRU" "AOL" "GMX" "MailCOM" "163" "Sohu" "Sina")
for service in "${services[@]}";do
local temp_info="$Font_Cyan$Font_B${sinfo[mail]}$Font_I$service$Font_Suffix "
((ibar_step+=3))
show_progress_bar "$temp_info" $((40-1-${#service}-${sinfo[lmail]}))&
bar_pid="$!"&&disown "$bar_pid"
check_email_service $service
kill_progress_bar
done
}
check_dnsbl_parallel(){
ip_to_check=$1
parallel_jobs=$2
smail[t]=0
smail[c]=0
smail[m]=0
smail[b]=0
reversed_ip=$(echo "$ip_to_check"|awk -F. '{print $4"."$3"."$2"."$1}')
local total=0
local clean=0
local blacklisted=0
local other=0
curl $CurlARG -sL "${rawgithub}main/ref/dnsbl.list"|sort -u|xargs -P "$parallel_jobs" -I {} bash -c "result=\$(dig +short \"$reversed_ip.{}\" A); if [[ -z \"\$result\" ]]; then echo 'Clean'; elif [[ \"\$result\" =~ ^127\.255\.255\. ]]; then echo 'Clean'; elif [[ \"\$result\" == '127.0.0.2' ]]; then echo 'Blacklisted'; else echo 'Other'; fi"|{
while IFS= read -r line;do
((total++))
case "$line" in
"Clean")((clean++));;
"Blacklisted")((blacklisted++));;
*)((other++))
esac
done
smail[t]="$total"
smail[c]="$clean"
smail[m]="$other"
smail[b]="$blacklisted"
echo "${smail[t]} ${smail[c]} ${smail[m]} ${smail[b]}"
}
}
check_dnsbl(){
local temp_info="$Font_Cyan$Font_B${sinfo[dnsbl]} $Font_Suffix"
((ibar_step=95))
show_progress_bar "$temp_info" $((40-1-${sinfo[ldnsbl]}))&
bar_pid="$!"&&disown "$bar_pid"
trap "kill_progress_bar" RETURN
local num_array=($(check_dnsbl_parallel "$IP" 50))
smail[t]=${num_array[0]:-0}
smail[c]=${num_array[1]:-0}
smail[m]=${num_array[2]:-0}
smail[b]=${num_array[3]:-0}
smail[sdnsbl]="$Font_Cyan${smail[dnsbl]}  ${smail[available]}${smail[t]}   ${smail[clean]}${smail[c]}   ${smail[marked]}${smail[m]}   ${smail[blacklisted]}${smail[b]}$Font_Suffix"
}
show_head(){
echo -ne "\r$(printf '%72s'|tr ' ' '#')\n"
if [[ $mode_lite -eq 0 ]];then
if [ $fullIP -eq 1 ];then
calc_padding "$(printf '%*s' "${shead[ltitle]}" '')$IP" 72
echo -ne "\r$PADDING$Font_B${shead[title]}$Font_Cyan$IP$Font_Suffix\n"
else
calc_padding "$(printf '%*s' "${shead[ltitle]}" '')$IPhide" 72
echo -ne "\r$PADDING$Font_B${shead[title]}$Font_Cyan$IPhide$Font_Suffix\n"
fi
else
if [ $fullIP -eq 1 ];then
calc_padding "$(printf '%*s' "${shead[ltitle_lite]}" '')$IP" 72
echo -ne "\r$PADDING$Font_B${shead[title_lite]}$Font_Cyan$IP$Font_Suffix\n"
else
calc_padding "$(printf '%*s' "${shead[ltitle_lite]}" '')$IPhide" 72
echo -ne "\r$PADDING$Font_B${shead[title_lite]}$Font_Cyan$IPhide$Font_Suffix\n"
fi
fi
echo -ne "\r${shead[ptime]}${shead[time]}  ${shead[ver]}\n"
echo -ne "\r$(printf '%72s'|tr ' ' '#')\n"
}
show_basic(){
echo -ne "\r${sbasic[title]}\n"
if [[ -n ${maxmind[asn]} && ${maxmind[asn]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[asn]}${Font_Green}AS${maxmind[asn]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${sbasic[org]}$Font_Green${maxmind[org]}$Font_Suffix\n"
else
echo -ne "\r$Font_Cyan${sbasic[asn]}${sbasic[noasn]}$Font_Suffix\n"
fi
if [[ ${maxmind[dms]} != "null" && ${maxmind[map]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[location]}$Font_Green${maxmind[dms]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${sbasic[map]}$Font_U$Font_Green${maxmind[map]}$Font_Suffix\n"
fi
local city_info=""
if [[ -n ${maxmind[sub]} && ${maxmind[sub]} != "null" ]];then
city_info+="${maxmind[sub]}"
fi
if [[ -n ${maxmind[city]} && ${maxmind[city]} != "null" ]];then
[[ -n $city_info ]]&&city_info+=", "
city_info+="${maxmind[city]}"
fi
if [[ -n ${maxmind[post]} && ${maxmind[post]} != "null" ]];then
[[ -n $city_info ]]&&city_info+=", "
city_info+="${maxmind[post]}"
fi
if [[ -n $city_info ]];then
echo -ne "\r$Font_Cyan${sbasic[city]}$Font_Green$city_info$Font_Suffix\n"
fi
if [[ -n ${maxmind[countrycode]} && ${maxmind[countrycode]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[country]}$Font_Green[${maxmind[countrycode]}]${maxmind[country]}$Font_Suffix"
if [[ -n ${maxmind[continentcode]} && ${maxmind[continentcode]} != "null" ]];then
echo -ne "$Font_Green, [${maxmind[continentcode]}]${maxmind[continent]}$Font_Suffix\n"
else
echo -ne "\n"
fi
elif [[ -n ${maxmind[continentcode]} && ${maxmind[continentcode]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[continent]}$Font_Green[${maxmind[continentcode]}]${maxmind[continent]}$Font_Suffix\n"
fi
if [[ -n ${maxmind[regcountrycode]} && ${maxmind[regcountrycode]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[regcountry]}$Font_Green[${maxmind[regcountrycode]}]${maxmind[regcountry]}$Font_Suffix\n"
fi
if [[ -n ${maxmind[timezone]} && ${maxmind[timezone]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[timezone]}$Font_Green${maxmind[timezone]}$Font_Suffix\n"
fi
if [[ -n ${maxmind[countrycode]} && ${maxmind[countrycode]} != "null" ]];then
if [ "${maxmind[countrycode]}" == "${maxmind[regcountrycode]}" ];then
echo -ne "\r$Font_Cyan${sbasic[type]}$Back_Green$Font_B$Font_White${sbasic[type0]}$Font_Suffix\n"
else
echo -ne "\r$Font_Cyan${sbasic[type]}$Back_Red$Font_B$Font_White${sbasic[type1]}$Font_Suffix\n"
fi
fi
}
show_basic_lite(){
echo -ne "\r${sbasic[title_lite]}\n"
if [[ -n ${ipinfo[asn]} && ${ipinfo[asn]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[asn]}${Font_Green}AS${ipinfo[asn]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${sbasic[org]}$Font_Green${ipinfo[org]}$Font_Suffix\n"
else
echo -ne "\r$Font_Cyan${sbasic[asn]}${sbasic[noasn]}$Font_Suffix\n"
fi
if [[ ${ipinfo[dms]} != "null" && ${ipinfo[map]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[location]}$Font_Green${ipinfo[dms]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${sbasic[map]}$Font_U$Font_Green${ipinfo[map]}$Font_Suffix\n"
fi
local city_info=""
if [[ -n ${ipinfo[sub]} && ${ipinfo[sub]} != "null" ]];then
city_info+="${ipinfo[sub]}"
fi
if [[ -n ${ipinfo[city]} && ${ipinfo[city]} != "null" ]];then
[[ -n $city_info ]]&&city_info+=", "
city_info+="${ipinfo[city]}"
fi
if [[ -n ${ipinfo[post]} && ${ipinfo[post]} != "null" ]];then
[[ -n $city_info ]]&&city_info+=", "
city_info+="${ipinfo[post]}"
fi
if [[ -n $city_info ]];then
echo -ne "\r$Font_Cyan${sbasic[city]}$Font_Green$city_info$Font_Suffix\n"
fi
if [[ -n ${ipinfo[countrycode]} && ${ipinfo[countrycode]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[country]}$Font_Green[${ipinfo[countrycode]}]${ipinfo[country]}$Font_Suffix"
if [[ -n ${ipinfo[continent]} && ${ipinfo[continent]} != "null" ]];then
echo -ne "$Font_Green, ${ipinfo[continent]}$Font_Suffix\n"
else
echo -ne "\n"
fi
elif [[ -n ${ipinfo[continent]} && ${ipinfo[continent]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[continent]}$Font_Green${ipinfo[continent]}$Font_Suffix\n"
fi
if [[ -n ${ipinfo[regcountrycode]} && ${ipinfo[regcountrycode]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[regcountry]}$Font_Green[${ipinfo[regcountrycode]}]${ipinfo[regcountry]}$Font_Suffix\n"
fi
if [[ -n ${ipinfo[timezone]} && ${ipinfo[timezone]} != "null" ]];then
echo -ne "\r$Font_Cyan${sbasic[timezone]}$Font_Green${ipinfo[timezone]}$Font_Suffix\n"
fi
if [[ -n ${ipinfo[countrycode]} && ${ipinfo[countrycode]} != "null" ]];then
if [ "${ipinfo[countrycode]}" == "${ipinfo[regcountrycode]}" ];then
echo -ne "\r$Font_Cyan${sbasic[type]}$Back_Green$Font_B$Font_White${sbasic[type0]}$Font_Suffix\n"
else
echo -ne "\r$Font_Cyan${sbasic[type]}$Back_Red$Font_B$Font_White${sbasic[type1]}$Font_Suffix\n"
fi
fi
}
show_type(){
echo -ne "\r${stype[title]}\n"
echo -ne "\r$Font_Cyan${stype[db]}$Font_I   IPinfo    ipregistry    ipapi    IP2Location   AbuseIPDB $Font_Suffix\n"
echo -ne "\r$Font_Cyan${stype[usetype]}$Font_Suffix${ipinfo[susetype]}${ipregistry[susetype]}${ipapi[susetype]}${ip2location[susetype]}${abuseipdb[susetype]}\n"
echo -ne "\r$Font_Cyan${stype[comtype]}$Font_Suffix${ipinfo[scomtype]}${ipregistry[scomtype]}${ipapi[scomtype]}${ip2location[scomtype]}\n"
}
show_type_lite(){
echo -ne "\r${stype[title]}\n"
echo -ne "\r$Font_Cyan${stype[db]}$Font_I   IPinfo    ipregistry    ipapi $Font_Suffix\n"
echo -ne "\r$Font_Cyan${stype[usetype]}$Font_Suffix${ipinfo[susetype]}${ipregistry[susetype]}${ipapi[susetype]}\n"
echo -ne "\r$Font_Cyan${stype[comtype]}$Font_Suffix${ipinfo[scomtype]}${ipregistry[scomtype]}${ipapi[scomtype]}\n"
}
sscore_text(){
local text="$1"
local p2=$2
local p3=$3
local p4=$4
local p5=$5
local p6=$6
local tmplen
local tmp
if ((p2>=p4));then
tmplen=$((49+15*(p2-p4)/(p5-p4)-p6))
elif ((p2>=p3));then
tmplen=$((33+16*(p2-p3)/(p4-p3)-p6))
elif ((p2>=0));then
tmplen=$((17+16*p2/p3-p6))
else
tmplen=0
fi
tmp=$(printf '%*s' $tmplen '')
local total_length=${#tmp}
local text_length=${#text}
local tmp1="${tmp:1:total_length-text_length}$text|"
sscore[text1]="${tmp1:1:16-p6}"
sscore[text2]="${tmp1:17-p6:16}"
sscore[text3]="${tmp1:33-p6:16}"
sscore[text4]="${tmp1:49-p6}"
}
show_score(){
echo -ne "\r${sscore[title]}\n"
echo -ne "\r${sscore[range]}\n"
if [[ -n ${ip2location[score]} && $mode_lite -eq 0 ]];then
sscore_text "${ip2location[score]}" ${ip2location[score]} 33 66 99 13
echo -ne "\r${Font_Cyan}IP2Location${sscore[colon]}$Font_White$Font_B${sscore[text1]}$Back_Green${sscore[text2]}$Back_Yellow${sscore[text3]}$Back_Red${sscore[text4]}$Font_Suffix${ip2location[risk]}\n"
fi
if [[ -n ${scamalytics[score]} ]];then
sscore_text "${scamalytics[score]}" ${scamalytics[score]} 20 60 100 13
echo -ne "\r${Font_Cyan}Scamalytics${sscore[colon]}$Font_White$Font_B${sscore[text1]}$Back_Green${sscore[text2]}$Back_Yellow${sscore[text3]}$Back_Red${sscore[text4]}$Font_Suffix${scamalytics[risk]}\n"
fi
if [[ -n ${ipapi[score]} ]];then
local tmp_score=$(echo "${ipapi[scorenum]} * 10000 / 1"|bc)
sscore_text "${ipapi[score]}" $tmp_score 85 300 10000 7
echo -ne "\r${Font_Cyan}ipapi${sscore[colon]}$Font_White$Font_B${sscore[text1]}$Back_Green${sscore[text2]}$Back_Yellow${sscore[text3]}$Back_Red${sscore[text4]}$Font_Suffix${ipapi[risk]}\n"
fi
if [[ $mode_lite -eq 0 ]];then
sscore_text "${abuseipdb[score]}" ${abuseipdb[score]} 25 25 100 11
[[ -n ${abuseipdb[score]} ]]&&echo -ne "\r${Font_Cyan}AbuseIPDB${sscore[colon]}$Font_White$Font_B${sscore[text1]}$Back_Green${sscore[text2]}$Back_Yellow${sscore[text3]}$Back_Red${sscore[text4]}$Font_Suffix${abuseipdb[risk]}\n"
fi
sscore_text " " ${dbip[score]} 33 66 100 7
[[ -n ${dbip[risk]} ]]&&echo -ne "\r${Font_Cyan}DB-IP${sscore[colon]}$Font_White$Font_B${sscore[text1]}$Back_Green${sscore[text2]}$Back_Yellow${sscore[text3]}$Back_Red${sscore[text4]}$Font_Suffix${dbip[risk]}\n"
}
format_factor(){
local tmp_txt="  "
if [[ $1 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $1 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#1} -eq 2 ];then
tmp_txt+="$Font_Green[$1]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $2 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $2 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#2} -eq 2 ];then
tmp_txt+="$Font_Green[$2]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $3 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $3 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#3} -eq 2 ];then
tmp_txt+="$Font_Green[$3]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $4 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $4 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#4} -eq 2 ];then
tmp_txt+="$Font_Green[$4]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
if [[ $mode_lite -eq 0 ]];then
tmp_txt+="    "
if [[ $5 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $5 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#5} -eq 2 ];then
tmp_txt+="$Font_Green[$5]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $6 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $6 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#6} -eq 2 ];then
tmp_txt+="$Font_Green[$6]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $7 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $7 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#7} -eq 2 ];then
tmp_txt+="$Font_Green[$7]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
tmp_txt+="    "
if [[ $8 == "true" ]];then
tmp_txt+="${sfactor[yes]}"
elif [[ $8 == "false" ]];then
tmp_txt+="${sfactor[no]}"
elif [ ${#8} -eq 2 ];then
tmp_txt+="$Font_Green[$8]$Font_Suffix"
else
tmp_txt+="${sfactor[na]}"
fi
fi
echo "$tmp_txt"
}
show_factor(){
local tmp_factor=""
echo -ne "\r${sfactor[title]}\n"
echo -ne "\r$Font_Cyan${sfactor[factor]}${Font_I}IP2Location ipapi ipregistry DBIP Scamalytics ipdata IPinfo IPWHOIS$Font_Suffix\n"
tmp_factor=$(format_factor "${ip2location[countrycode]}" "${ipapi[countrycode]}" "${ipregistry[countrycode]}" "${dbip[countrycode]}" "${scamalytics[countrycode]}" "${ipdata[countrycode]}" "${ipinfo[countrycode]}" "${ipwhois[countrycode]}")
echo -ne "\r$Font_Cyan${sfactor[countrycode]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[proxy]}" "${ipapi[proxy]}" "${ipregistry[proxy]}" "${dbip[proxy]}" "${scamalytics[proxy]}" "${ipdata[proxy]}" "${ipinfo[proxy]}" "${ipwhois[proxy]}")
echo -ne "\r$Font_Cyan${sfactor[proxy]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[tor]}" "${ipapi[tor]}" "${ipregistry[tor]}" "${dbip[tor]}" "${scamalytics[tor]}" "${ipdata[tor]}" "${ipinfo[tor]}" "${ipwhois[tor]}")
echo -ne "\r$Font_Cyan${sfactor[tor]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[vpn]}" "${ipapi[vpn]}" "${ipregistry[vpn]}" "${dbip[vpn]}" "${scamalytics[vpn]}" "${ipdata[vpn]}" "${ipinfo[vpn]}" "${ipwhois[vpn]}")
echo -ne "\r$Font_Cyan${sfactor[vpn]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[server]}" "${ipapi[server]}" "${ipregistry[server]}" "${dbip[server]}" "${scamalytics[server]}" "${ipdata[server]}" "${ipinfo[server]}" "${ipwhois[server]}")
echo -ne "\r$Font_Cyan${sfactor[server]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[abuser]}" "${ipapi[abuser]}" "${ipregistry[abuser]}" "${dbip[abuser]}" "${scamalytics[abuser]}" "${ipdata[abuser]}" "${ipinfo[abuser]}" "${ipwhois[abuser]}")
echo -ne "\r$Font_Cyan${sfactor[abuser]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${ip2location[robot]}" "${ipapi[robot]}" "${ipregistry[robot]}" "${dbip[robot]}" "${scamalytics[robot]}" "${ipdata[robot]}" "${ipinfo[robot]}" "${ipwhois[robot]}")
echo -ne "\r$Font_Cyan${sfactor[robot]}$Font_Suffix$tmp_factor\n"
}
show_factor_lite(){
local tmp_factor=""
echo -ne "\r${sfactor[title]}\n"
echo -ne "\r$Font_Cyan${sfactor[factor]}$Font_I    DB-IP ipregistry IPinfo IPWHOIS$Font_Suffix\n"
tmp_factor=$(format_factor "${dbip[countrycode]}" "${ipregistry[countrycode]}" "${ipinfo[countrycode]}" "${ipwhois[countrycode]}")
echo -ne "\r$Font_Cyan${sfactor[countrycode]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[proxy]}" "${ipregistry[proxy]}" "${ipinfo[proxy]}" "${ipwhois[proxy]}")
echo -ne "\r$Font_Cyan${sfactor[proxy]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[tor]}" "${ipregistry[tor]}" "${ipinfo[tor]}" "${ipwhois[tor]}")
echo -ne "\r$Font_Cyan${sfactor[tor]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[vpn]}" "${ipregistry[vpn]}" "${ipinfo[vpn]}" "${ipwhois[vpn]}")
echo -ne "\r$Font_Cyan${sfactor[vpn]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[server]}" "${ipregistry[server]}" "${ipinfo[server]}" "${ipwhois[server]}")
echo -ne "\r$Font_Cyan${sfactor[server]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[abuser]}" "${ipregistry[abuser]}" "${ipinfo[abuser]}" "${ipwhois[abuser]}")
echo -ne "\r$Font_Cyan${sfactor[abuser]}$Font_Suffix$tmp_factor\n"
tmp_factor=$(format_factor "${dbip[robot]}" "${ipregistry[robot]}" "${ipinfo[robot]}" "${ipwhois[robot]}")
echo -ne "\r$Font_Cyan${sfactor[robot]}$Font_Suffix$tmp_factor\n"
}
show_media(){
echo -ne "\r${smedia[title]}\n"
echo -ne "\r$Font_Cyan${smedia[meida]}$Font_I TikTok   Disney+  Netflix Youtube  AmazonPV  HBOMax    iQiyi  $Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[status]}${tiktok[ustatus]}${disney[ustatus]}${netflix[ustatus]}${youtube[ustatus]}${amazon[ustatus]}${hbomax[ustatus]}${iqiyi[ustatus]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[region]}$Font_Green${tiktok[uregion]}${disney[uregion]}${netflix[uregion]}${youtube[uregion]}${amazon[uregion]}${hbomax[uregion]}${iqiyi[uregion]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[type]}${tiktok[utype]}${disney[utype]}${netflix[utype]}${youtube[utype]}${amazon[utype]}${hbomax[utype]}${iqiyi[utype]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[meida]}$Font_I ChatGPT  Claude   Gemini   MetaAI    Grok    Reddit  Wikipedia$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[status]}${chatgpt[ustatus]}${claude[ustatus]}${gemini[ustatus]}${metaai[ustatus]}${grok[ustatus]}${reddit[ustatus]}${wikipedia[ustatus]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[region]}$Font_Green${chatgpt[uregion]}${claude[uregion]}${gemini[uregion]}${metaai[uregion]}${grok[uregion]}${reddit[uregion]}${wikipedia[uregion]}$Font_Suffix\n"
echo -ne "\r$Font_Cyan${smedia[type]}${chatgpt[utype]}${claude[utype]}${gemini[utype]}${metaai[utype]}${grok[utype]}${reddit[utype]}${wikipedia[utype]}$Font_Suffix\n"
}
show_mail(){
echo -ne "\r${smail[title]}\n"
if [ ${smail[local]} -eq 1 ];then
echo -ne "\r$Font_Cyan${smail[port]}$Font_Suffix${smail[yes]}\n"
elif [ ${smail[local]} -eq 2 ];then
echo -ne "\r$Font_Cyan${smail[port]}$Font_Suffix${smail[occupied]}\n"
else
echo -ne "\r$Font_Cyan${smail[port]}$Font_Suffix${smail[no]}\n"
fi
if [ ${smail[remote]} -eq 1 ];then
echo -ne "\r$Font_Cyan${smail[provider]}$Font_Suffix"
for service in "${services[@]}";do
echo -ne "${smail[$service]}"
done
echo ""
else
echo -ne "\r$Font_Cyan${smail[provider]}${smail[blocked]}$Font_Suffix\n"
fi
[[ $1 -eq 4 ]]&&echo -ne "\r${smail[sdnsbl]}\n"
}
show_tail(){
echo -ne "\r$(printf '%72s'|tr ' ' '=')\n"
echo -e ""
}
get_opts(){
while getopts "i:l:o:x:fhjnpyEM46" opt;do
case $opt in
4)if
[[ IPV4check -ne 0 ]]
then
IPV6check=0
else
ERRORcode=4
fi
;;
6)if
[[ IPV6check -ne 0 ]]
then
IPV4check=0
else
ERRORcode=6
fi
;;
f)fullIP=1
;;
h)show_help
;;
i)iface="$OPTARG"
useNIC=" --interface $iface"
CurlARG+="$useNIC"
get_ipv4
get_ipv6
is_valid_ipv4 $IPV4
is_valid_ipv6 $IPV6
[[ $IPV4work -eq 0 && $IPV6work -eq 0 ]]&&ERRORcode=7
;;
j)mode_json=1
;;
l)YY=$(echo "$OPTARG"|tr '[:upper:]' '[:lower:]')
;;
n)mode_no=1
;;
o)mode_output=1
outputfile="$OPTARG"
[[ -z $outputfile ]]&&{
ERRORcode=1
break
}
[[ -e $outputfile ]]&&{
ERRORcode=10
break
}
touch "$outputfile" 2>/dev/null||{
ERRORcode=11
break
}
;;
p)mode_privacy=1
;;
x)xproxy="$OPTARG"
usePROXY=" -x $xproxy"
CurlARG+="$usePROXY"
get_ipv4
get_ipv6
is_valid_ipv4 $IPV4
is_valid_ipv6 $IPV6
[[ $IPV4work -eq 0 && $IPV6work -eq 0 ]]&&ERRORcode=8
;;
y)mode_yes=1
;;
E)YY="en"
;;
M)mode_menu=1
;;
\?)ERRORcode=1
esac
done
if [[ $mode_menu -eq 1 ]];then
if [[ $YY == "cn" ]];then
"$BASH" <(curl -sL https://Check.Place) -I
else
"$BASH" <(curl -sL https://Check.Place) -EI
fi
exit 0
fi
[[ $IPV4check -eq 1 && $IPV6check -eq 0 && $IPV4work -eq 0 ]]&&ERRORcode=40
[[ $IPV4check -eq 0 && $IPV6check -eq 1 && $IPV6work -eq 0 ]]&&ERRORcode=60
CurlARG="$useNIC$usePROXY"
}
show_help(){
echo -ne "\r$shelp\n"
exit 0
}
read_ref(){
Media_Cookie=$(curl $CurlARG -sL --retry 3 --max-time 10 "${rawgithub}main/ref/cookies.txt")
IATA_Database="${rawgithub}main/ref/iata-icao.csv"
ISO3166_Data=$(curl $CurlARG -sL --retry 3 --max-time 10 "${rawgithub}main/ref/iso3166.json")
}
clean_ansi(){
local input="$1"
input=$(echo "$input"|sed 's/\\033/\x1b/g')
input=$(echo "$input"|sed 's/\x1b\[[0-9;]*m//g')
input=$(echo "$input"|sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
echo -n "$input"
}
factor_bool(){
local tmp_txt=""
if [[ $1 == "true" ]];then
tmp_txt+=".Factor |= . * { $3: { $2: true } } | "
elif [[ $1 == "false" ]];then
tmp_txt+=".Factor |= . * { $3: { $2: false } } | "
elif [ ${#1} -eq 2 ];then
tmp_txt+=".Factor |= . * { $3: { $2: \"$1\" } } | "
else
tmp_txt+=".Factor |= . * { $3: { $2: null } } | "
fi
[[ -z $tmp_txt ]]&&tmp_txt="null"
echo "$tmp_txt"
}
save_json(){
local head_updates=""
local basic_updates=""
local type_updates=""
local score_updates=""
local factor_updates=""
local media_updates=""
local mail_updates=""
if [ $fullIP -eq 1 ];then
head_updates+=".Head |= . + { IP: \"${IP:-null}\" } | "
else
head_updates+=".Head |= . + { IP: \"${IPhide:-null}\" } | "
fi
head_updates+=".Head |= . + { Time: \"${shead[time_raw]:-null}\" } | "
head_updates+=".Head |= . + { Version: \"${script_version:-null}\" } | "
if [ $mode_lite -eq 0 ];then
basic_updates+=".Info |= . + { ASN: \"${maxmind[asn]:-null}\" } | "
basic_updates+=".Info |= . + { Organization: \"${maxmind[org]:-null}\" } | "
basic_updates+=".Info |= . + { Latitude: \"${maxmind[lat]:-null}\" } | "
basic_updates+=".Info |= . + { Longitude: \"${maxmind[lon]:-null}\" } | "
basic_updates+=".Info |= . + { DMS: \"${maxmind[dms]:-null}\" } | "
basic_updates+=".Info |= . + { Map: \"${maxmind[map]:-null}\" } | "
basic_updates+=".Info |= . + { TimeZone: \"${maxmind[timezone]:-null}\" } | "
basic_updates+=".Info |= . * { City: { Name: \"${maxmind[city]:-null}\" } } | "
basic_updates+=".Info |= . * { City: { PostalCode: \"${maxmind[post]:-null}\" } } | "
basic_updates+=".Info |= . * { City: { SubCode: \"${maxmind[subcode]:-null}\" } } | "
basic_updates+=".Info |= . * { City: { Subdivisions: \"${maxmind[sub]:-null}\" } } | "
basic_updates+=".Info |= . * { Region: { Code: \"${maxmind[countrycode]:-null}\" } } | "
basic_updates+=".Info |= . * { Region: { Name: \"${maxmind[country]:-null}\" } } | "
basic_updates+=".Info |= . * { Continent: { Code: \"${maxmind[continentcode]:-null}\" } } | "
basic_updates+=".Info |= . * { Continent: { Name: \"${maxmind[continent]:-null}\" } } | "
basic_updates+=".Info |= . * { RegisteredRegion: { Code: \"${maxmind[regcountrycode]:-null}\" } } | "
basic_updates+=".Info |= . * { RegisteredRegion: { Name: \"${maxmind[regcountry]:-null}\" } } | "
if [[ -n ${maxmind[countrycode]} && ${maxmind[countrycode]} != "null" ]];then
if [ "${maxmind[countrycode]}" == "${maxmind[regcountrycode]}" ];then
basic_updates+=".Info |= . + { Type: \"$(clean_ansi "${sbasic[type0]:-null}")\" } | "
else
basic_updates+=".Info |= . + { Type: \"$(clean_ansi "${sbasic[type1]:-null}")\" } | "
fi
else
basic_updates+='.Info |= . + { Type: "null" } | '
fi
else
basic_updates+=".Info |= . + { ASN: \"${ipinfo[asn]:-null}\" } | "
basic_updates+=".Info |= . + { Organization: \"${ipinfo[org]:-null}\" } | "
basic_updates+=".Info |= . + { Latitude: \"${ipinfo[lat]:-null}\" } | "
basic_updates+=".Info |= . + { Longitude: \"${ipinfo[lon]:-null}\" } | "
basic_updates+=".Info |= . + { DMS: \"${ipinfo[dms]:-null}\" } | "
basic_updates+=".Info |= . + { Map: \"${ipinfo[map]:-null}\" } | "
basic_updates+=".Info |= . + { TimeZone: \"${ipinfo[timezone]:-null}\" } | "
basic_updates+=".Info |= . * { City: { Name: \"${ipinfo[city]:-null}\" } } | "
basic_updates+=".Info |= . * { City: { PostalCode: \"${ipinfo[post]:-null}\" } } | "
basic_updates+='.Info |= . * { City: { SubCode: "null" } } | '
basic_updates+='.Info |= . * { City: { Subdivisions: "null" } } | '
basic_updates+=".Info |= . * { Region: { Code: \"${ipinfo[countrycode]:-null}\" } } | "
basic_updates+=".Info |= . * { Region: { Name: \"${ipinfo[country]:-null}\" } } | "
basic_updates+='.Info |= . * { Continent: { Code: "null" } } | '
basic_updates+=".Info |= . * { Continent: { Name: \"${ipinfo[continent]:-null}\" } } | "
basic_updates+=".Info |= . * { RegisteredRegion: { Code: \"${ipinfo[regcountrycode]:-null}\" } } | "
basic_updates+=".Info |= . * { RegisteredRegion: { Name: \"${ipinfo[regcountry]:-null}\" } } | "
if [[ -n ${ipinfo[countrycode]} && ${ipinfo[countrycode]} != "null" ]];then
if [ "${ipinfo[countrycode]}" == "${ipinfo[regcountrycode]}" ];then
basic_updates+=".Info |= . + { Type: \"$(clean_ansi "${sbasic[type0]:-null}")\" } | "
else
basic_updates+=".Info |= . + { Type: \"$(clean_ansi "${sbasic[type1]:-null}")\" } | "
fi
else
basic_updates+='.Info |= . + { Type: "null" } | '
fi
fi
type_updates+=".Type |= . * { Usage: { IPinfo: \"$(clean_ansi "${ipinfo[susetype]:-null}")\" } } | "
type_updates+=".Type |= . * { Usage: { ipregistry: \"$(clean_ansi "${ipregistry[susetype]:-null}")\" } } | "
type_updates+=".Type |= . * { Usage: { ipapi: \"$(clean_ansi "${ipapi[susetype]:-null}")\" } } | "
type_updates+=".Type |= . * { Usage: { AbuseIPDB: \"$(clean_ansi "${abuseipdb[susetype]:-null}")\" } } | "
type_updates+=".Type |= . * { Usage: { IP2LOCATION: \"$(clean_ansi "${ip2location[susetype]:-null}")\" } } | "
type_updates+=".Type |= . * { Company: { IPinfo: \"$(clean_ansi "${ipinfo[scomtype]:-null}")\" } } | "
type_updates+=".Type |= . * { Company: { ipregistry: \"$(clean_ansi "${ipregistry[scomtype]:-null}")\" } } | "
type_updates+=".Type |= . * { Company: { ipapi: \"$(clean_ansi "${ipapi[scomtype]:-null}")\" } } | "
type_updates+=".Type |= . * { Company: { IP2LOCATION: \"$(clean_ansi "${ip2location[scomtype]:-null}")\" } } | "
score_updates+=".Score |= . + { IP2LOCATION: \"${ip2location[score]:-null}\" } | "
score_updates+=".Score |= . + { SCAMALYTICS: \"${scamalytics[score]:-null}\" } | "
score_updates+=".Score |= . + { ipapi: \"${ipapi[score]:-null}\" } | "
score_updates+=".Score |= . + { AbuseIPDB: \"${abuseipdb[score]:-null}\" } | "
score_updates+=".Score |= . + { IPQS: \"${ipqs[ipqs]:-null}\" } | "
score_updates+=".Score |= . + { DBIP: \"${dbip[score]:-null}\" } | "
factor_updates+=$(factor_bool "${ip2location[countrycode]}" "IP2LOCATION" "CountryCode")
factor_updates+=$(factor_bool "${ipapi[countrycode]}" "ipapi" "CountryCode")
factor_updates+=$(factor_bool "${ipregistry[countrycode]}" "ipregistry" "CountryCode")
factor_updates+=$(factor_bool "${ipqs[countrycode]}" "IPQS" "CountryCode")
factor_updates+=$(factor_bool "${scamalytics[countrycode]}" "SCAMALYTICS" "CountryCode")
factor_updates+=$(factor_bool "${ipdata[countrycode]}" "ipdata" "CountryCode")
factor_updates+=$(factor_bool "${ipinfo[countrycode]}" "IPinfo" "CountryCode")
factor_updates+=$(factor_bool "${ipwhois[countrycode]}" "IPWHOIS" "CountryCode")
factor_updates+=$(factor_bool "${dbip[countrycode]}" "DBIP" "CountryCode")
factor_updates+=$(factor_bool "${ip2location[proxy]}" "IP2LOCATION" "Proxy")
factor_updates+=$(factor_bool "${ipapi[proxy]}" "ipapi" "Proxy")
factor_updates+=$(factor_bool "${ipregistry[proxy]}" "ipregistry" "Proxy")
factor_updates+=$(factor_bool "${ipqs[proxy]}" "IPQS" "Proxy")
factor_updates+=$(factor_bool "${scamalytics[proxy]}" "SCAMALYTICS" "Proxy")
factor_updates+=$(factor_bool "${ipdata[proxy]}" "ipdata" "Proxy")
factor_updates+=$(factor_bool "${ipinfo[proxy]}" "IPinfo" "Proxy")
factor_updates+=$(factor_bool "${ipwhois[proxy]}" "IPWHOIS" "Proxy")
factor_updates+=$(factor_bool "${dbip[proxy]}" "DBIP" "Proxy")
factor_updates+=$(factor_bool "${ip2location[tor]}" "IP2LOCATION" "Tor")
factor_updates+=$(factor_bool "${ipapi[tor]}" "ipapi" "Tor")
factor_updates+=$(factor_bool "${ipregistry[tor]}" "ipregistry" "Tor")
factor_updates+=$(factor_bool "${ipqs[tor]}" "IPQS" "Tor")
factor_updates+=$(factor_bool "${scamalytics[tor]}" "SCAMALYTICS" "Tor")
factor_updates+=$(factor_bool "${ipdata[tor]}" "ipdata" "Tor")
factor_updates+=$(factor_bool "${ipinfo[tor]}" "IPinfo" "Tor")
factor_updates+=$(factor_bool "${ipwhois[tor]}" "IPWHOIS" "Tor")
factor_updates+=$(factor_bool "${dbip[tor]}" "DBIP" "Tor")
factor_updates+=$(factor_bool "${ip2location[vpn]}" "IP2LOCATION" "VPN")
factor_updates+=$(factor_bool "${ipapi[vpn]}" "ipapi" "VPN")
factor_updates+=$(factor_bool "${ipregistry[vpn]}" "ipregistry" "VPN")
factor_updates+=$(factor_bool "${ipqs[vpn]}" "IPQS" "VPN")
factor_updates+=$(factor_bool "${scamalytics[vpn]}" "SCAMALYTICS" "VPN")
factor_updates+=$(factor_bool "${ipdata[vpn]}" "ipdata" "VPN")
factor_updates+=$(factor_bool "${ipinfo[vpn]}" "IPinfo" "VPN")
factor_updates+=$(factor_bool "${ipwhois[vpn]}" "IPWHOIS" "VPN")
factor_updates+=$(factor_bool "${dbip[vpn]}" "DBIP" "VPN")
factor_updates+=$(factor_bool "${ip2location[server]}" "IP2LOCATION" "Server")
factor_updates+=$(factor_bool "${ipapi[server]}" "ipapi" "Server")
factor_updates+=$(factor_bool "${ipregistry[server]}" "ipregistry" "Server")
factor_updates+=$(factor_bool "${ipqs[server]}" "IPQS" "Server")
factor_updates+=$(factor_bool "${scamalytics[server]}" "SCAMALYTICS" "Server")
factor_updates+=$(factor_bool "${ipdata[server]}" "ipdata" "Server")
factor_updates+=$(factor_bool "${ipinfo[server]}" "IPinfo" "Server")
factor_updates+=$(factor_bool "${ipwhois[server]}" "IPWHOIS" "Server")
factor_updates+=$(factor_bool "${dbip[server]}" "DBIP" "Server")
factor_updates+=$(factor_bool "${ip2location[abuser]}" "IP2LOCATION" "Abuser")
factor_updates+=$(factor_bool "${ipapi[abuser]}" "ipapi" "Abuser")
factor_updates+=$(factor_bool "${ipregistry[abuser]}" "ipregistry" "Abuser")
factor_updates+=$(factor_bool "${ipqs[abuser]}" "IPQS" "Abuser")
factor_updates+=$(factor_bool "${scamalytics[abuser]}" "SCAMALYTICS" "Abuser")
factor_updates+=$(factor_bool "${ipdata[abuser]}" "ipdata" "Abuser")
factor_updates+=$(factor_bool "${ipinfo[abuser]}" "IPinfo" "Abuser")
factor_updates+=$(factor_bool "${ipwhois[abuser]}" "IPWHOIS" "Abuser")
factor_updates+=$(factor_bool "${dbip[abuser]}" "DBIP" "Abuser")
factor_updates+=$(factor_bool "${ip2location[robot]}" "IP2LOCATION" "Robot")
factor_updates+=$(factor_bool "${ipapi[robot]}" "ipapi" "Robot")
factor_updates+=$(factor_bool "${ipregistry[robot]}" "ipregistry" "Robot")
factor_updates+=$(factor_bool "${ipqs[robot]}" "IPQS" "Robot")
factor_updates+=$(factor_bool "${scamalytics[robot]}" "SCAMALYTICS" "Robot")
factor_updates+=$(factor_bool "${ipdata[robot]}" "ipdata" "Robot")
factor_updates+=$(factor_bool "${ipinfo[robot]}" "IPinfo" "Robot")
factor_updates+=$(factor_bool "${ipwhois[robot]}" "IPWHOIS" "Robot")
factor_updates+=$(factor_bool "${dbip[robot]}" "DBIP" "Robot")
media_updates+=".Media |= . * { TikTok: { Status: \"$(clean_ansi "${tiktok[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { DisneyPlus: { Status: \"$(clean_ansi "${disney[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Netflix: { Status: \"$(clean_ansi "${netflix[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Youtube: { Status: \"$(clean_ansi "${youtube[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { AmazonPrimeVideo: { Status: \"$(clean_ansi "${amazon[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { HBOMax: { Status: \"$(clean_ansi "${hbomax[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { iQiyi: { Status: \"$(clean_ansi "${iqiyi[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { ChatGPT: { Status: \"$(clean_ansi "${chatgpt[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Claude: { Status: \"$(clean_ansi "${claude[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Gemini: { Status: \"$(clean_ansi "${gemini[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { MetaAI: { Status: \"$(clean_ansi "${metaai[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Grok: { Status: \"$(clean_ansi "${grok[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Reddit: { Status: \"$(clean_ansi "${reddit[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { Wikipedia: { Status: \"$(clean_ansi "${wikipedia[ustatus]:-null}")\" } } | "
media_updates+=".Media |= . * { TikTok: { Region: \"$(clean_ansi "${tiktok[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { DisneyPlus: { Region: \"$(clean_ansi "${disney[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { Netflix: { Region: \"$(clean_ansi "${netflix[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { Youtube: { Region: \"$(clean_ansi "${youtube[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { AmazonPrimeVideo: { Region: \"$(clean_ansi "${amazon[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { HBOMax: { Region: \"$(clean_ansi "${hbomax[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { iQiyi: { Region: \"$(clean_ansi "${iqiyi[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { ChatGPT: { Region: \"$(clean_ansi "${chatgpt[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { Claude: { Region: \"$(clean_ansi "${claude[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { Gemini: { Region: \"$(clean_ansi "${gemini[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { MetaAI: { Region: \"$(clean_ansi "${metaai[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { Grok: { Region: \"$(clean_ansi "${grok[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { Reddit: { Region: \"$(clean_ansi "${reddit[uregion]//[][]/}")\" } } | "
media_updates+=".Media |= . * { Wikipedia: { Region: \"$(clean_ansi "${wikipedia[uregion]}"|tr -d '[]')\" } } | "
media_updates+=".Media |= . * { TikTok: { Type: \"$(clean_ansi "${tiktok[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { DisneyPlus: { Type: \"$(clean_ansi "${disney[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Netflix: { Type: \"$(clean_ansi "${netflix[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Youtube: { Type: \"$(clean_ansi "${youtube[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { AmazonPrimeVideo: { Type: \"$(clean_ansi "${amazon[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { HBOMax: { Type: \"$(clean_ansi "${hbomax[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { iQiyi: { Type: \"$(clean_ansi "${iqiyi[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { ChatGPT: { Type: \"$(clean_ansi "${chatgpt[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Claude: { Type: \"$(clean_ansi "${claude[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Gemini: { Type: \"$(clean_ansi "${gemini[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { MetaAI: { Type: \"$(clean_ansi "${metaai[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Grok: { Type: \"$(clean_ansi "${grok[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Reddit: { Type: \"$(clean_ansi "${reddit[utype]:-null}")\" } } | "
media_updates+=".Media |= . * { Wikipedia: { Type: \"$(clean_ansi "${wikipedia[utype]:-null}")\" } } | "
if [[ ${smail[local]} -eq 1 ]];then
mail_updates+=".Mail |= . + { Port25: true } | "
for service in "${services[@]}";do
if [[ ${smailstatus[$service]} == "true" ]];then
mail_updates+=".Mail |= . + { \"$service\": true } | "
else
mail_updates+=".Mail |= . + { \"$service\": false } | "
fi
done
elif [[ ${smail[local]} -eq 2 ]];then
mail_updates+=".Mail |= . + { Port25: null } | "
for service in "${services[@]}";do
mail_updates+=".Mail |= . + { \"$service\": null } | "
done
else
mail_updates+=".Mail |= . + { Port25: false } | "
for service in "${services[@]}";do
mail_updates+=".Mail |= . + { \"$service\": false } | "
done
fi
mail_updates+=".Mail |= . * { DNSBlacklist: { Total: ${smail[t]:-null} } } | "
mail_updates+=".Mail |= . * { DNSBlacklist: { Clean: ${smail[c]:-null} } } | "
mail_updates+=".Mail |= . * { DNSBlacklist: { Marked: ${smail[m]:-null} } } | "
mail_updates+=".Mail |= . * { DNSBlacklist: { Blacklisted: ${smail[b]:-null} } } | "
ipjson=$(echo "$ipjson"|jq "$head_updates$basic_updates$type_updates$score_updates$factor_updates$media_updates$mail_updates.")
}
check_IP(){
IP=$1
ibar_step=0
ipjson='{
      "Head": {},
      "Info": {},
      "Type": {},
      "Score": {},
      "Factor": {},
      "Media": {},
      "Mail": {}
    }'
[[ $2 -eq 4 ]]&&hide_ipv4 $IP
[[ $2 -eq 6 ]]&&hide_ipv6 $IP
countRunTimes
db_maxmind $2
db_ipinfo
[[ $mode_lite -eq 0 ]]&&db_scamalytics $2||scamalytics=()
db_ipregistry $2
db_ipapi $2
[[ $mode_lite -eq 0 ]]&&db_abuseipdb $2||abuseipdb=()
[[ $mode_lite -eq 0 ]]&&db_ip2location $2||ip2location=()
db_dbip
db_ipwhois $2
[[ $mode_lite -eq 0 ]]&&db_ipdata $2||ipdata=()
MediaUnlockTest_TikTok $2
MediaUnlockTest_DisneyPlus $2
MediaUnlockTest_Netflix $2
MediaUnlockTest_YouTube_Premium $2
MediaUnlockTest_PrimeVideo_Region $2
MediaUnlockTest_HBOMax $2
MediaUnlockTest_iQiyi $2
OpenAITest $2
ClaudeTest $2
GeminiTest $2
MetaAITest $2
GrokTest $2
MediaUnlockTest_Reddit $2
WebTest_Wikipedia $2
check_mail
[[ $2 -eq 4 ]]&&check_dnsbl "$IP" 50
echo -ne "$Font_LineClear" 1>&2
if [[ $mode_lite -eq 0 ]];then
local ip_report=$(show_head
show_basic
show_type
show_score
show_factor
show_media
show_mail $2
show_tail)
else
local ip_report=$(show_head
show_basic_lite
show_type_lite
show_score
show_factor_lite
show_media
show_mail $2
show_tail)
fi
[[ mode_json -eq 1 || mode_output -eq 1 || mode_privacy -eq 0 ]]&&save_json
[[ mode_json -eq 0 ]]&&echo -ne "\r$ip_report\n"
[[ mode_json -eq 1 ]]&&echo -ne "\r$ipjson\n"
echo -ne "\r\n"
if [[ mode_output -eq 1 ]];then
case "$outputfile" in
*.[aA][nN][sS][iI])echo "$ip_report" >>"$outputfile" 2>/dev/null
;;
*.[jJ][sS][oO][nN])echo "$ipjson" >>"$outputfile" 2>/dev/null
;;
*)echo -e "$ip_report"|sed 's/\x1b\[[0-9;]*[mGKHF]//g' >>"$outputfile" 2>/dev/null
esac
fi
}
generate_random_user_agent
adapt_locale
check_connectivity
read_ref
get_ipv4
get_ipv6
is_valid_ipv4 $IPV4
is_valid_ipv6 $IPV6
get_opts "$@"
[[ mode_no -eq 0 ]]&&install_dependencies 1>&2
set_language
if [[ $ERRORcode -ne 0 ]];then
echo -ne "\r$Font_B$Font_Red${swarn[$ERRORcode]}$Font_Suffix\n"
exit $ERRORcode
fi
[[ $IPV4work -ne 0 && $IPV4check -ne 0 ]]&&check_IP "$IPV4" 4
[[ $IPV6work -ne 0 && $IPV6check -ne 0 ]]&&check_IP "$IPV6" 6
)

# ---------------- 主循环 ----------------
main() {
    local choice hint
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        echo -e "${YELLOW}警告：建议以 root 用户运行菜单（sudo ./menu.sh），否则多数操作会因权限不足而失败。${NC}"
        echo -e "        各功能在执行前也会校验 root，非 root 会在那里退出。\n"
    fi
    hint="$(menu_choice_hint)"
    while true; do
        show_menu "$hint"
        if ! read -r choice; then
            echo
            echo -e "${YELLOW}标准输入已结束，退出脚本。${NC}"
            return 0
        fi
        [[ -z "$choice" ]] && continue
        run_menu_choice "$choice"
    done
}

# 直接启动（含进程替换）才进入主循环，便于离线加载和测试函数。
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
    main
fi
