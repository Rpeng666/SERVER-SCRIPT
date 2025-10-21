# Ubuntu 服务器一键初始化脚本

为新购或重装后的 Ubuntu 服务器准备了一套“v2ray 一键脚本”式的交互菜单。`run.sh` 集成国内镜像更新、系统加固、防火墙、Fail2ban、Docker、WireGuard 等常用初始化内容，一键完成服务器安全上线，也可按菜单单独执行每个模块。

## 为什么选择这个脚本？

- 🔧 **交互式菜单**：仿照 v2ray 一键安装脚本的操作体验，菜单清晰、支持循环执行、多次调整。
- 🚀 **国内镜像加速**：一键替换 APT 源并更新系统，解决新服务器下载缓慢问题。
- 🔐 **安全最佳实践**：创建 sudo 管理员、公钥登录、禁用 root/密码、配置 UFW+Fail2ban。
- 🌐 **扩展自如**：可选 Docker、WireGuard 等“梯子”组件，满足常见场景。
- 🛟 **关键文件备份**：所有被修改的文件自动备份在 `/root/server-bootstrap-backups/<时间戳>`。

## 目录

1. [快速开始](#快速开始)
2. [菜单功能总览](#菜单功能总览)
3. [自定义配置方式](#自定义配置方式)
4. [模块说明](#模块说明)
5. [常见问题](#常见问题)
6. [贡献指南](#贡献指南)

## 快速开始

```bash
git clone https://github.com/yourname/server-bootstrap.git
cd server-bootstrap

# 赋予执行权限
chmod +x run.sh

# 以 root 或 sudo 执行脚本
sudo ./run.sh
```

首轮运行建议先进入菜单 `12. 编辑脚本配置`，填入真实的 SSH 公钥、主机名等信息，再执行 `1. 一键执行全部初始化任务`。

> ⚠️ **提示**：脚本会重置 UFW 规则并禁用密码登录。请确认公钥正确、SSH 客户端可用后再在生产服务器执行。

## 菜单功能总览

| 选项 | 功能简介 |
| ---- | -------- |
| 1 | 按当前配置执行全部初始化步骤（国内源、升级、用户加固、UFW、Fail2ban、Docker/WireGuard 等） |
| 2 | 将 APT 源切换到国内镜像（默认阿里云），自动 `apt-get update` |
| 3 | 执行 `apt-get dist-upgrade` 并安装常用工具链、可选自动清理 |
| 4 | 创建/更新 sudo 管理员账户并指定默认 shell |
| 5 | 为管理员写入 SSH 公钥、锁定密码，确保仅密钥登录 |
| 6 | 根据配置生成 `/etc/ssh/sshd_config.d/99-hardening.conf`，禁用 root/密码、调整端口 |
| 7 | 重置并启用 UFW，只放行新 SSH 端口与 HTTP/HTTPS |
| 8 | 安装 Fail2ban，开启 sshd 防暴力破解策略 |
| 9 | 安装 Docker Engine / Compose，并把管理员加入 `docker` 组 |
| 10 | 安装 WireGuard（梯子示例），生成 `wg0.conf.sample` |
| 11 | 设置主机名、系统时区，并启用 NTP 同步 |
| 12 | 交互式修改脚本配置：主机名、SSH 端口、公钥、功能开关等 |
| 13 | 查看当前配置摘要 |

每次操作完成后，可按回车返回主菜单，继续执行其他任务或再次一键安装。

## 自定义配置方式

脚本提供两种配置方式：

1. **菜单 12：编辑脚本配置**  
   逐项提示输入新值或直接回车保留默认值，并可选择开启/关闭各个模块。

2. **直接修改脚本顶部变量**  
   打开 `run.sh`，找到“默认配置”区域（大约第 60 行），可手动编辑以下变量：
   - `NEW_HOSTNAME`、`NEW_USER`、`NEW_USER_SHELL`
   - `SSH_PUBLIC_KEY`（请将占位符替换成真实公钥）
   - `SSH_PORT`、`TIMEZONE`
   - `COMMON_PACKAGES`、`EXTRA_PACKAGES`
   - `ENABLE_...` 系列布尔开关（`true` / `false`）

修改后再次运行脚本即可使用新的配置。

## 模块说明

- **国内镜像源**：利用 `lsb_release -cs` 检测当前发行版，重写 `/etc/apt/sources.list`。默认选择阿里云镜像，亦可自定义。
- **系统更新与工具链**：执行 `apt-get dist-upgrade`，安装 curl、wget、git、jq、htop、ufw 等运维常用包；支持附加自定义包列表。
- **管理员用户安全**：非交互式创建 sudo 用户、设置默认 shell；写入 SSH 公钥并锁定密码以禁止密码登录。
- **SSH 加固**：生成单独的 conf 片段，禁用 root / 密码 / challenge-response 登录，启用 KeepAlive，重载 `sshd` 前自动 `sshd -t` 验证。
- **UFW 防火墙**：重置规则、默认拒绝入站，仅放行新 SSH 端口与 80/443，并展示 `ufw status verbose`。
- **Fail2ban 防暴力破解**：安装后自动启用 sshd jail，默认封禁 1 小时 / 10 分钟 5 次失败。
- **Docker**：使用 Docker 官方仓库安装 Engine、CLI、Compose Plugin、防止旧版包；自动加入 `docker` 用户组。
- **WireGuard 梯子**：安装 `wireguard-tools` 并生成 `wg0.conf.sample` 模板，便于快速搭建自用 VPN。
- **主机名与时区**：通过 `hostnamectl` 设置主机名，`timedatectl` 设置时区并启用 NTP。
- **备份策略**：执行前自动备份关键配置（如 `sshd_config`、`sources.list`、`jail.local`），存放在带时间戳的目录中便于回滚。

## 常见问题

**Q: 这个脚本可以在已有业务的服务器上运行吗？**  
A: 由于包含 UFW 重置、SSH 端口修改等操作，请谨慎评估对现有服务的影响，建议在全新实例或可离线维护的节点执行。

**Q: 如果没有准备公钥怎么办？**  
A: 菜单 5 会检查 `SSH_PUBLIC_KEY` 是否仍为占位符，未填则直接提示错误并返回菜单，避免锁死账户。请先生成或上传公钥。

**Q: 如何定制更多软件包或模块？**  
A: 在脚本顶部扩展 `COMMON_PACKAGES` / `EXTRA_PACKAGES`，或参考现有函数新增模块后在 `main_menu` 中添加入口。

**Q: 出错后怎么恢复？**  
A: 查看 `/root/server-bootstrap-backups/<时间戳>` 下的备份文件进行手动回滚；同时，脚本的 `run_task` 会报告退出码，便于排查。

## 贡献指南

欢迎通过 Issue / PR 分享你的改进想法，例如新增 prometheus/node_exporter、logrotate、自动化监控等模块。提交前请：

1. 在测试环境验证新增功能不会破坏既有流程；
2. 运行 `shellcheck run.sh`（如有）以保持脚本质量；
3. 更新 README，说明新功能的作用与使用方式。

---

**关键词**：Ubuntu 服务器初始化脚本、v2ray 一键脚本、云服务器一键配置、国内镜像源、自动化运维、SSH 加固、UFW 防火墙、Fail2ban、防暴力破解、Docker 部署、WireGuard 梯子。
