#!/bin/bash
# SNORBO-MENU:standalone-v1
# Debian / Ubuntu，Bash 4.4+。只有第 7 项会运行外部检测脚本。
# 每个选项在子进程中运行；检查返回值，不依赖条件语句中可能失效的 set -e。

export LANG=C.UTF-8
export LC_ALL=C.UTF-8
export LANGUAGE=C

say() { printf '%s\n' "$*"; }
warn() { printf '提示：%s\n' "$*" >&2; }
fail() { printf '错误：%s\n' "$*" >&2; return 1; }
has() { command -v "$1" >/dev/null 2>&1; }
need() {
    local cmd
    for cmd; do
        has "$cmd" || { fail "缺少命令 $cmd，请先安装对应软件包（基础工具见 23）。"; return 1; }
    done
}
ask() {
    printf '%s' "$1" >&2
    IFS= read -r "$2"
}
confirm() {
    local answer
    ask "$1 [y/N]：" answer && [[ $answer == y || $answer == Y ]]
}
confirm_word() {
    local answer
    ask "$1，输入 $2 确认：" answer && [[ $answer == "$2" ]]
}
valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 <= 65535 )); }
os_value() {
    awk -F= -v k="$1" '$1==k { sub(/^[^=]+=/,""); gsub(/^"|"$/,""); print; exit }' /etc/os-release
}
require_admin() {
    (( EUID == 0 )) || { fail '此操作需要 root，请使用 sudo bash menu.sh。'; return 1; }
    case $(os_value ID) in
        debian|ubuntu) ;;
        *) fail '仅支持 Debian / Ubuntu。'; return 1 ;;
    esac
}
require_systemd() {
    need systemctl || return 1
    [[ -d /run/systemd/system ]] || { fail '需要正在运行的 systemd。'; return 1; }
}
apt_refresh() { apt-get -o APT::Update::Error-Mode=any update; }
apt_install() {
    need apt-get && apt_refresh && apt-get --no-remove install -y -- "$@"
}

