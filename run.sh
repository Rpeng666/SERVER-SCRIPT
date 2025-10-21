#!/usr/bin/env bash
# Ubuntu Server Bootstrap Menu (参考 v2ray 一键脚本风格)
set -Eeuo pipefail

# ========= 彩色输出 =========
Green="\033[32m"
Red="\033[31m"
Yellow="\033[33m"
Blue="\033[36m"
Plain="\033[0m"

info()  { echo -e "${Green}[信息]${Plain} $*"; }
warn()  { echo -e "${Yellow}[警告]${Plain} $*"; }
error() { echo -e "${Red}[错误]${Plain} $*"; }

pause() {
  read -rp $'\033[36m按回车返回菜单...\033[0m' _
}

ask_yes_no() {
  local prompt="$1"
  local default="${2:-y}"
  local options
  if [[ "$default" =~ ^([Yy]|[Yy][Ee][Ss])$ ]]; then
    options="Y/n"
    default="y"
  else
    options="y/N"
    default="n"
  fi
  read -rp "$(echo -e "${Yellow}${prompt}${Plain} [${options}]: ")" reply
  reply="${reply:-$default}"
  if [[ "$reply" =~ ^([Yy]|[Yy][Ee][Ss])$ ]]; then
    echo true
  else
    echo false
  fi
}

prompt_value() {
  local prompt="$1"
  local default="$2"
  read -rp "$(echo -e "${Yellow}${prompt}${Plain} [默认: ${default}]: ")" value
  if [[ -z "$value" ]]; then
    echo "$default"
  else
    echo "$value"
  fi
}

format_bool() {
  if [[ "$1" == true ]]; then
    printf "${Green}启用${Plain}"
  else
    printf "${Yellow}禁用${Plain}"
  fi
}

bool_default() {
  [[ "$1" == true ]] && echo "y" || echo "n"
}

# ========= 默认配置 =========
NEW_HOSTNAME="my-ubuntu-host"
NEW_USER="my_admin_user"
NEW_USER_SHELL="/bin/bash"
SSH_PUBLIC_KEY="ssh-ed25519 AAAA...填入真实公钥"
SSH_PORT="2222"
TIMEZONE="Asia/Shanghai"
APT_MIRROR_CN="https://mirrors.aliyun.com/ubuntu"
COMMON_PACKAGES=(curl wget git vim ca-certificates htop net-tools jq ufw)
EXTRA_PACKAGES=(build-essential unzip zip)

ENABLE_APT_MIRROR_SWITCH=true
ENABLE_APT_UPDATE_AND_UPGRADE=true
ENABLE_APT_AUTOCLEAN=true
ENABLE_CREATE_ADMIN_USER=true
ENABLE_USER_HARDENING=true
ENABLE_SSH_HARDENING=true
ENABLE_FIREWALL=true
ENABLE_FAIL2BAN=true
ENABLE_DOCKER=false
ENABLE_WIREGUARD=true
ENABLE_TIMEZONE_SYNC=true
ENABLE_HOSTNAME_UPDATE=true

TIMESTAMP="$(date +"%Y%m%d-%H%M%S")"
BACKUP_ROOT="/root/server-bootstrap-backups/${TIMESTAMP}"
DEBIAN_FRONTEND="noninteractive"

# ========= 公用函数 =========
require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    error "必须以 root（或 sudo）执行此脚本。"
    exit 1
  fi
}

ensure_command() {
  command -v "$1" >/dev/null 2>&1
}

