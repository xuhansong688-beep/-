# 日记与备忘

面向个人的 Windows 和 iPhone 应用。当前开发分支包含私人账户、备忘同步、备忘通知调度、日记草稿、AI 复盘和明日计划。日记通知和课表的范围见[第一版设计](docs/superpowers/specs/2026-11-29-cross-device-journal-design.md)。

还在酝酿的功能记在[产品点子清单](docs/ideas.md)。

## 本地开发

需要 Python 3.12 或更新版本、PostgreSQL 和与 `app/pubspec.yaml` 匹配的 Flutter SDK。为应用准备一个空的 PostgreSQL 数据库，在仓库根目录执行：

```powershell
$python = if (Test-Path '.local-tools/python/Scripts/python.exe') {
    (Resolve-Path '.local-tools/python/Scripts/python.exe').Path
} else {
    'python'
}
& $python -m pip install -e './server[dev]'
$env:JOURNAL_DATABASE_URL = 'postgresql://USER:PASSWORD@127.0.0.1:5432/DBNAME'
$env:JOURNAL_USERNAME = 'owner'
$env:JOURNAL_PASSWORD_HASH = & $python -c "from argon2 import PasswordHasher; from getpass import getpass; print(PasswordHasher().hash(getpass('App password: ')))"
```

先启动 PostgreSQL，并把连接地址里的 USER、PASSWORD、端口和 DBNAME 换成实际值。下面的命令在已创建的空数据库里应用这些 SQL，不需要 psql。在同一个 PowerShell 窗口运行：

```powershell
@'
import os
from pathlib import Path
import psycopg

with psycopg.connect(os.environ['JOURNAL_DATABASE_URL']) as db:
    for name in ('001_sync.sql', '002_reminders.sql', '003_reviews.sql', '004_plans.sql'):
        db.execute((Path('server/migrations') / name).read_text(encoding='utf-8'))
print('Database initialized')
'@ | & $python -
if ($LASTEXITCODE -eq 0) {
    & $python -m uvicorn journal.main:from_environment --factory --host 127.0.0.1 --port 8000
}
```

出现 Database initialized 就表示表已建好。之后用同一组环境变量直接启动 Uvicorn。已有数据库时，循环里只保留尚未执行的迁移文件。例如已经能使用 AI 复盘时，只需执行 `004_plans.sql`。使用预置用户名和刚才输入的密码登录。Windows 本机开发地址为 `http://127.0.0.1:8000`。不同设备使用同一个 HTTPS 服务地址和私人账户。数据库连接、账户密码和签名材料通过部署环境配置。

```powershell
cd app
flutter pub get
flutter run -d windows
```

## 从桌面打开 Daynote

已有 Windows 发布版和 `.local-tools/daynote-local/start-daynote.ps1` 时，在项目根目录执行一次：

```powershell
& .\scripts\open-daynote.ps1 -InstallShortcut
```

以后双击桌面上的「打开 Daynote」。快捷方式会复用已启动的本机后端，或在后台启动 PostgreSQL 和后端，准备好后打开应用。首次需要由快捷方式启动后端时，按弹窗输入平时登录 Daynote 用的密码。快捷方式会加密保存密码的校验值，以便后续启动。进入应用后仍需正常登录。启动失败时可查看 `.local-tools/daynote-local/desktop-backend.err.log`。

## 日记草稿

登录后，Windows 左侧和 iPhone 底部都有「日记」和「提醒」入口。日记页的「当天提醒」可以收起，勾选和取消勾选会同步更新提醒页里的同一条事项。

登录后即可打开日记。输入时会自动保存草稿，暂时断网也能继续写。点击日记同步按钮可更新另一台设备。点「写完了」后先同步日记，再打开复盘。若两端改了同一天的日记，选择要保留的版本。

Windows 登录后，点右上角齿轮进入「日记提醒设置」。开启「每日写日记提醒」并用轮盘选时间。保持 Daynote 运行即可接收通知，窗口可以最小化。当天已写完时会跳过，一天最多提醒一次。点通知会打开当天日记，已有草稿可以接着写。提醒时间按电脑本地时间计算，设置保存在本机当前账户。