# 仅备份即将更改的路径；不存在的文件也单独记录。锁不代替 apt/dpkg 自己的锁。
backup_dir() {
    [[ -n $BACKUP ]] && return 0
    mkdir -p /var/backups || return 1
    BACKUP=$(mktemp -d /var/backups/snorbo.XXXXXXXX) || return 1
    printf '备份目录：%s\n' "$BACKUP" >&2
}
save_path() {
    local path=$1
    [[ $path == /* && ! -d $path ]] || { fail "目标不是文件：$path"; return 1; }
    backup_dir || return 1
    if [[ -e $path || -L $path ]]; then
        [[ -f $path || -L $path ]] || return 1
        mkdir -p -- "$BACKUP${path%/*}" && cp -a -- "$path" "$BACKUP$path" || return 1
    else
        printf '%s\n' "$path" >> "$BACKUP/absent" || return 1
    fi
    SAVED+=("$path")
}
# 先在目标目录准备完整内容，再原子替换；不沿目标软链接写入。
replace_file() {
    local src=$1 dst=$2 mode=${3:-644} stage rc=0
    [[ -f $src && ! -L $dst && ! -d $dst ]] || { fail "拒绝写入：$dst"; return 1; }
    stage=$(mktemp -- "${dst%/*}/.snorbo.XXXXXXXX") || return 1
    install -m "$mode" -- "$src" "$stage" && mv -fT -- "$stage" "$dst" || rc=1
    if (( rc )); then rm -f -- "$stage"; fi
    return "$rc"
}
restore_path() {
    local path=$1 stage
    if [[ -e $BACKUP$path || -L $BACKUP$path ]]; then
        stage=$(mktemp -d -- "${path%/*}/.restore.XXXXXXXX") || return 1
        cp -a -- "$BACKUP$path" "$stage/item" && mv -fT -- "$stage/item" "$path" || return 1
        rmdir -- "$stage"
    elif grep -Fxq -- "$path" "$BACKUP/absent"; then
        rm -f -- "$path"
    else
        fail "找不到 $path 的备份记录"
    fi
}
commit_files() { SAVED=(); RECOVER=''; }
finish_item() {
    local rc=$1 i bad=0
    trap - EXIT
    trap '' HUP INT TERM
    if (( ${#SAVED[@]} )) || [[ -n $RECOVER ]]; then
        warn '操作未完成，正在恢复本次更改的配置。'
        for ((i=${#SAVED[@]}-1; i>=0; i--)); do
            restore_path "${SAVED[i]}" || bad=1
        done
        if [[ -n $RECOVER ]]; then "$RECOVER" || bad=1; fi
        if (( bad )); then
            fail "恢复不完整，请保持当前连接并人工核对。备份：${BACKUP:-无}"
            rc=1
        else
            say '已恢复本次登记的配置。'
        fi
        if (( rc == 0 )); then rc=1; fi
    fi
    if [[ $WORK =~ ^/tmp/snorbo\.[a-zA-Z0-9]{8}$ && -d $WORK && ! -L $WORK ]]; then
        rm -rf --one-file-system -- "$WORK" || warn "请检查临时目录 $WORK"
    fi
    exit "$rc"
}

# z 自身就是菜单副本。既不拼接启动命令，也不编辑调用者的 shell 配置。
owned_menu() {
    local first second
    [[ -f $1 && ! -L $1 ]] && { IFS= read -r first && IFS= read -r second; } < "$1" &&
        [[ $first == '#!/bin/bash' && $second == '# SNORBO-MENU:standalone-v1' ]]
}
shortcut() {
    local target=/usr/local/bin/z src=${BASH_SOURCE[0]}
    if [[ -e $target || -L $target ]]; then
        owned_menu "$target" || { fail "$target 不属于本菜单或为软链接，不会覆盖或删除。"; return 1; }
    elif [[ $1 == 22 ]]; then
        say '尚未安装本菜单的 z。'; return 0
    fi
    if [[ $1 == 21 ]]; then
        if ! owned_menu "$src" || ! bash -n -- "$src"; then
            fail '请先将完整菜单保存到本地再安装。'; return 1
        fi
        if [[ -f $target ]] && cmp -s -- "$src" "$target" && [[ -x $target ]]; then
            say 'z 已是当前版本。'; return 0
        fi
        confirm "安装或更新独立副本 $target" || return 125
        mkdir -p /usr/local/bin && save_path "$target" && replace_file "$src" "$target" 755 &&
            cmp -s -- "$src" "$target" || return 1
        commit_files
        say '已安装 z。更新源文件后请重新执行 21。'
    else
        confirm "只删除本菜单的 $target" || return 125
        save_path "$target" && rm -- "$target" || return 1
        commit_files
        say '已移除 z，未修改别名。'
    fi
}
base_packages() {
    local -a pkgs=(ca-certificates curl wget sudo socat htop unzip tar tmux vim nano git jq lsof psmisc
        iproute2 procps util-linux coreutils openssl openssh-client dnsutils iputils-ping python3
        python3-bcrypt xz-utils gzip diffutils file)
    printf '将安装：%s\n' "${pkgs[*]}"
    confirm '更新 APT 索引并安装这些工具' || return 125
    apt_install "${pkgs[@]}"
}
port_notes() {
    cat <<'PORTS'
端口备忘（历史约定，不代表实际监听或防火墙规则）
53 DNS       80/443 Nginx      8443 本地 HTTPS 入口
1551/1554 x-ui 后端   1555 Lite 本机面板（可选）
1553 Hysteria2        1556 SSH
1552/5244 OpenList    3000 AdGuard Home 初次设置
实际端口请以服务配置及 ss -lntup 输出为准。
PORTS
}

# ── SSH：配置先测试，再切换；防火墙和云安全组由管理员单独确认 ──
ssh_prepare() {
    need sshd ss awk && require_systemd || return 1
    SSH_CFG=/etc/ssh/sshd_config
    SSH_SOCKET=no
    [[ -f $SSH_CFG && ! -L $SSH_CFG ]] || { fail '仅处理常规 sshd 主配置文件。'; return 1; }
    if systemctl is-active --quiet ssh.socket; then
        SSH_SOCKET=yes
    elif ! systemctl is-active --quiet ssh.service; then
        fail '未检测到运行中的 ssh.service 或 ssh.socket。'; return 1
    fi
    sshd -t && sshd -T > "$WORK/ssh-current"
}
reload_ssh() {
    sshd -t || return 1
    if [[ $SSH_SOCKET == yes && $SSH_CHANGE == ports ]]; then
        systemctl daemon-reload && systemctl restart ssh.socket || return 1
        if systemctl is-active --quiet ssh.service; then systemctl restart ssh.service || return 1; fi
    elif systemctl is-active --quiet ssh.service; then
        systemctl reload ssh.service || return 1
    else
        systemctl is-active --quiet ssh.socket || return 1
    fi
}
ssh_listening() {
    ss -H -lntp "sport = :$1" | awk '/"sshd"|"systemd"/ { seen=1 } END { exit !seen }'
}
wait_ssh_ports() {
    local old=$1 new=$2 phase=$3
    for _ in {1..10}; do
        if ssh_listening "$new"; then
            if [[ $phase == add ]] && ssh_listening "$old"; then return 0; fi
            if [[ $phase == finish ]] && ! ssh_listening "$old"; then return 0; fi
        fi
        sleep 0.3
    done
    fail '未确认预期的 SSH 监听状态。'
}
render_ports() {
    local file=$1; shift
    printf '%s\n' '# BEGIN SNORBO SSH' || return 1
    printf 'Port %s\n' "$@" || return 1
    printf '%s\n' '# END SNORBO SSH' || return 1
    awk '
        /^# BEGIN SNORBO SSH$/ { if (inside || found++) exit 2; inside=1; next }
        /^# END SNORBO SSH$/   { if (!inside) exit 2; inside=0; next }
        inside { if ($0 !~ /^Port [0-9]+$/) exit 2; next }
        tolower($1)=="port" { print "# SNORBO 原设置: " $0; next }
        { print }
        END { if (inside) exit 2 }' "$file"
}
ssh_ports() {
    local old new phase current found mode busy connected
    local -a ports desired
    SSH_CHANGE=ports
    ssh_prepare || return 1
    mapfile -t ports < <(awk '$1=="port" {print $2}' "$WORK/ssh-current")
    printf '当前生效端口：%s\n' "${ports[*]}"
    warn '请保留本会话，并确保云控制台可用。不会自动更改 UFW、其他防火墙或云安全组。'
    if [[ $SSH_SOCKET == yes ]]; then
        warn '检测到 socket 激活，会重新加载 systemd 并重启 ssh.socket，检查实际监听。'
        if [[ $(systemctl show -p KillMode --value ssh.service) != process ]]; then
            fail '当前 SSH 单元重启可能终止会话，请从本地控制台处理。'; return 1
        fi
    fi
    case ${#ports[@]} in
        1)
            old=${ports[0]}; phase=add
            ask '新 SSH 端口（留空返回）：' new || return 125
            [[ -n $new ]] || return 125
            valid_port "$new" || { fail '端口须为 1–65535 的十进制整数，不带前导零。'; return 1; }
            if [[ $new == "$old" ]]; then say '端口未变。'; return 0; fi
            busy=$(ss -H -lnt "sport = :$new") || return 1
            [[ -z $busy ]] || { fail '新端口已被占用。'; return 1; }
            desired=("$old" "$new")
            if has ufw; then ufw status || return 1; fi
            confirm "已在本机和云防火墙放行 $new/tcp（可先用 24），保留 $old 并添加新端口" || return 125 ;;
        2)
            old=${ports[0]}; new=${ports[1]}; phase=finish
            current=$(awk '/^# BEGIN SNORBO SSH$/ {m=1; next} /^# END SNORBO SSH$/ {m=0} m {print $2}' "$SSH_CFG") || return 1
            [[ $current == "$old"$'\n'"$new" ]] || { fail '现有多端口不是本菜单创建的，拒绝覆盖。'; return 1; }
            connected=${SSH_CONNECTION:-}
            connected=${connected##* }
            if [[ -n $connected && $connected != "$new" ]]; then
                fail "请从新端口 $new 登录后执行第二步。"; return 1
            fi
            ssh_listening "$new" || { fail '未确认新端口正在监听。'; return 1; }
            confirm_word "确认已通过 $new 重新登录，仅保留 $new 并移除旧监听 $old" "$new" || return 125
            desired=("$new") ;;
        *) fail '无法安全处理现有的多端口配置。'; return 1 ;;
    esac
    render_ports "$SSH_CFG" "${desired[@]}" > "$WORK/ssh-new" || return 1
    sshd -t -f "$WORK/ssh-new" && sshd -T -f "$WORK/ssh-new" > "$WORK/ssh-next" || return 1
    found=$(awk '$1=="port" {print $2}' "$WORK/ssh-next" | paste -sd ' ') || return 1
    [[ $found == "${desired[*]}" ]] || { fail '其他配置也声明了端口，未改动。'; return 1; }
    mode=$(stat -c %a "$SSH_CFG") || return 1
    save_path "$SSH_CFG" && replace_file "$WORK/ssh-new" "$SSH_CFG" "$mode" || return 1
    RECOVER=reload_ssh
    reload_ssh && wait_ssh_ports "$old" "$new" "$phase" || return 1
    commit_files
    if [[ $phase == add ]]; then
        say "已保留 $old。另开终端用 ssh -p $new 用户@主机 测试；成功后再从新连接运行 1。"
    else
        say "已切换到 $new。确认无其他服务使用 $old 后再清理旧防火墙规则。"
    fi
}

import_key() {
    local account entry home key kind data path method effective
    need ssh-keygen runuser python3 getent || return 1
    ask "目标本地账户 [${SUDO_USER:-root}]：" account || return 125
    account=${account:-${SUDO_USER:-root}}
    [[ $account =~ ^[a-zA-Z_][a-zA-Z0-9_.-]*$ ]] || { fail '无效账户。'; return 1; }
    entry=$(getent passwd "$account") || { fail '账户不存在。'; return 1; }
    home=$(cut -d: -f6 <<< "$entry") || return 1
    [[ -d $home && $home == /* && $home != / ]] || { fail '账户目录不适用。'; return 1; }
    effective=$(sshd -T -C "user=$account,host=localhost,addr=127.0.0.1") || return 1
    if ! awk '$1=="authorizedkeysfile" {for(i=2;i<=NF;i++) if ($i==".ssh/authorized_keys" || $i=="%h/.ssh/authorized_keys") ok=1} END{exit !ok}' <<< "$effective"; then
        fail '账户使用自定义的公钥存储路径，请单独管理。'; return 1
    fi
    ask '1 粘贴单行公钥，2 读取单个本地 .pub 文件：' method || return 125
    case $method in
        1) ask '只粘贴公钥，切勿输入私钥：' key || return 125 ;;
        2) ask '公钥文件路径：' path || return 125
           [[ $path == *.pub && -f $path && ! -L $path && $(stat -c %s -- "$path") -le 16384 ]] || return 1
           key=$(<"$path") || return 1 ;;
        *) return 125 ;;
    esac
    [[ $key != *$'\n'* && ${#key} -le 16384 ]] || { fail '每次只能导入一行公钥。'; return 1; }
    read -r kind data _ <<< "${key%$'\r'}"
    case $kind in
        ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) ;;
        *) fail '不接受附带命令、其他选项或未知类型的公钥。'; return 1 ;;
    esac
    [[ $data =~ ^[a-zA-Z0-9+/]+=*$ ]] || return 1
    printf '%s %s\n' "$kind" "$data" > "$WORK/public" || return 1
    ssh-keygen -lf "$WORK/public" || return 1
    confirm "已核对指纹，向 $account 添加这条无附加选项的公钥（不保存注释）" || return 125
    # 以目标用户而非 root 打开家目录内的文件；拒绝软链接、硬链接和重复密钥。
    runuser -u "$account" -- python3 -I - "$home" "$kind" "$data" <<'KEY'
import fcntl, os, stat, sys
home, kind, blob = sys.argv[1:]
os.umask(0o077)
os.chdir(home)
os.makedirs('.ssh', mode=0o700, exist_ok=True)
d = os.open('.ssh', os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
if os.fstat(d).st_uid != os.geteuid():
    sys.exit('公钥目录属主不匹配。')
fd = os.open('authorized_keys', os.O_RDWR | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=d)
s = os.fstat(fd)
if not stat.S_ISREG(s.st_mode) or s.st_nlink != 1 or s.st_uid != os.geteuid():
    sys.exit('公钥文件类型或属主不符合要求。')
fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
with os.fdopen(fd, 'a+b') as f:
    f.seek(0)
    last = b''
    for last in f:
        if not last.lstrip().startswith(b'#') and blob.encode() in last.split():
            sys.exit('已有相同密钥（可能带限制），未追加。')
    os.fchmod(d, 0o700)
    os.fchmod(f.fileno(), 0o600)
    f.write((b'\n' if last and not last.endswith(b'\n') else b'') + (kind + ' ' + blob + '\n').encode('ascii'))
    f.flush()
    os.fsync(f.fileno())
KEY
}
ssh_keys() {
    local action mode
    SSH_CHANGE=keys
    ssh_prepare || return 1
    awk '/^(pubkeyauthentication|authorizedkeysfile|passwordauthentication|permitrootlogin|authenticationmethods) /' "$WORK/ssh-current"
    ask '1 导入公钥  2 启用公钥认证（不修改密码或 root 策略）  0 返回：' action || return 125
    case $action in
        1) import_key || return $?
           say '公钥已添加。如公钥认证未开启，请再选择 2 → 2。' ;;
        2) if grep -Fxq 'pubkeyauthentication yes' "$WORK/ssh-current"; then
               say '全局公钥认证已启用。'; return 0
           fi
           confirm '仅启用全局 PubkeyAuthentication' || return 125
           { printf 'PubkeyAuthentication yes\n' && cat "$SSH_CFG"; } > "$WORK/ssh-new" || return 1
           sshd -t -f "$WORK/ssh-new" || return 1
           mode=$(stat -c %a "$SSH_CFG") || return 1
           save_path "$SSH_CFG" && replace_file "$WORK/ssh-new" "$SSH_CFG" "$mode" || return 1
           RECOVER=reload_ssh
           reload_ssh && sshd -T > "$WORK/ssh-after" && grep -Fxq 'pubkeyauthentication yes' "$WORK/ssh-after" || return 1
           commit_files ;;
        *) return 125 ;;
    esac
    warn 'Match 等策略仍可能限制账户。保持当前会话，另开终端验证。'
}

# ── 本机域名与 systemd-resolved ──
render_hosts() {
    awk -v action="$1" '
        /^# BEGIN SNORBO IPQS$/ { if (inside || seen++) exit 2; inside=1; next }
        /^# END SNORBO IPQS$/ { if (!inside) exit 2; inside=0; next }
        inside {
            if ($0 !~ /^127\.0\.0\.1 (www\.|api\.)?ipqualityscore\.com$/) exit 2
            next
        }
        {
            if (action=="add") {
                for (i=2; i<=NF && $i !~ /^#/; i++) {
                    if (tolower($i) ~ /^(www\.|api\.)?ipqualityscore\.com\.?$/ && $1 !~ /^#/) exit 3
                }
            }
            print
        }
        END {
            if (inside) exit 2
            if (action=="add") {
                print "# BEGIN SNORBO IPQS"
                print "127.0.0.1 ipqualityscore.com"
                print "127.0.0.1 www.ipqualityscore.com"
                print "127.0.0.1 api.ipqualityscore.com"
                print "# END SNORBO IPQS"
            }
        }' "$2"
}
hosts_toggle() {
    local target=/etc/hosts mode action=add
    [[ -f $target && ! -L $target ]] || return 1
    if grep -Fxq '# BEGIN SNORBO IPQS' "$target"; then
        action=remove
        confirm '移除本菜单添加的 IPQS 解析记录' || return 125
    else
        confirm '仅将本机 IPQS 域名解析到回环地址？会影响使用此 API 的本机程序' || return 125
    fi
    if ! render_hosts "$action" "$target" > "$WORK/hosts"; then
        fail '存在未托管的同名记录或标记内容被改动，请人工检查。'; return 1
    fi
    mode=$(stat -c %a "$target") || return 1
    save_path "$target" && replace_file "$WORK/hosts" "$target" "$mode" || return 1
    commit_files
}
valid_address() {
    python3 -I - "$1" "${2:-ip}" <<'ADDR'
import ipaddress, sys
try:
    value = sys.argv[1]
    if '%' in value or any(c not in '0123456789abcdefABCDEF.:/' for c in value):
        raise ValueError
    if sys.argv[2] == 'network':
        ipaddress.ip_network(value, strict=True)
    else:
        addr = ipaddress.ip_address(value)
        if addr.is_loopback or addr.is_unspecified or addr.is_multicast:
            raise ValueError
except ValueError:
    sys.exit('IP 地址或网段不适用。')
ADDR
}
dns_link_ok() {
    case $1 in
        /run/systemd/resolve/stub-resolv.conf|/run/systemd/resolve/resolv.conf|\
        ../run/systemd/resolve/stub-resolv.conf|../run/systemd/resolve/resolv.conf|\
        /usr/lib/systemd/resolv.conf|../usr/lib/systemd/resolv.conf) return 0 ;;
        *) return 1 ;;
    esac
}
reload_dns() { systemctl restart systemd-resolved.service && systemctl is-active --quiet systemd-resolved.service; }
dns_setup() {
    local dir=/etc/systemd/resolved.conf.d link=/etc/resolv.conf current dest original first second action ports conf
    conf=$dir/99-snorbo-dns.conf
    require_systemd && need ss readlink getent timeout python3 || return 1
    systemctl is-active --quiet systemd-resolved.service || { fail 'systemd-resolved 未运行。'; return 1; }
    current=$(readlink -- "$link") || { fail '不接管由其他程序管理的常规 resolv.conf。'; return 1; }
    dns_link_ok "$current" || { fail '当前解析链接不归 systemd-resolved 管理。'; return 1; }
    ports=$(ss -H -lnutp 'sport = :53') || return 1
    printf '当前 TCP/UDP 53 监听：\n%s\n' "${ports:-无}"
    [[ ! -L $conf ]] || return 1
    if [[ -e $conf ]]; then
        grep -Fxq '# SNORBO DNS v1' "$conf" || { fail '已存在非本版本的配置，不会覆盖。'; return 1; }
        original=$(awk '/^# link=/{print substr($0,8)}' "$conf") || return 1
        dns_link_ok "$original" || return 1
        [[ $current == /run/systemd/resolve/resolv.conf ]] || { fail '解析链接已被其他程序修改。'; return 1; }
        if [[ -n $ports ]]; then fail '请先停用占用 53 的其他 DNS 服务，再恢复监听。'; return 1; fi
        action=restore; dest=$original
        confirm '恢复原来的解析链接，并通过 deb.debian.org 测试解析' || return 125
    else
        if [[ -z $ports ]]; then say '53 端口已经空闲。'; return 0; fi
        if awk '!/systemd-resolve/ {bad=1} END {exit !bad}' <<< "$ports"; then
            fail '53 端口还被其他进程占用，不会停止它们。'; return 1
        fi
        action=release; dest=/run/systemd/resolve/resolv.conf
        warn '关闭本机 DNS Stub 后，部分 VPN 分域 DNS 可能失效。留空保留现有上游。'
        ask '上游 DNS 1（IPv4 或 IPv6）：' first || return 125
        second=''
        if [[ -n $first ]]; then
            valid_address "$first" || return 1
            ask '上游 DNS 2（可留空）：' second || return 125
            if [[ -n $second ]]; then valid_address "$second" || return 1; fi
        fi
        confirm '关闭本地 Stub 并切换解析链接，操作后通过 deb.debian.org 测试解析' || return 125
        printf '# SNORBO DNS v1\n# link=%s\n[Resolve]\nDNSStubListener=no\n' "$current" > "$WORK/dns" || return 1
        if [[ -n $first ]]; then printf 'DNS=\nDNS=%s%s\n' "$first" "${second:+ $second}" >> "$WORK/dns" || return 1; fi
    fi
    mkdir -p "$dir" && save_path "$conf" && save_path "$link" || return 1
    if [[ $action == release ]]; then
        replace_file "$WORK/dns" "$conf" || return 1
    else
        rm -- "$conf" || return 1
    fi
    RECOVER=reload_dns
    reload_dns && ln -sfnT -- "$dest" "$link" && [[ -s $link ]] || return 1
    ports=$(ss -H -lnutp 'sport = :53') || return 1
    if [[ $action == release && -n $ports ]]; then fail '53 端口仍有监听。'; return 1; fi
    if [[ $action == restore && $ports != *systemd-resolve* ]]; then fail '未检测到恢复后的监听。'; return 1; fi
    if ! timeout 12 getent ahosts deb.debian.org >/dev/null; then fail '解析测试未通过。'; return 1; fi
    commit_files
    say '解析测试通过；再次选择 4 可切换状态。'
}

# ── UFW：一次只执行一项变更，备份只包含固定路径 ──
valid_ports() {
    local first=${1%%:*} last=${1#*:}
    valid_port "$first" && valid_port "$last" && (( first <= last ))
}
ufw_snapshot() {
    local path state
    state=$(ufw status) || return 1
    case $state in
        'Status: active'*) UFW_PREV=active ;;
        'Status: inactive'*) UFW_PREV=inactive ;;
        *) fail '无法确定 UFW 状态。'; return 1 ;;
    esac
    for path in "${UFW_FILES[@]}"; do
        [[ -f $path && ! -L $path ]] || { fail "无法备份 $path。"; return 1; }
        save_path "$path" || return 1
    done
    printf '%s\n' "$UFW_PREV" > "$BACKUP/ufw-state"
}
ufw_apply_state() {
    case $1 in
        active) ufw --force enable && ufw reload ;;
        inactive) ufw --force disable ;;
        *) return 1 ;;
    esac
}
recover_ufw() { ufw_apply_state "$UFW_PREV"; }
ufw_access_check() {
    local session=${SSH_CONNECTION:-}
    warn '以下操作可能中断远程连接。请先确认管理端口和来源已放行；必须有控制台兜底。'
    if [[ -n $session ]]; then printf '本次 SSH 端口：%s\n' "${session##* }"; fi
    if has sshd; then sshd -T | awk '$1=="port" {print "配置的 SSH 端口：" $2}' || return 1; fi
    if has ss; then ss -H -lntp | awk '/"sshd"|"systemd"/ {print "请核对监听：" $4}' || return 1; fi
    ufw show added || return 1
    confirm_word '已核对规则并可通过控制台恢复' UFW || return 125
}
ufw_restore() {
    local dir path state
    for dir in /var/backups/snorbo.????????; do
        if [[ -f $dir/ufw-state ]]; then printf '%s  %s\n' "${dir##*/}" "$(stat -c %y "$dir/ufw-state")"; fi
    done
    ask '输入备份名 snorbo.XXXXXXXX（留空取消）：' dir || return 125
    [[ -n $dir ]] || return 125
    [[ $dir =~ ^snorbo\.[a-zA-Z0-9]{8}$ ]] || return 1
    dir=/var/backups/$dir
    [[ ! -L $dir && $(stat -c %u:%a "$dir") == 0:700 && -f $dir/ufw-state ]] || return 1
    IFS= read -r state < "$dir/ufw-state" || return 1
    [[ $state == active || $state == inactive ]] || return 1
    for path in "${UFW_FILES[@]}"; do [[ -f $dir$path && ! -L $dir$path ]] || return 1; done
    warn "将替换 UFW 配置，目标状态：$state。恢复的规则可能与当前不同。"
    ufw_access_check || return $?
    ufw_snapshot || return 1
    RECOVER=recover_ufw
    for path in "${UFW_FILES[@]}"; do
        replace_file "$dir$path" "$path" "$(stat -c %a "$dir$path")" || return 1
    done
    ufw_apply_state "$state" || return 1
    commit_files
    ufw status verbose
}
firewall() {
    local action port proto source app number policy level risky=no comment
    local -a args=()
    UFW_FILES=(/etc/default/ufw /etc/ufw/ufw.conf /etc/ufw/{user,user6,before,before6,after,after6}.rules)
    say '1 规则  2 放行端口  3 放行应用  4 限来源放行  5 按编号删除'
    say '6 启用  7 禁用  8 状态  9 默认入站策略  10 日志级别'
    say '11 备份  12 恢复  14 重载  15 重置  16 安装  0 返回'
    ask 'UFW 操作：' action || return 125
    case $action in
        ''|0) return 125 ;;
        16) confirm '使用 APT 安装 UFW' || return 125; apt_install ufw; return $? ;;
    esac
    has ufw || { fail '尚未安装 UFW，请先选 24 → 16。'; return 1; }
    case $action in
        1) ufw status numbered; return $? ;;
        2|4)
            ask '端口或连续范围（如 443 或 8000:8010）：' port || return 125
            valid_ports "$port" || { fail '无效端口或范围。'; return 1; }
            ask '协议 tcp / udp [tcp]：' proto || return 125
            proto=${proto:-tcp}
            [[ $proto == tcp || $proto == udp ]] || return 1
            source=any
            if [[ $action == 4 ]]; then
                ask '来源 IPv4 / IPv6 / CIDR：' source || return 125
                need python3 && valid_address "$source" network || return 1
            fi
            args=(allow proto "$proto" from "$source" to any port "$port")
            ask '规则备注（可留空）：' comment || return 125
            if [[ -n $comment ]]; then
                [[ ${#comment} -le 80 && $comment != *[[:cntrl:]]* && $comment != -* ]] || return 1
                args+=(comment "$comment")
            fi ;;
        3) ufw app list || return 1
           ask '应用配置名（放行所有来源）：' app || return 125
           [[ -n $app && $app != -* && $app != *[[:cntrl:]]* ]] || return 1
           ufw app info "$app" || return 1
           args=(allow from any to any app "$app") ;;
        5) ufw status numbered || return 1
           ask '要删除的规则编号：' number || return 125
           [[ $number =~ ^[1-9][0-9]{0,4}$ ]] || return 1
           risky=yes; args=(--force delete "$number") ;;
        6) risky=yes; args=(--force enable) ;;
        7) warn '禁用后现有服务可能暴露。'; args=(--force disable) ;;
        8) ufw status verbose; return $? ;;
        9) ask '默认入站策略 deny / allow：' policy || return 125
           [[ $policy == deny || $policy == allow ]] || return 1
           risky=yes; args=(default "$policy" incoming) ;;
        10) ask '日志 off / low / medium / high / full：' level || return 125
            case $level in off|low|medium|high|full) args=(logging "$level") ;; *) return 1 ;; esac ;;
        11) ufw_snapshot && commit_files; return $? ;;
        12) ufw_restore; return $? ;;
        14) risky=yes; args=(reload) ;;
        15) confirm_word '重置会清除所有规则并禁用防火墙' RESET || return 125
            args=(--force reset) ;;
        *) fail '无效操作。'; return 1 ;;
    esac
    printf '将执行：ufw'; printf ' %q' "${args[@]}"; printf '\n'
    if [[ $risky == yes ]]; then ufw_access_check || return $?; fi
    confirm '备份后应用此变更' || return 125
    ufw_snapshot || return 1
    RECOVER=recover_ufw
    ufw "${args[@]}" || return 1
    commit_files
    ufw status verbose
}