ensure_packages() {
  local packages=("$@")
  (( ${#packages[@]} == 0 )) && return 0
  if ! ls /var/lib/apt/lists/* >/dev/null 2>&1; then
    info "APT 缓存为空，正在执行 apt-get update..."
    apt-get update
  fi
  apt-get install -y "${packages[@]}"
}

backup_file() {
  local src="$1"
  [[ -e "$src" ]] || return 0
  mkdir -p "$BACKUP_ROOT$(dirname "$src")"
  cp -a "$src" "$BACKUP_ROOT$src"
}

update_and_upgrade() {
  info "刷新软件源并执行系统升级..."
  apt-get update
  apt-get dist-upgrade -y
}

apt_cleanups() {
  info "执行 apt 自动清理..."
  apt-get autoremove -y
  apt-get autoclean -y
}

install_common_packages() {
  local packages=("${COMMON_PACKAGES[@]}")
  info "安装常用软件包: ${packages[*]}"
  ensure_packages "${packages[@]}"
  if (( ${#EXTRA_PACKAGES[@]} )); then
    info "安装额外软件包: ${EXTRA_PACKAGES[*]}"
    ensure_packages "${EXTRA_PACKAGES[@]}"
  fi
}

switch_to_cn_mirror() {
  info "切换 APT 源至 ${APT_MIRROR_CN}"
  ensure_packages lsb-release
  local codename
  codename="$(lsb_release -cs)"
  backup_file /etc/apt/sources.list
  cat <<EOF >/etc/apt/sources.list
deb ${APT_MIRROR_CN} ${codename} main restricted universe multiverse
deb ${APT_MIRROR_CN} ${codename}-updates main restricted universe multiverse
deb ${APT_MIRROR_CN} ${codename}-backports main restricted universe multiverse
deb ${APT_MIRROR_CN} ${codename}-security main restricted universe multiverse
EOF
  apt-get update
  info "APT 源切换完成。"
}

create_admin_user() {
  if id -u "$NEW_USER" >/dev/null 2>&1; then
    info "用户 ${NEW_USER} 已存在，将更新其配置。"
  else
    info "创建管理员用户 ${NEW_USER}"
    adduser --disabled-password --gecos "" "$NEW_USER"
  fi

  info "将 ${NEW_USER} 加入 sudo 组"
  usermod -aG sudo "$NEW_USER"

  if [[ -n "$NEW_USER_SHELL" ]]; then
    chsh -s "$NEW_USER_SHELL" "$NEW_USER" || warn "设置默认 shell 失败。"
  fi

  local home_dir="/home/${NEW_USER}"
  mkdir -p "$home_dir"
  chown "$NEW_USER:$NEW_USER" "$home_dir"
}

configure_ssh_key() {
  if ! id -u "$NEW_USER" >/dev/null 2>&1; then
    error "用户 ${NEW_USER} 不存在，请先创建再写入公钥。"
    return 1
  fi

  if [[ -z "$SSH_PUBLIC_KEY" || "$SSH_PUBLIC_KEY" =~ AAAA...填入真实公钥 ]]; then
    error "SSH_PUBLIC_KEY 仍为占位符或为空，请先在配置中填写真实公钥。"
    return 1
  fi

  local home_dir="/home/${NEW_USER}"
  local ssh_dir="${home_dir}/.ssh"
  local auth_file="${ssh_dir}/authorized_keys"

  mkdir -p "$ssh_dir"
  chmod 700 "$ssh_dir"
  touch "$auth_file"

  if grep -qxF "$SSH_PUBLIC_KEY" "$auth_file" 2>/dev/null; then
    info "authorized_keys 中已存在该公钥，跳过写入。"
  else
    echo "$SSH_PUBLIC_KEY" >>"$auth_file"
    info "公钥已写入 ${auth_file}"
  fi

  chmod 600 "$auth_file"
  chown -R "$NEW_USER:$NEW_USER" "$ssh_dir"

  info "锁定 ${NEW_USER} 密码，强制使用公钥登录。"
  passwd -l "$NEW_USER"
}

configure_hostname() {
  info "设置主机名为 ${NEW_HOSTNAME}"
  backup_file /etc/hostname
  hostnamectl set-hostname "$NEW_HOSTNAME"
}

configure_timezone() {
  info "设置系统时区为 ${TIMEZONE}"
  timedatectl set-timezone "$TIMEZONE"
  timedatectl set-ntp true
}

configure_ssh() {
  ensure_packages openssh-server
  backup_file /etc/ssh/sshd_config
  mkdir -p /etc/ssh/sshd_config.d

  local snippet="/etc/ssh/sshd_config.d/99-hardening.conf"
  local allow_users_line=""
  if id -u "$NEW_USER" >/dev/null 2>&1; then
    allow_users_line="AllowUsers ${NEW_USER}"
  else
    warn "用户 ${NEW_USER} 不存在，不会限制 AllowUsers。"
  fi

  cat <<EOF >"$snippet"
Port ${SSH_PORT}
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
UseDNS no
ClientAliveInterval 300
ClientAliveCountMax 2
${allow_users_line}
EOF

  if ! sshd -t; then
    error "sshd 配置检测失败，已保留备份于 ${BACKUP_ROOT}/etc/ssh"
    return 1
  fi

  systemctl reload ssh
  info "SSH 服务已重新加载，新端口：${SSH_PORT}"
}

configure_firewall() {
  ensure_packages ufw
  info "配置 UFW 防火墙规则"
  ufw --force reset
  ufw default deny incoming
  ufw default allow outgoing
  ufw allow "${SSH_PORT}"/tcp
  ufw allow http
  ufw allow https
  ufw --force enable
  ufw status verbose
}

configure_fail2ban() {
  ensure_packages fail2ban
  backup_file /etc/fail2ban/jail.local
  cat <<'EOF' >/etc/fail2ban/jail.local
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5
backend = systemd

[sshd]
enabled = true
port    = ssh
EOF

  systemctl enable --now fail2ban
  if systemctl is-active --quiet fail2ban; then
    info "Fail2ban 已启动并保护 SSH。"
  else
    warn "Fail2ban 未能启动，请检查日志。"
  fi
}

install_docker_engine() {
  info "安装 Docker Engine"
  ensure_packages ca-certificates curl gnupg
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg

  ensure_packages lsb-release
  local codename
  codename="$(lsb_release -cs)"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${codename} stable" >/etc/apt/sources.list.d/docker.list

  apt-get update
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker
  usermod -aG docker "$NEW_USER" || warn "将 ${NEW_USER} 加入 docker 组失败，请手动处理。"
  info "Docker 安装完成。"
}

install_wireguard_stack() {
  info "安装 WireGuard (梯子示例)"
  ensure_packages wireguard wireguard-tools resolvconf
  mkdir -p /etc/wireguard

  local sample_conf="/etc/wireguard/wg0.conf.sample"
  if [[ ! -f "$sample_conf" ]]; then
    cat <<'EOF' >"$sample_conf"
# 将本文件复制为 /etc/wireguard/wg0.conf 并填入真实密钥与地址后执行:
#   systemctl enable --now wg-quick@wg0
[Interface]
Address = 10.8.0.2/32
PrivateKey = <CLIENT_PRIVATE_KEY>
DNS = 1.1.1.1

[Peer]
PublicKey = <SERVER_PUBLIC_KEY>
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = vpn.example.com:51820
PersistentKeepalive = 25
EOF
    chmod 600 "$sample_conf"
  fi

  warn "WireGuard 已安装。请编辑 /etc/wireguard/wg0.conf 后再启动服务。"
}

apply_host_and_time() {
  configure_hostname
  configure_timezone
}

run_update_and_packages() {
  update_and_upgrade
  install_common_packages
  [[ "$ENABLE_APT_AUTOCLEAN" == true ]] && apt_cleanups
}

run_full_setup() {
  info "开始执行一键初始化..."

  if [[ "$ENABLE_APT_MIRROR_SWITCH" == true ]]; then
    switch_to_cn_mirror
  else
    warn "跳过 APT 镜像切换 (已禁用)。"
  fi

  if [[ "$ENABLE_APT_UPDATE_AND_UPGRADE" == true ]]; then
    update_and_upgrade
  else
    warn "跳过系统升级 (已禁用)。"
  fi

  install_common_packages

  if [[ "$ENABLE_CREATE_ADMIN_USER" == true ]]; then
    create_admin_user
  else
    warn "未启用管理员用户创建。"
  fi

  if [[ "$ENABLE_USER_HARDENING" == true ]]; then
    configure_ssh_key
  else
    warn "跳过 SSH 公钥写入与密码锁定。"
  fi

  if [[ "$ENABLE_HOSTNAME_UPDATE" == true ]]; then
    configure_hostname
  else
    warn "跳过主机名设置。"
  fi

  if [[ "$ENABLE_TIMEZONE_SYNC" == true ]]; then
    configure_timezone
  else
    warn "跳过时区同步。"
  fi

  if [[ "$ENABLE_SSH_HARDENING" == true ]]; then
    configure_ssh
  else
    warn "未开启 SSH 加固。"
  fi

  if [[ "$ENABLE_FIREWALL" == true ]]; then
    configure_firewall
  else
    warn "未启用 UFW 防火墙配置。"
  fi

  if [[ "$ENABLE_FAIL2BAN" == true ]]; then
    configure_fail2ban
  else
    warn "未安装 Fail2ban。"
  fi

  if [[ "$ENABLE_DOCKER" == true ]]; then
    install_docker_engine
  else
    warn "Docker 模块未启用。"
  fi

  if [[ "$ENABLE_WIREGUARD" == true ]]; then
    install_wireguard_stack
  else
    warn "WireGuard 模块未启用。"
  fi

  if [[ "$ENABLE_APT_AUTOCLEAN" == true ]]; then
    apt_cleanups
  fi

  info "一键初始化完成！配置备份目录：${BACKUP_ROOT}"
}

configure_settings() {
  NEW_HOSTNAME="$(prompt_value "请输入主机名" "$NEW_HOSTNAME")"
  NEW_USER="$(prompt_value "请输入管理员用户名" "$NEW_USER")"
  NEW_USER_SHELL="$(prompt_value "请输入默认 Shell" "$NEW_USER_SHELL")"
  SSH_PUBLIC_KEY="$(prompt_value "请输入 SSH 公钥" "$SSH_PUBLIC_KEY")"
  SSH_PORT="$(prompt_value "请输入 SSH 端口" "$SSH_PORT")"
  TIMEZONE="$(prompt_value "请输入系统时区" "$TIMEZONE")"
  APT_MIRROR_CN="$(prompt_value "请输入 APT 国内镜像地址" "$APT_MIRROR_CN")"

  ENABLE_APT_MIRROR_SWITCH="$(ask_yes_no "是否切换国内镜像源" "$(bool_default "$ENABLE_APT_MIRROR_SWITCH")")"
  ENABLE_APT_UPDATE_AND_UPGRADE="$(ask_yes_no "是否执行 apt update 升级" "$(bool_default "$ENABLE_APT_UPDATE_AND_UPGRADE")")"
  ENABLE_APT_AUTOCLEAN="$(ask_yes_no "是否执行 apt autoclean" "$(bool_default "$ENABLE_APT_AUTOCLEAN")")"
  ENABLE_CREATE_ADMIN_USER="$(ask_yes_no "是否创建/更新管理员用户" "$(bool_default "$ENABLE_CREATE_ADMIN_USER")")"
  ENABLE_USER_HARDENING="$(ask_yes_no "是否启用用户加固 (写入公钥+锁定密码)" "$(bool_default "$ENABLE_USER_HARDENING")")"
  ENABLE_SSH_HARDENING="$(ask_yes_no "是否启用 SSH 加固" "$(bool_default "$ENABLE_SSH_HARDENING")")"
  ENABLE_FIREWALL="$(ask_yes_no "是否配置 UFW 防火墙" "$(bool_default "$ENABLE_FIREWALL")")"
  ENABLE_FAIL2BAN="$(ask_yes_no "是否启用 Fail2ban" "$(bool_default "$ENABLE_FAIL2BAN")")"
  ENABLE_DOCKER="$(ask_yes_no "是否安装 Docker" "$(bool_default "$ENABLE_DOCKER")")"
  ENABLE_WIREGUARD="$(ask_yes_no "是否安装 WireGuard" "$(bool_default "$ENABLE_WIREGUARD")")"
  ENABLE_TIMEZONE_SYNC="$(ask_yes_no "是否设置时区并开启 NTP" "$(bool_default "$ENABLE_TIMEZONE_SYNC")")"
  ENABLE_HOSTNAME_UPDATE="$(ask_yes_no "是否更新主机名" "$(bool_default "$ENABLE_HOSTNAME_UPDATE")")"

  info "配置已更新。"
  pause
}

show_current_config() {
  clear
  echo -e "${Blue}========== 当前配置 ==========${Plain}"
  printf " 主机名: %s\n" "$NEW_HOSTNAME"
  printf " 管理员用户: %s (Shell: %s)\n" "$NEW_USER" "$NEW_USER_SHELL"
  printf " SSH 公钥: %s\n" "$SSH_PUBLIC_KEY"
  printf " SSH 端口: %s\n" "$SSH_PORT"
  printf " 时区: %s\n" "$TIMEZONE"
  printf " APT 国内源: %s\n" "$APT_MIRROR_CN"
  printf " 常用软件包: %s\n" "${COMMON_PACKAGES[*]}"
  printf " 额外软件包: %s\n" "${EXTRA_PACKAGES[*]}"
  printf " 切换国内源: %s\n" "$(format_bool "$ENABLE_APT_MIRROR_SWITCH")"
  printf " 系统升级: %s\n" "$(format_bool "$ENABLE_APT_UPDATE_AND_UPGRADE")"
  printf " APT 清理: %s\n" "$(format_bool "$ENABLE_APT_AUTOCLEAN")"
  printf " 创建管理员用户: %s\n" "$(format_bool "$ENABLE_CREATE_ADMIN_USER")"
  printf " 用户加固: %s\n" "$(format_bool "$ENABLE_USER_HARDENING")"
  printf " SSH 加固: %s\n" "$(format_bool "$ENABLE_SSH_HARDENING")"
  printf " 防火墙: %s\n" "$(format_bool "$ENABLE_FIREWALL")"
  printf " Fail2ban: %s\n" "$(format_bool "$ENABLE_FAIL2BAN")"
  printf " Docker: %s\n" "$(format_bool "$ENABLE_DOCKER")"
  printf " WireGuard: %s\n" "$(format_bool "$ENABLE_WIREGUARD")"
  printf " 时区同步: %s\n" "$(format_bool "$ENABLE_TIMEZONE_SYNC")"
  printf " 主机名更新: %s\n" "$(format_bool "$ENABLE_HOSTNAME_UPDATE")"
  printf " 备份目录: %s\n" "$BACKUP_ROOT"
  echo -e "${Blue}================================${Plain}"
  pause
}

run_task() {
  local label="$1"
  shift
  info "$label..."
  set +e
  "$@"
  local status=$?
  set -e
  if [[ $status -ne 0 ]]; then
    error "${label} 出现错误 (退出码: ${status})"
  else
    info "${label} 已完成。"
  fi
  pause
}

print_banner() {
  clear
  echo -e "${Blue}==============================================${Plain}"
  echo -e "${Green}   Ubuntu 服务器一键初始化脚本 (交互菜单)   ${Plain}"
  echo -e "${Blue}==============================================${Plain}"
  printf " 当前管理员用户: %s    SSH 端口: %s\n" "$NEW_USER" "$SSH_PORT"
  printf " 常用功能: 国内源 / 系统升级 / 防火墙 / Fail2ban / Docker / WireGuard\n"
  echo -e "${Blue}----------------------------------------------${Plain}"
}

main_menu() {
  while true; do
    print_banner
    cat <<'EOF'
 1. 一键执行全部初始化任务
 2. 切换 APT 国内镜像源
 3. 更新系统并安装常用软件
 4. 创建或更新管理员用户
 5. 写入 SSH 公钥并锁定密码
 6. 配置 SSH 加固策略
 7. 配置 UFW 防火墙
 8. 安装并启用 Fail2ban
 9. 安装 Docker 环境
10. 安装 WireGuard (梯子示例)
11. 设置主机名与时区
12. 编辑脚本配置
13. 查看当前配置
 0. 退出脚本
EOF
    echo -n "请选择操作 [0-13]: "
    read -r menu_num
    case "$menu_num" in
      1) run_task "一键初始化" run_full_setup ;;
      2) run_task "切换国内镜像源" switch_to_cn_mirror ;;
      3) run_task "更新系统与基础软件" run_update_and_packages ;;
      4) run_task "创建或更新管理员用户" create_admin_user ;;
      5) run_task "写入 SSH 公钥并锁定密码" configure_ssh_key ;;
      6) run_task "配置 SSH 安全策略" configure_ssh ;;
      7) run_task "配置 UFW 防火墙" configure_firewall ;;
      8) run_task "安装 Fail2ban" configure_fail2ban ;;
      9) run_task "安装 Docker" install_docker_engine ;;
      10) run_task "安装 WireGuard" install_wireguard_stack ;;
      11) run_task "设置主机名与时区" apply_host_and_time ;;
      12) configure_settings ;;
      13) show_current_config ;;
      0) echo -e "${Green}感谢使用，再见！${Plain}"; exit 0 ;;
      *) warn "无效选项，请重新输入。"; sleep 1 ;;
    esac
  done
}

# ========= 主执行入口 =========
require_root
export DEBIAN_FRONTEND
mkdir -p "$BACKUP_ROOT"

main_menu
