# 世界杯40年概展

**团队：国足世界杯夺冠队**

世界杯40年概展是一个基于 Yii2 advanced 模板搭建的团队项目，包含前台数据展示、后台管理以及命令行工具。

## 技术栈

- PHP 8.2
- MySQL 8.0.16+ / MariaDB 10.4+（XAMPP 自带的 MariaDB 10.4 已实测）
- Yii2 advanced 2.0.32

## 目录结构

- `frontend/`：前台应用（赛事、球队、球员、留言等页面）
- `backend/`：后台管理应用
- `common/`：前后台共用模型、组件与配置
- `console/`：命令行应用（迁移、定时任务等）
- `docs/`：课程交付物索引
- `data/`：数据库脚本，以及团队/个人数据目录
- `vendor/`：Composer 依赖（已提交进仓库）

## 文档与作业

四个代码模块均已实现。前台可浏览世界杯历史数据、团队介绍和作业文件；登录用户可以在实体详情页留言、回复和点赞；管理员可以在后台维护赛事、团队、资讯和留言。

课程要求提交的 6 份团队文档：

| # | 交付物 | 提交文件 |
|---|---|---|
| 1 | 需求文档 | [PDF](<data/team/国足世界杯夺冠队_需求文档(2411353_2411966_2412267_2413745).pdf>) |
| 2 | 设计文档 | [PDF](<data/team/国足世界杯夺冠队_设计文档(2411353_2411966_2412267_2413745).pdf>) |
| 3 | 实现文档 | [PDF](<data/team/国足世界杯夺冠队_实现文档(2411353_2411966_2412267_2413745).pdf>) |
| 4 | 用户手册 | [PDF](<data/team/国足世界杯夺冠队_用户手册(2411353_2411966_2412267_2413745).pdf>) |
| 5 | 部署文档 | [PDF](<data/team/国足世界杯夺冠队_部署文档(2411353_2411966_2412267_2413745).pdf>) |
| 6 | 项目展示 PPT | [PPTX](<data/team/国足世界杯夺冠队_项目展示(2411353_2411966_2412267_2413745).pptx>) |

团队作业统一放在 `data/team/`，个人作业在 `data/personal/`（12 个 zip，4 名成员 × 作业 1–3），均已登记到网站「关于本站 → 课程文档下载」。

## 本地运行

### 方式一：XAMPP Apache

将 `frontend/web` 和 `backend/web` 配置为 Apache 站点根目录或虚拟主机。启动 XAMPP 的 Apache 与 MySQL 后，通过配置的地址访问前后台。

### 方式二：PHP 内置服务器

在项目根目录初始化缺失的本地配置：

```bash
php init --env=Development --overwrite=n
```

修改 `common/config/main-local.php` 中的数据库连接：

```php
'dsn' => 'mysql:host=localhost;dbname=worldcup',
'username' => '你的用户名',
'password' => '你的密码',
```

在项目根目录分别打开两个终端，启动前台与后台：

```bash
php -d upload_max_filesize=20M -d post_max_size=24M -S localhost:8080 -t frontend/web
php -d upload_max_filesize=20M -d post_max_size=24M -S localhost:8081 -t backend/web
```

- 前台：<http://localhost:8080>
- 后台：<http://localhost:8081>

### 方式三：Windows 一键部署

前面两种手动方式仍然保留。一键部署是 Windows 10/11 下的可选替代方案，会额外完成环境检查、数据库初始化、作业种子导入、端口选择和页面健康检查：

```powershell
.\deploy.bat
```

使用 XAMPP 时，先在 XAMPP 控制面板启动 MySQL/MariaDB，再双击 `deploy.bat`。首次运行会：

- 自动查找 PATH、环境变量以及 XAMPP / phpStudy / WAMP / Laragon 常见目录中的 PHP 8.2+；
- 如果 `intl` 未启用，询问是否只为本次启动临时加载（不修改 `php.ini`）；
- 尝试用 `root` + 空密码连接本机数据库，并把检测结果作为默认值，**仍然询问**主机、端口、数据库名、用户和密码；数据库名可以改成任意名称；
- 检测已有数据库：完整的项目库保留数据并只同步作业种子，不完整的库让用户换库名或退出；
- 首次安装前显示安装汇总并确认，导入后检查前后台页面和错误日志。

常用命令：

```powershell
.\deploy.bat doctor
.\deploy.bat status
.\deploy.bat stop
```

其中 `deploy.bat` 只负责接收双击或命令行参数并调用 `scripts/deploy.ps1`；主要部署逻辑集中在 PowerShell 文件中，便于处理密码输入、端口检测、进程管理和错误日志。完整说明见 [部署文档 PDF](<data/team/国足世界杯夺冠队_部署文档(2411353_2411966_2412267_2413745).pdf>)。

建议按以下顺序验收：

```powershell
.\deploy.bat doctor
.\deploy.bat auto
.\deploy.bat status
.\deploy.bat stop
```

只有前后台页面内容和错误日志检查都通过时，程序才会显示部署成功。

## 数据库初始化

一键部署会自动完成以下步骤；仅在手动部署时执行：

先创建 `worldcup` 数据库，再导入建库建表脚本：

```bash
mysql -u root -p < data/install.sql
```

导入后执行自检脚本：

```bash
mysql -u root -p < data/check.sql
```

数据库连接配置位于 `common/config/main-local.php`。

### 模块④演示数据

先导入球队与球员演示数据，再导入留言和资讯数据：

```bash
mysql -u root -p worldcup < data/demo_teams_players.sql
mysql -u root -p worldcup < data/demo_news_comments.sql
```

`demo_news_comments.sql` 可重复执行。

### 模块④测试

模型回归必须使用独立测试库：

```powershell
$env:WC_TEST_DSN = 'mysql:host=127.0.0.1;dbname=worldcup_module4_test'
$env:WC_TEST_USER = 'root'
$env:WC_TEST_PASSWORD = '自己的测试库密码'
php tests/module4/run.php
```

HTTP 冒烟测试的环境变量和启动条件见 `tests/module4/http_smoke.py` 顶部说明。

## 作业文件交付

后台新增、修改或删除作业后，项目会同步维护 `data/work_seeds/` 下的数据库种子。实际作业文件保留上传时的文件名，同名文件自动追加 `-2`、`-3`。提交 GitHub 时，实际作业文件和对应的 `.sql` 必须一起提交，其他成员重新部署后才能看到并下载作业。

功能上线前已经上传的历史作业可一次性补导出：

```powershell
php yii work-seed/export
```

## 队内约定

- 数据库中的比赛表统一命名为 `game`，不要使用 `match`。
- 留言功能需要登录后才能使用。
- 每个 PHP 文件保留统一注释头。

## 说明

`vendor/` 已提交进仓库，clone 后无需执行 `composer install` 即可运行。