# ── 联网简测：只解析 JSON 或显示 curl 的测量值 ──
https() {
    curl -q --silent --show-error --proto '=https' --proto-redir '=https' \
        --connect-timeout 6 --max-time 15 --max-redirs 4 "$@"
}
ippure() {
    local result
    result=$(curl -4sL https://my.ippure.com/v1/info | jq '{
  IP: .ip,
  ASN: .asn,
  ISP: .asOrganization,
  Country: .country,
  Risk: .fraudScore,
  Residential: .isResidential,
  Broadcast: .isBroadcast
}') || { fail 'IPPure 请求失败或响应不是 JSON。'; return 1; }
    if ! jq -es 'length == 1 and (.[0].IP | type == "string" and length > 0)' <<< "$result" >/dev/null; then
        fail 'IPPure 未返回出口 IP，请稍后再试。'; return 1
    fi
    printf '%s\n' "$result"
}
ip_info() {
    local family found=0 option
    need curl jq || return 1
    printf '%s\n' '1. IPinfo 归属（IPv4/IPv6）' '2. IPPure 风险（IPv4）' '3. IPQuery 质量（IPv4/IPv6）' '0. 返回' >&2
    ask '选择即向对应服务查询本机出口 IP：' option || return 125
    case $option in
        1) ;;
        2) ippure; return $? ;;
        3) quality_report; return $? ;;
        *) return 125 ;;
    esac
    for family in 4 6; do
        printf 'IPv%s：\n' "$family"
        if https -f "-$family" --max-filesize 65536 https://ipinfo.io/json |
            jq -ea 'select(type=="object" and (.ip | type=="string")) | {ip,org,country,region,city,timezone}'; then
            found=1
        else
            warn "IPv$family 查询不可用，可能没有此协议的出口或服务限流。"
        fi
    done
    (( found ))
}

