# 日记与备忘

面向个人的 Windows 和 iPhone 应用。当前开发分支包含私人账户和备忘同步。日记、AI 复盘、课表和通知的范围见[第一版设计](docs/superpowers/specs/2026-11-29-cross-device-journal-design.md)。

## 本地开发

需要 Python 3.12 或更新版本、PostgreSQL 和与 `app/pubspec.yaml` 匹配的 Flutter SDK。为应用准备一个空的 PostgreSQL 数据库，在仓库根目录执行：

```powershell
python -m pip install -e './server[dev]'
$env:JOURNAL_DATABASE_URL = 'postgresql://USER:PASSWORD@127.0.0.1:5432/DBNAME'
$env:JOURNAL_USERNAME = 'owner'
$env:JOURNAL_PASSWORD_HASH = python -c "from argon2 import PasswordHasher; from getpass import getpass; print(PasswordHasher().hash(getpass('App password: ')))"
psql "$env:JOURNAL_DATABASE_URL" -v ON_ERROR_STOP=1 -f server/migrations/001_sync.sql
python -m uvicorn journal.main:from_environment --factory --host 127.0.0.1 --port 8000
```

`001_sync.sql` 对空的数据库执行一次。使用预置用户名和刚才输入的密码登录。Windows 本机开发地址为 `http://127.0.0.1:8000`。不同设备使用同一个 HTTPS 服务地址和私人账户。数据库连接、账户密码和签名材料通过部署环境配置。

```powershell
cd app
flutter pub get
flutter run -d windows
```

## 测试

后端测试需要一个独立测试数据库。每个测试自动创建独立的数据库 schema 并在结束后清理。

```powershell
$env:JOURNAL_TEST_DATABASE_URL = 'postgresql://USER:PASSWORD@127.0.0.1:5432/TEST_DBNAME'
python -m pytest server/tests
cd app
flutter analyze
flutter test
```