更新到此版本后需重启后端。Windows 构建时可通过 `--dart-define=DAYNOTE_DATA_DIR=目标目录` 指定本机日记缓存目录。

## 提醒时间轴

提醒页默认显示当天，从 00:00 展示到 24:00。点击周日期、使用箭头或左右滑动可以翻天。时间轴底部的「新建备忘」会预填所选日期。点「查看一周」打开七张日时间轴的缩略图，点任意一天回到日视图。

勾选完成时，服务端会记录实际完成时间。完成的卡片会同时显示计划和完成时间。跨天完成时，原计划日期保留安排，完成日期也会显示完成记录。较早的完成记录如果没有时间，会显示「完成时间未记录」。

Windows 登录并同步后，只要 Daynote 还在运行，窗口最小化时也会安排到点的备忘通知。点击弹出的通知可返回并查看对应备忘。改期、完成、删除和退出登录会撤下相应的通知。通知显示受 Windows 的通知设置和勿扰模式影响。

在「提醒」页点「测试通知」，5 秒后发送一条测试通知。可在这段时间内最小化窗口，回来后查看 Windows 是否报告已弹出通知。

## 配置 AI 复盘

Windows 本地用户可启动 DeepSeek 版后端：

```powershell
& .\scripts\start-deepseek.ps1
```

首次启动时粘贴从 [DeepSeek API 控制台](https://platform.deepseek.com/api_keys)创建的密钥。脚本通过模型列表验证密钥，把它加密保存在当前 Windows 用户的本地配置中。以后运行同一条命令即可。更换密钥时加 `-ChangeKey`。默认使用 `deepseek-flash`。部署时也可直接设置 `JOURNAL_AI_PROVIDER=deepseek` 和 `DEEPSEEK_API_KEY`。 [DeepSeek 官方接入说明](https://api-docs.deepseek.com/zh-cn/)

后端支持 Chat Completions 兼容接口。启动后端前设置 `JOURNAL_AI_BASE_URL`（接口根地址，例如 `https://api.example.com/v1`）、`JOURNAL_AI_MODEL` 和 `JOURNAL_AI_API_KEY`。密钥由服务端环境读取。回环地址上的本地模型可以省略密钥。

首次复盘会显示配置的服务地址，明确同意后才发送这篇日记、同日提醒和复盘对话。可以在复盘页撤回授权。未配置 AI 或模型回复失败时，已经保存的日记仍可继续编辑。

在 AI 复盘页点「明日计划」，再点「生成明日计划」。计划日期为日记日期的次日。生成时也会参考计划当天已有的备忘。改好事项和时间后，勾选要安排的项目并点「加入备忘」。时间待定的事项保留在计划里，已有具体时间的项目经你确认后进入提醒时间轴。

## iPhone 备忘提醒

在 Xcode 的 Runner target 选择具有 Push Notifications 能力的 Apple 开发团队。`APNS_TOPIC` 使用已签名版本的 Bundle ID。Debug 配置使用开发环境，TestFlight 使用生产环境。签名后的 iPhone 应用与 Windows 应用使用同一个 HTTPS 服务地址。首次登录后，在 iPhone 上点击「开启 iPhone 提醒」并授权。

在与 API 共用数据库的服务端进程中设置 `JOURNAL_DATABASE_URL`、`APNS_TEAM_ID`、`APNS_KEY_ID`、`APNS_KEY_FILE`、`APNS_TOPIC`，再运行 `python -m journal.push`。`APNS_KEY_FILE` 指向部署环境中的 Apple `.p8` 私钥文件路径。验证时关闭 iPhone 应用并锁屏，再在 Windows 设置几分钟后的备忘。在到期前改期或取消可核对旧通知是否停止。当前真机签名及端到端投递仍待验证。

## 测试

后端测试需要一个独立测试数据库。每个测试自动创建独立的数据库 schema 并在结束后清理。

```powershell
$env:JOURNAL_TEST_DATABASE_URL = 'postgresql://USER:PASSWORD@127.0.0.1:5432/TEST_DBNAME'
python -m pytest server/tests
cd app
flutter analyze
flutter test
```