# 仅查询当前连接出口；字段说明：https://ipquery.io/developers/api
quality_report() {
    local family report found=0
    need curl jq || return 1
    confirm '向 IPQuery 查询本机 IPv4/IPv6 出口和风险标签（使用代理时可能显示代理出口）' || return 125
    for family in 4 6; do
        if report=$(https -f "-$family" --max-filesize 65536 'https://api.ipquery.io/?format=json' |
            jq -ser --arg family "$family" '
                def valid_ip:
                    if type != "string" then false
                    elif $family == "4" then
                        split(".") | length == 4 and all(.[];
                            test("^(0|[1-9][0-9]{0,2})\\z") and (tonumber <= 255))
                    else
                        split("::") as $parts |
                        [ $parts[] | select(. != "") | split(":")[] ] as $groups |
                        ((($parts|length) == 1 and ($groups|length) == 8) or
                         (($parts|length) == 2 and ($groups|length) < 8)) and
                        all($groups[]; test("^[a-fA-F0-9]{1,4}\\z"))
                    end;
                def fieldtext:
                    if type == "string" and length > 0 then
                        gsub("[[:cntrl:]\u2028-\u202e\u2066-\u2069]"; " ")[:96]
                    else "未知" end;
                def flag: if . == true then "是" elif . == false then "否" else "未知" end;
                def score: if type == "number" and . >= 0 and . <= 100 then tostring else "未知" end;
                select(length == 1) | .[0] |
                select(type == "object" and .error == null and (.ip | valid_ip)) |
                "IPv\($family)  \(.ip)",
                "  ASN：\(.isp.asn | fieldtext)",
                "  机构：\(.isp.org | fieldtext)",
                "  运营商：\(.isp.isp | fieldtext)",
                "  地区：\(.location.country | fieldtext) / \(.location.state | fieldtext) / \(.location.city | fieldtext)",
                "  移动网络：\(.risk.is_mobile | flag)",
                "  数据中心：\(.risk.is_datacenter | flag)",
                "  VPN：\(.risk.is_vpn | flag)  代理：\(.risk.is_proxy | flag)",
                "  Tor：\(.risk.is_tor | flag)",
                "  IPQuery 风险分：\(.risk.risk_score | score)"' 2>/dev/null); then
            printf '%s\n' "$report"
            found=1
        else
            warn "IPv$family 未取得有效结果，请检查连通性、代理出口或服务限额。"
        fi
    done
    (( found )) || return 1
    say '以上为单一数据源的判断，未知表示字段缺失或不可用；未命中不等于没有风险。'
}

# Ookla 官方 Linux CLI：https://www.speedtest.net/apps/cli
# 散列针对整个 .tgz；校验通过后只提取顶层 speedtest。
speed_spec() {
    local cpu
    case $1 in
        amd64) cpu=x86_64
               ASSET_SHA=e0ab79b62393c1d8950ac35cbf49385544b7bc515b6d2c354475dbccca055a7d ;;
        arm64) cpu=aarch64
               ASSET_SHA=ef97c6f3c3717744e71ea986452599251c2f66105b84186fe7a364ebcb2279a6 ;;
        *) fail "Speedtest 暂不支持此架构：$1"; return 1 ;;
    esac
    ASSET_URL="https://install.speedtest.net/app/cli/ookla-speedtest-1.3.0-linux-${cpu}.tgz"
}

# 固定内容和 SHA-256，拒绝 HTML 错误页或被替换的发布包。
checksum() { printf '%s  %s\n' "$1" "$2" | sha256sum --check --strict --quiet -; }
fetch_file() {
    local url=$1 file=$2 limit=$3; shift 3
    https -fL --retry 1 --connect-timeout 10 --max-time 240 --max-filesize "$limit" "$@" -o "$file" "$url" && [[ -s $file ]]
}
github_file() {
    local repo=$1 ref=$2 path=$3 file=$4 digest=$5 limit=$6
    if ! fetch_file "https://api.github.com/repos/$repo/contents/$path?ref=$ref" "$file" "$limit" -H 'Accept: application/vnd.github.raw+json'; then
        warn 'GitHub API 不可用，改取同一提交的原始文件。'
        fetch_file "https://raw.githubusercontent.com/$repo/$ref/$path" "$file" "$limit" || return 1
    fi
    checksum "$digest" "$file" || { fail "摘要不符：$path"; return 1; }
}
node_check() {
    local rc dir
    need curl sha256sum unshare chroot mount umount || return 1
    [[ -t 0 ]] || { fail 'NodeQuality 仅可从交互终端启动。'; return 1; }
    warn '外部 NodeQuality 需要 root，会挂载临时系统、下载并执行其他脚本，可能大量消耗流量、调整交换区，并上传测试结果。'
    warn '仅固定并校验入口，后续依赖由第三方控制。'
    confirm_word '接受上述行为并继续' NQ || return 125
    github_file LloydAsp/NodeQuality 50c219cfdae5cd757555ddc4b4bc115cbed18534 NodeQuality.sh "$WORK/nq" \
        a339a6cf3c927a55b7248a82b2eeb32832ea3597470646b990471bbd2e9ba20d 1048576 || return 1
    bash -n "$WORK/nq" || return 1
    dir=$(mktemp -d /var/tmp/snorbo-nq.XXXXXXXX) || return 1
    # 单独挂载命名空间；如果上游清理失败，不递归删除可能仍有挂载的目录。
    (cd "$dir" && unshare --mount --propagation private -- bash "$WORK/nq")
    rc=$?
    rmdir -- "$dir" 2>/dev/null || warn "上游未完全清理，请检查 $dir 及 swap 状态。"
    if (( rc == 1 )); then
        warn '上游正常清理也可能返回 1，无法据此确认成功，请核对输出。'
        return 124
    fi
    return "$rc"
}

install_cli() {
    local name arch=$2 ASSET_URL ASSET_SHA dest
    case $1 in
        8) name=nexttrace
           ASSET_URL=https://github.com/nxtrace/NTrace-core/releases/download/v1.7.7/nexttrace_linux_$arch
           case $arch in
               amd64) ASSET_SHA=69d65ad1dfbbf25e7b59247e2c36bbc522b4f38080fe7813269d57acb72b897e ;;
               arm64) ASSET_SHA=24779f3c79a6d87b46c9b8b8dff5ffb5f6a781404f706f6c7385fa2bb8d50c8f ;;
               *) return 1 ;;
           esac ;;
        9) name=speedtest
           need tar gzip && speed_spec "$arch" || return 1
           warn 'Ookla CLI 仅限符合许可的个人非商业用途。请核对 https://www.speedtest.net/about/eula'
           say '仅安装，不代你同意协议或启动测速。' ;;
        *) return 1 ;;
    esac
    dest=/usr/local/bin/$name
    if [[ -e $dest || -L $dest ]] || has "$name"; then
        fail "已存在 $name，未覆盖。请先核实安装来源。"; return 1
    fi
    say "$ASSET_URL"
    confirm "安装到 $dest" || return 125
    fetch_file "$ASSET_URL" "$WORK/pkg" 33554432 && checksum "$ASSET_SHA" "$WORK/pkg" || return 1
    if [[ $name == speedtest ]]; then
        tar -xOzf "$WORK/pkg" speedtest > "$WORK/exe" || return 1
    else
        mv -- "$WORK/pkg" "$WORK/exe" || return 1
    fi
    [[ -s $WORK/exe ]] && mkdir -p /usr/local/bin && save_path "$dest" &&
        replace_file "$WORK/exe" "$dest" 755 && cmp -s "$WORK/exe" "$dest" || return 1
    commit_files
    say "已安装：$dest"
}

lite_fetch() {
    local arch=$1 a b full path=2027/3x-ui_Lite_v3.13.5/x-ui-linux-$1.tar.xz
    local rev=627266d126e2efa8af39816ae4582dfeebd20a60
    case $arch in
        amd64) a=3a1e210aaf696fab95bcc2ef4d7a97ded9012abfa5f9d36110a99612802d82da
               b=c610a0a8ecc1d76d0060e52d4f2bc5beae4605564b73f50e84538f7c5d7aaede
               full=44288f08afb88eceb9d502b99ba9e0964f29f6ac7b0a3ec221fbae5e473bcd77 ;;
        arm64) a=f9c48b875b8781abc90a0c68543e0f8b84e8416bb782fbfe9af560f6b8cb89ee
               b=24afdc34efd0db83972c143f82f742f3384e84ef8acfec810627d35ff8f1e2f5
               full=17dc5814650a8067a349a49eb200ebdba5a947005742f84df0bdf245b65cac94 ;;
        *) return 1 ;;
    esac
    say '下载并校验 1/2…'
    github_file Snorbo/script-library "$rev" "$path.001" "$WORK/1" "$a" 20000000 || return 1
    say '下载并校验 2/2…'
    github_file Snorbo/script-library "$rev" "$path.002" "$WORK/2" "$b" 20000000 || return 1
    cat "$WORK/1" "$WORK/2" > "$WORK/lite.tar.xz" && checksum "$full" "$WORK/lite.tar.xz"
}

# 只初始化本次新建的 SQLite 库，不把密码放在命令行、日志或进程环境中。
lite_init() (
    local app_dir=$1 db=$2 web_port=$3 base_path=$4
    umask 077
    cd "$app_dir" || return 1
    [[ -d $db && ! -e $db/x-ui.db && ! -L $db/x-ui.db ]] || return 1
    env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 LC_ALL=C.UTF-8 HOME="$db" \
        XUI_DB_FOLDER="$db" XUI_LOG_FOLDER="$WORK" XUI_NODE_TOKEN_KEY_FILE="$db/node_token_key.json" \
        ./x-ui setting -listenIP 127.0.0.1 -port "$web_port" -webBasePath "$base_path" || return 1
    python3 -I - "$db/x-ui.db" "$web_port" "$base_path" > "$WORK/login" <<'INIT'
import bcrypt, secrets, sqlite3, sys
file,port,path=sys.argv[1:]
db=sqlite3.connect('file:'+file+'?mode=rw',uri=True)
with db:
    opts=dict(db.execute('SELECT key,value FROM settings'))
    if (opts.get('webListen'),opts.get('webPort'),opts.get('webBasePath'))!=('127.0.0.1',port,path) or db.execute('SELECT 1 FROM users LIMIT 1').fetchone():
        sys.exit('初始化状态异常，已停止。')
    user='admin_'+secrets.token_hex(4)
    pw=secrets.token_urlsafe(20)
    db.execute('INSERT INTO users(username,password,login_epoch) VALUES (?,?,0)', (user,bcrypt.hashpw(pw.encode(),bcrypt.gensalt()).decode()))
    db.execute("DELETE FROM settings WHERE key IN ('subEnable','subListen')")
    db.executemany('INSERT INTO settings(key,value) VALUES (?,?)',[('subEnable','false'),('subListen','127.0.0.1')])
db.close()
print('账号：'+user+'\n密码：'+pw)
INIT
)

lite_rollback() {
    local dir
    if [[ -n $L_UNIT ]]; then
        [[ $(stat -c %d:%i /etc/systemd/system/x-ui.service) == "$L_UNIT" ]] || return 1
        if [[ -n $L_STARTED ]]; then systemctl disable --now x-ui.service || return 1; fi
        rm -- /etc/systemd/system/x-ui.service && systemctl daemon-reload || return 1
    fi
    for dir in /usr/local/x-ui /etc/x-ui /var/log/x-ui; do
        [[ -n ${L_CREATED[$dir]:-} ]] || continue
        [[ ! -L $dir && $(stat -c %d:%i "$dir") == "${L_CREATED[$dir]}" ]] || return 1
        [[ ! -e $dir.failed.${WORK##*.} && ! -L $dir.failed.${WORK##*.} ]] || return 1
        mv -T -- "$dir" "$dir.failed.${WORK##*.}" || return 1
        warn "已保留本次未完成的文件：$dir.failed.${WORK##*.}"
    done
}
install_lite() {
    local arch=$1 port path p busy unit=/etc/systemd/system/x-ui.service root=/usr/local/x-ui
    require_systemd && need ss python3 tar xz openssl || return 1
    [[ -t 0 && -t 1 ]] || { fail '请在交互终端安装，避免初始密码落入日志。'; return 1; }
    python3 -I -c 'import bcrypt, sqlite3' 2>/dev/null || { fail '需要 python3-bcrypt 和 python3，请先选 23。'; return 1; }
    for p in "$root" /etc/x-ui /var/log/x-ui /etc/{default,sysconfig,conf.d}/x-ui "$unit" "$unit.d" /usr/bin/x-ui /usr/local/bin/x-ui /{run,lib,usr/lib}/systemd/system/x-ui.service{,.d}; do
        if [[ -e $p || -L $p ]]; then fail "发现 $p，当前仅支持全新安装，未覆盖。"; return 1; fi
    done
    [[ $(systemctl show x-ui.service -p LoadState --value) == not-found ]] || { fail '已存在服务或无法确认服务状态。'; return 1; }
    ask '管理端口 [1555]：' port || return 125
    port=${port:-1555}
    if ! valid_port "$port" || [[ $port == 2096 || $port == 11111 || $port == 62789 ]]; then fail '端口无效或为内部保留端口。'; return 1; fi
    for p in "$port" 11111 62789; do
        busy=$(ss -H -lnt "sport = :$p") || return 1
        [[ -z $busy ]] || { fail "TCP $p 已占用。"; return 1; }
    done
    say "Snorbo Lite 3.13.5-1 / Xray 26.12.31 · $arch"
    say '从 Snorbo/script-library 下载。仅本机管理，订阅关闭，无 MTProto 辅助程序。'
    confirm '安装并启用 x-ui.service' || return 125
    lite_fetch "$arch" || return 1
    path=/$(openssl rand -hex 12)/
    [[ $path =~ ^/[a-f0-9]{24}/$ ]] || return 1
    declare -gA L_CREATED=()
    L_STARTED='' L_UNIT='' RECOVER=lite_rollback
    mkdir -p /usr/local || return 1
    for p in "$root" /etc/x-ui /var/log/x-ui; do
        mkdir -m 700 -- "$p" || return 1
        L_CREATED[$p]=$(stat -c %d:%i "$p") || return 1
    done
    tar --no-same-owner --no-same-permissions -xJf "$WORK/lite.tar.xz" -C "$root" --strip-components=1 || return 1
    (cd "$root" && sha256sum --strict --quiet -c MANIFEST.sha256) || return 1
    lite_init "$root" /etc/x-ui "$port" "$path" || return 1
    install -m 644 "$root/x-ui.service.debian" /etc/x-ui/service.tmp || return 1
    ln -T -- /etc/x-ui/service.tmp "$unit" || return 1
    L_UNIT=$(stat -c %d:%i "$unit") || return 1
    rm -- /etc/x-ui/service.tmp || return 1
    systemctl daemon-reload && [[ $(systemctl show x-ui.service -p FragmentPath --value) == "$unit" ]] || return 1
    L_STARTED=yes
    systemctl start x-ui.service || return 1
    local url="http://127.0.0.1:$port$path"
    for _ in {1..30}; do
        if curl -q --noproxy '*' -fs --max-time 2 -o "$WORK/page" "$url" &&
           grep -Fq "window.X_UI_BASE_PATH=\"$path\"" "$WORK/page" && systemctl is-active --quiet x-ui.service &&
           ss -H -lnt 'sport = :62789' | awk '$4=="127.0.0.1:62789" {ok=1} END {exit !ok}'; then
            systemctl enable x-ui.service || return 1
            commit_files
            printf '面板：%s\n在本机另开终端：ssh -N -L %s:127.0.0.1:%s -p SSH端口 用户@服务器\n' "$url" "$port" "$port"
            warn '以下初始凭据仅显示一次，请立即保存并修改密码。'
            cat "$WORK/login"
            return $?
        fi
        sleep 0.5
    done
    fail '未确认面板及 Xray 启动成功。请检查 journalctl -u x-ui.service。'
}
install_app() {
    local arch
    need curl sha256sum dpkg || return 1
    arch=$(dpkg --print-architecture) || return 1
    case $arch in amd64|arm64) ;; *) fail "应用暂不支持架构 $arch。"; return 1 ;; esac
    if [[ $1 == 10 ]]; then install_lite "$arch"; else install_cli "$1" "$arch"; fi
}

# ── 系统更新与引导检查：只检查，不自动修复、清理或重启 ──
sn_space() {
    local mb opts
    opts=$(findmnt -nro OPTIONS -T "$1") || return 1
    [[ ,$opts, == *,rw,* ]] || { fail "$1 未以读写方式挂载。"; return 1; }
    mb=$(df -Pk "$1" | awk 'NR==2 && $4~/^[0-9]+$/ {print int($4/1024)}') || return 1
    [[ $mb =~ ^[0-9]+$ ]] || return 1
    say "$1 可用 ${mb} MiB"
    (( mb >= $2 )) || { fail "$1 余量低于 ${2} MiB。"; return 1; }
}
sn_host_boot() {
    local mounts p v rel count=0 cfg=/boot/grub/grub.cfg referenced=0
    findmnt --verify || return 1
    mounts=$(findmnt -srno TARGET) || { fail '无法读取 fstab 挂载表。'; return 1; }
    for p in /usr /var /boot /boot/efi /efi; do
        if [[ $'\n'$mounts$'\n' == *$'\n'"$p"$'\n'* ]]; then
            findmnt -rn -M "$p" >/dev/null || { fail "未挂载：$p"; return 1; }
            case $p in /boot/efi|/efi) sn_space "$p" 16 || return 1 ;; esac
        fi
    done
    sn_space /boot 200 || return 1
    rel=$(uname -r) || return 1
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
    if [[ -d /boot/grub ]] || has update-grub; then
        grep -Eq '^[[:space:]]*menuentry[[:space:]]' "$cfg" || { fail 'GRUB 配置缺失或无菜单项。'; return 1; }
        (( referenced )) || { fail '未确认 GRUB 引用有效内核及对应 initrd，请人工核实。'; return 1; }
        if has grub-script-check; then grub-script-check "$cfg" || return 1; fi
    else
        warn '非 GRUB 环境，请人工核实引导项。'
    fi
    say "内核与 initrd 文件配对：$count 组。"
}
boot_check() {
    local audit bad=0
    need dpkg apt-get findmnt df awk || return 1
    audit=$(dpkg --audit) || return 1
    if [[ -n $audit ]]; then warn "$audit"; bad=1; fi
    apt-get -s check || bad=1
    sn_space / 512 || bad=1
    sn_space /var 512 || bad=1
    if [[ -e /etc/nologin || -e /run/nologin ]]; then warn '检测到 nologin，可能阻止远程登录。'; bad=1; fi
    if [[ -e /.dockerenv || -e /run/.containerenv || -e /run/systemd/container ]] ||
       { has systemd-detect-virt && systemd-detect-virt --quiet --container; }; then
        warn '容器或 WSL：仅检查用户空间，宿主机引导未检查。'
    else
        sn_host_boot || bad=1
    fi
    if [[ -e /run/reboot-required ]]; then warn '系统请求重启；请另行安排。'; fi
    (( !bad )) || { fail '检查未通过或不完整，请勿直接重启。'; return 1; }
    say '已检查项未发现阻断问题；不保证能引导，请保留控制台。'
}

# 拦截指向其他代号的官方源（包括 stable 别名已切到下一代的情形）。
sn_check_suites() {
    local code id
    code=$(os_value VERSION_CODENAME) || return 1
    id=$(os_value ID) || return 1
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
system_update() {
    local p
    local -a args=(--no-remove --with-new-pkgs upgrade)
    need apt-cache tee cmp || return 1
    boot_check || return 1
    warn '仅更新当前发行版，允许新增依赖，禁止移除软件包。请确认已有主机快照及控制台。'
    confirm '刷新 APT 索引并模拟升级' || return 125
    apt_refresh || { fail '索引未完全刷新，停止升级。'; return 1; }
    sn_check_suites || { fail '官方源代号与系统不一致或无法确认。'; return 1; }
    apt-get -s "${args[@]}" | tee "$WORK/plan" || return 1
    if grep -Eq '^(Remv|Purg) ' "$WORK/plan"; then fail '拒绝执行含删除操作的计划。'; return 1; fi
    if ! grep -Eq '^(Inst|Conf) ' "$WORK/plan"; then say '本次没有可执行的升级，可能有保留包。'; return 0; fi
    confirm '服务可能重启。确认按预览执行升级，并复核 APT 最终提示' || return 125
    backup_dir || return 1
    for p in /etc/apt /etc/fstab /etc/default/grub /boot/grub/grub.cfg /etc/ssh/sshd_config /etc/ssh/sshd_config.d; do
        if [[ -e $p ]]; then cp -a --parents -- "$p" "$BACKUP/" || return 1; fi
    done
    if ! apt-get -s "${args[@]}" | cmp -s "$WORK/plan" -; then
        fail '模拟失败或计划发生变化，请重新预览。'; return 1
    fi
    if ! apt-get "${args[@]}"; then
        fail '升级中断，可能已部分安装。请先核实包状态，勿重启。'
        boot_check; return 1
    fi
    boot_check
}

# 本机信息，不向外部服务查询地址。
system_info() {
    printf '%s · %s\n%s · %s\n' "$(uname -n)" "$(os_value PRETTY_NAME)" "$(uname -rm)" "$(date '+%F %T %Z')"
    awk 'NR==1{printf "运行 %d天 %d时 %d分\n",$1/86400,$1/3600%24,$1/60%60}' /proc/uptime
    awk -F ': ' '/^model name|^Hardware/{print "CPU：" $2; exit}' /proc/cpuinfo
    printf '可用核心：%s\n' "$(nproc)"
    awk '{print "负载：",$1,$2,$3}' /proc/loadavg
    awk '/^MemTotal:/ {m=$2} /^MemAvailable:/ {a=$2} /^SwapTotal:/ {s=$2} /^SwapFree:/ {f=$2}
        END {printf "内存：%.0f / %.0f MiB\n交换：%.0f / %.0f MiB\n",(m-a)/1024,m/1024,(s-f)/1024,s/1024}' /proc/meminfo
    df -hP / | awk 'NR==2{print "根分区：",$3,"/",$2,$5}'
    awk 'NR>2 && $1!="lo:" {rx+=$2; tx+=$10} END {printf "非回环接口合计 (GiB)\n接收 %.2f  发送 %.2f\n",rx/2^30,tx/2^30}' /proc/net/dev
    if has ip; then ip -o addr show scope global | awk '{print $2, $4}'; fi
    if [[ -r /etc/resolv.conf ]]; then awk '$1=="nameserver" {print "DNS：" $2}' /etc/resolv.conf; fi
    if [[ -r /proc/sys/net/ipv4/tcp_congestion_control ]]; then
        printf 'TCP：%s\n' "$(</proc/sys/net/ipv4/tcp_congestion_control)"
    fi
}

system_clean() {
    local action days
    say '1 过期 APT 缓存  2 全部 APT 缓存'
    say '3 旧归档日志     0 返回'
    ask '选择：' action || return 125
    case $action in
        1|2)
            need apt-get || return 1
            du -sh /var/cache/apt/archives || return 1
            if [[ $action == 1 ]]; then
                confirm '仅清理不可再下载的包缓存' || return 125
                apt-get autoclean
            else
                confirm '清空已下载的 APT 包缓存' || return 125
                apt-get clean
            fi ;;
        3) need journalctl && journalctl --disk-usage || return 1
           ask '保留天数 [30]：' days || return 125
           days=${days:-30}
           [[ $days =~ ^[1-9][0-9]{0,3}$ ]] || { fail '天数须为 1–9999。'; return 1; }
           confirm "删除超过 $days 天的归档 journal 日志" || return 125
           journalctl --vacuum-time="${days}d" ;;
        *) return 125 ;;
    esac
}

swap_live() { awk -v p="$1" '$1==p {seen=1} END {exit !seen}' /proc/swaps; }
swap_reload() { if [[ -d /run/systemd/system ]]; then systemctl daemon-reload; fi; }
# EXIT 先恢复 fstab；其余状态使用操作子进程的全局变量。
recover_swap() {
    if [[ -n $SW_OLD ]] && ! swap_live "$SW_OLD"; then swapon "$SW_OLD" || return 1; fi
    awk -v p="$SW_NEW" '$1==p {exit 1}' /etc/fstab || return 1
    if swap_live "$SW_NEW"; then swapoff "$SW_NEW" || return 1; fi
    rm -f -- "$SW_NEW" && swap_reload
}
swap_setup() {
    local mb free row uuid mode suffix='none swap sw,nofail 0 0 # SNORBO-SWAP:'
    need swapon swapoff mkswap blkid findmnt || return 1
    swapon --show=NAME,SIZE,USED || return 1
    say '仅设置菜单专用 swap；不动其他交换区。'
    ask '容量 MiB（64–131072，空返回）：' mb || return 125
    [[ -n $mb ]] || return 125
    if [[ ! $mb =~ ^[1-9][0-9]{1,5}$ ]] || (( mb<64 || mb>131072 )); then fail '容量无效。'; return 1; fi
    case $(findmnt -n -o FSTYPE -T /) in ext[34]|xfs) ;; *) fail '仅支持 ext3/4、XFS。'; return 1 ;; esac
    free=$(df -Pk / | awk 'NR==2 {print $4}') || return 1
    if [[ ! $free =~ ^[0-9]+$ ]] || (( free < (mb+512)*1024 )); then fail '需额外保留 512 MiB。'; return 1; fi
    [[ -f /etc/fstab && ! -L /etc/fstab ]] || return 1
    cp -- /etc/fstab "$WORK/original" || return 1
    mode=$(stat -c %a /etc/fstab) || return 1
    row=$(awk '$1~/^\/snorbo-swap\./ || /# SNORBO-SWAP:/ {print}' "$WORK/original") || return 1
    SW_OLD=${row%% *}
    if [[ -n $row ]]; then
        [[ $SW_OLD =~ ^/snorbo-swap\.[A-Za-z0-9]{8}$ && -f $SW_OLD && ! -L $SW_OLD && $(stat -c %u:%a:%h "$SW_OLD") == 0:600:1 ]] || return 1
        uuid=$(blkid -p -s UUID -o value "$SW_OLD") || return 1
        if [[ -z $uuid || $row != "$SW_OLD $suffix$uuid" ]] || ! swap_live "$SW_OLD"; then
            fail '交换文件标识不符或未启用，拒绝接管。'; return 1
        fi
    fi
    confirm "新建 $mb MiB 并更新 fstab${SW_OLD:+，替换 $SW_OLD}" || return 125
    SW_NEW=$(mktemp /snorbo-swap.XXXXXXXX) || return 1
    RECOVER=recover_swap
    dd if=/dev/zero of="$SW_NEW" bs=1M count="$mb" conv=fsync status=none && mkswap "$SW_NEW" || return 1
    uuid=$(blkid -p -s UUID -o value "$SW_NEW") || return 1
    [[ -n $uuid ]] || return 1
    swapon "$SW_NEW" && swap_live "$SW_NEW" || return 1
    awk -v old="$row" 'old=="" || $0!=old' "$WORK/original" > "$WORK/fstab" || return 1
    printf '%s %s%s\n' "$SW_NEW" "$suffix" "$uuid" >> "$WORK/fstab" || return 1
    findmnt --verify --tab-file "$WORK/fstab" || return 1
    cmp -s /etc/fstab "$WORK/original" || { fail 'fstab 已被其他进程修改。'; return 1; }
    save_path /etc/fstab || return 1
    replace_file "$WORK/fstab" /etc/fstab "$mode" && swap_reload || return 1
    if [[ -n $SW_OLD ]]; then swapoff "$SW_OLD" || return 1; fi
    commit_files
    if [[ -n $SW_OLD ]]; then rm -- "$SW_OLD" || warn "旧文件未删除：$SW_OLD"; fi
    swapon --show=NAME,SIZE,USED
}

# ── SSH 终端菜单；直接内置原版 SNORBO，窄屏改用小字形 ──
print_logo() {
    local width=${1:-40} rows=${2:-5} line
    local -a art
    if (( rows < 5 || width < 23 )); then
        art=('S N O R B O')
    elif (( width < 36 )); then
        art=('SSS N N OOO RR  BB  OOO'
             'S   NNN O O R R B B O O'
             'SSS NNN O O RR  BB  O O'
             '  S NNN O O R R B B O O'
             'SSS N N OOO R R BB  OOO')
    else
        art=('  SSS  N   N  OOO  RRRR  BBB   OOO'
             ' S     NN  N O   O R   R B   B O   O'
             '  SSS  N N N O   O RRRR  BBBB  O   O'
             '     S N  NN O   O R R   B   B O   O'
             '  SSS  N   N  OOO  R  R  BBBB   OOO')
    fi
    local size=${#art[0]}
    if (( ${#art[@]} > 1 )); then size=${#art[1]}; fi
    for line in "${art[@]}"; do
        printf '%*s%s\n' "$(((width-size)/2))" '' "$line"
    done
}
show_menu() {
    local w=${COLUMNS:-80} h=${LINES:-32} dims='' accent='' reset=''
    if [[ -t 1 ]]; then
        { dims=$(stty size 2>/dev/null <&3) || dims=''; } 3>&1
        if [[ $dims =~ ^([1-9][0-9]*)[[:space:]]+([1-9][0-9]*)$ ]]; then
            h=${BASH_REMATCH[1]} w=${BASH_REMATCH[2]}
        fi
        if [[ ${TERM:-} != dumb && ! ${NO_COLOR+x} ]]; then
            accent=$'\033[1;36m' reset=$'\033[0m'
        fi
    fi
    [[ $w =~ ^[1-9][0-9]{0,3}$ ]] || w=80
    [[ $h =~ ^[1-9][0-9]{0,3}$ ]] || h=32
    local -a left=(
        '[SSH 配置]' ' 1. SSH 端口' ' 2. SSH 公钥'
        '[检测与网络]' ' 3. IPQS 本机解析' ' 4. 释放/恢复 53'
        ' 5. IP 质量检测 内置' ' 7. NodeQuality 外部'
        '[安装应用]' ' 8. NextTrace' ' 9. Speedtest' '10. 3x-ui Lite'
    ) right=(
        '[系统维护]' '15. 系统更新' '17. 系统信息' '18. 系统清理' '19. 虚拟内存 Swap'
        '[额外选项]' '21. 安装/更新 z' '22. 移除 z' '23. 安装基础包'
        '24. UFW 防火墙' '25. 引导健康检查' '99. 端口备忘'
    )
    local i s t cells split=0 count=12
    if (( w < 24 || (w < 42 && h < 22) )); then
        left=(' 1. SSH端口' ' 2. SSH公钥' ' 3. IPQS' ' 4. DNS 53' ' 5. IP质量'
              ' 7. Node*' ' 8. NTrace' ' 9. 测速' '10. 3x-ui' '15. 更新')
        right=('17. 信息' '18. 清理' '19. Swap' '21. 安装z' '22. 移除z'
               '23. 基础包' '24. UFW' '25. 引导' '99. 端口' ' 0. 退出')
        count=10
        if (( w < 24 )); then
            left+=("${right[@]}"); right=(); count=20
        else
            split=$((w/2))
        fi
    elif (( w < 42 )); then
        left+=("${right[@]}"); right=(); count=${#left[@]}
    else
        (( w > 80 )) && w=80
        split=$((w/2+1))
    fi
    printf '%s' "$accent"
    print_logo "$w" "$((h-count-2))"
    printf '%s' "$reset"
    for ((i=0;i<count;i++)); do
        s=${left[i]} t=${right[i]:-}
        if (( !split && h < 27 )) && [[ $s == '['* ]]; then continue; fi
        # 菜单只用 ASCII 和全宽中文，填充按终端列而不是字符数计算。
        cells=${s//[! -~]/xx}
        [[ $s == '['* ]] && s=$accent$s$reset
        [[ $t == '['* ]] && t=$accent$t$reset
        printf '%s' "$s"
        if (( split )); then printf '%*s%s' "$((split-${#cells}))" '' "$t"; fi
        printf '\n'
    done
    if (( count == 10 || count == 20 )); then
        printf ' * 外部检测\n'
    else
        printf ' 0. 退出\n'
    fi
}
choice_prompt() { printf '请选择: '; }

run_item() (
    set -uo pipefail
    umask 022
    WORK='' BACKUP='' RECOVER=''
    SAVED=()
    trap 'finish_item "$?"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    case $1 in
        5|17|99) ;;
        25) require_admin || return 1 ;;
        1|2|3|4|7|8|9|10|15|18|19|21|22|23|24)
            require_admin && need flock || return 1
            exec 9>>/run/snorbo-menu.lock || return 1
            flock -n 9 || { fail '另一个菜单正在修改配置。'; return 1; }
            WORK=$(mktemp -d /tmp/snorbo.XXXXXXXX) || return 1 ;;
        *) fail '无效选项。'; return 2 ;;
    esac
    case $1 in
        1) ssh_ports ;;
        2) ssh_keys ;;
        3) hosts_toggle ;;
        4) dns_setup ;;
        5) ip_info ;;
        7) node_check ;;
        8|9|10) install_app "$1" ;;
        15) system_update ;;
        17) system_info ;;
        18) system_clean ;;
        19) swap_setup ;;
        21|22) shortcut "$1" ;;
        23) base_packages ;;
        24) firewall ;;
        25) boot_check ;;
        99) port_notes ;;
    esac
)
draw_menu() {
    if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then printf '\033[H\033[2J'; fi
    show_menu
    choice_prompt >&2
}
menu_read() {
    local resize=0 status
    if [[ ! -t 0 || ! -t 1 ]]; then draw_menu; IFS= read -r choice; return $?; fi
    trap 'resize=1' WINCH
    draw_menu
    while :; do
        # Bash 可能把 WINCH 延迟到 read 返回；定时唤醒以便手机旋转后重排。
        if IFS= read -r -t 1 choice; then status=0; break; else status=$?; fi
        if (( status <= 128 )); then break; fi
        if (( resize )); then resize=0; draw_menu; fi
    done
    trap - WINCH
    return "$status"
}
main() {
    set -uo pipefail
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/sbin:/usr/local/bin
    unset TAR_OPTIONS XZ_OPT XZ_DEFAULTS GZIP CDPATH
    local choice rc
    (( $# <= 1 )) || { fail '一次请使用一个选项，见 --help。'; return 2; }
    case ${1:-} in
        --help|-h)
            say '用法：bash menu.sh [--list | --info | --boot-check | --help]'
            say '只读信息无需 root；管理操作请使用 sudo bash menu.sh。'
            say '平台：Debian / Ubuntu；应用安装仅限 amd64、arm64。缺少依赖可用 23。'
            say '5：IPinfo、IPPure、IPQuery；7：外部 NodeQuality，会下载其他脚本并上传结果。'
            say '10：仅全新安装 Lite，默认只监听本机，关闭订阅。15：仅当前发行版，不自动删除或重启。'
            say '配置备份位于 /var/backups/snorbo.*。操作前请保留控制台和系统快照。'
            return 0 ;;
        --list) show_menu; return 0 ;;
        --info) run_item 17; return $? ;;
        --boot-check) run_item 25; return $? ;;
        '') ;;
        *) fail '未知参数，请使用 --help。'; return 2 ;;
    esac
    if [[ -t 0 && -t 1 ]]; then trap 'exit 130' INT; fi
    while :; do
        menu_read || { printf '\n'; return 0; }
        case $choice in 0) return 0 ;; '') continue ;; esac
        run_item "$choice"
        rc=$?
        case $rc in
            0) say '本项完成。' ;;
            124) warn '执行结果未确认，请核对上方输出。' ;;
            125) say '已取消。' ;;
            *) warn "本项未完成（状态 $rc），请核对上方输出。" ;;
        esac
        ask '按回车返回菜单…' choice || return 0
    done
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
