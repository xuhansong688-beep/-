# 跨端日记与备忘录第一版开发计划

> 实施时使用 `superpowers:subagent-driven-development` 或 `superpowers:executing-plans`，按复选框记录进度。

**目标**　实现供一人使用的 Windows 和 iPhone 应用。优先验证两端经不同网络同步，以及 iPhone 应用关闭时仍能收到电脑安排的提醒。

**架构**　`app/` 是共用业务逻辑的 Flutter 应用。`server/` 提供私人账户、版本化同步、定时推送和 AI 接口。PostgreSQL 保存记录和提醒任务，独立的服务端进程按最新计划向 Apple 推送通知服务（APNs）发送提醒。

**技术栈**　Flutter 与 Dart、Python 3.12 或更新版本、FastAPI、PostgreSQL、SQLite 本地缓存、APNs。大模型通过服务端适配器接入，由部署环境配置供应商和密钥。

**设计**　[第一版设计](../specs/2026-11-29-cross-device-journal-design.md)

## 全局约束

- Windows 和 iPhone 都能编辑日记与备忘，文件导入在 Windows 首发。使用一个预置私人账户，后端通过 HTTPS 提供跨网络同步。Android、微信小程序、自助注册和多人共享留给后续版本。
- iPhone 完成登录及通知授权后，应用未运行时也能接收备忘、课表和写日记的提醒。服务端统一安排，锁屏通知默认只显示通用文案。
- 私人原件留在 Windows。AI 同意、密码、会话令牌、部署和签名凭据独立于项目文件。仓库中只放配置示例和虚构样本。
- 通过 `python -m pip install -e "./server[dev]"` 安装后端测试依赖。集成测试使用独立的 PostgreSQL 测试库，Flutter 测试从 `app/` 运行。每项通过后只暂存对应文件、提交并推送。
- iPhone 推送验收使用开启了 Push Notifications 能力的 Apple 开发团队、已签名的真机版本和可公网访问的测试后端。可以在借用的 Mac 上构建，也可以用云端 macOS 构建 TestFlight 版本。可先用替身完成自动化测试，真机结果单独记录。 [APNs 签名环境](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment) · [Apple 推送测试](https://developer.apple.com/notifications/push-notifications-console/)

## 重点验证的失败场景

- 断网后重复上传同一条备忘，服务器只创建一次。任务 1。
- 锁屏时未打开 App，电脑修改的提醒在旧时间静默，在新时间提示一次。任务 2。
- 两端离线编辑同一篇日记，恢复同步后可以查看并选择两版。任务 3。
- AI 会话重试或重开，缺时的同一事项只发起一次时间提问。任务 5。
- 课表缺少实际日期或节次对应时间，保留为待核对，核对前无通知。任务 6。

## 文件与接口边界

| 路径 | 职责 |
| --- | --- |
| `server/journal/auth.py`、`server/journal/sync.py` | 私人会话、同步接口、版本和冲突记录 |
| `server/journal/reminders.py`、`server/journal/push.py` | 提醒规则、任务调度、Apple 推送 |
| `server/journal/ai.py`、`server/journal/course.py` | 复盘、计划、资料提炼与课表确认 |
| `server/migrations/` | PostgreSQL 结构和版本迁移 |
| `app/lib/sync/`、`app/lib/reminders/` | 客户端缓存、待同步编辑、备忘与通知入口 |
| `app/lib/journal/`、`app/lib/review/`、`app/lib/imports/` | 日记编辑、AI 复盘与明日计划、Windows 导入预览 |
| `app/ios/Runner/AppDelegate.swift` | 注册设备令牌和处理用户点击通知 |

## 阶段一：跨网络同步与锁屏提醒

### 任务 1　私人账户与单条备忘同步

**文件**　`server/{pyproject.toml,journal/main.py,journal/auth.py,journal/sync.py,migrations/001_sync.sql,tests/test_sync.py}`、`app/{pubspec.yaml,lib/main.dart,lib/sync/api.dart,lib/reminders/memo_page.dart,test/sync/memo_test.dart}`。

**接口**　`POST /v1/session` 使用预置账户登录并返回会话令牌。`POST /v1/sync` 接收 `{cursor, mutations[]}`，每项含 `operation_id`、`record_id`、`kind`、`base_version` 和 `payload`，返回 `{cursor, changes[], results[]}`。备忘字段含 `title`、`due_at`（可空）、`time_zone`、`status`。

- [ ] 编写 `test_memo_round_trip_and_retry`，验证无会话请求返回 `401`，同一个 `operation_id` 重传仍只有一条记录，另一客户端自旧游标拉取后看到同一个 `record_id`。编写 `memo can sync between two clients`，验证另一端刷新后显示同一个标题。
- [ ] 运行 `python -m pytest server/tests/test_sync.py` 和 `flutter test test/sync/memo_test.dart`，确认新测试因实现缺失而失败。
- [ ] 初始化 Flutter 的 Windows 和 iOS 项目以及后端。以服务端事务分配同步游标，保存操作回执，处理分页及删除标记。两端提供登录、备忘创建、编辑和刷新入口。
- [ ] 重跑测试。Windows 和已安装应用的 iPhone 分别使用不同网络，新建和修改同一条备忘，各自刷新后核对内容。通过后提交。

### 任务 2　应用关闭时仍能收到提醒

**文件**　`server/journal/{reminders.py,push.py}`、`server/migrations/002_reminders.sql`、`server/tests/test_reminders.py`、`app/lib/reminders/reminder_settings.dart`、`app/ios/Runner/AppDelegate.swift`，并启用 Runner 的 Push Notifications 能力。

**接口**　`PUT /v1/devices/{device_id}` 注册当前 APNs `token` 和 `environment`。`run_due_notifications(now: datetime) -> int` 认领到期任务并记录投递结果。每次提醒用 `kind + record_id + occurrence_at` 标识，通知只携带通用文案、类型和记录 ID。

- [ ] 编写 `test_reschedule_cancel_and_retry`，验证改期后旧任务无发送，取消后无发送，同一次到期任务被两个进程认领时替身最多收到一次。另测已禁用或失效的设备令牌不再发送。
- [ ] 运行 `python -m pytest server/tests/test_reminders.py`，确认新测试失败。
- [ ] 将备忘的版本更新与提醒计划更新放入同一个数据库事务。发送前复核计划，使用有限重试并记录结果，令牌失效后停用。iPhone 请求通知权限、注册当前令牌，点击通知后打开对应记录。权限关闭时在设置页显示状态。
- [ ] 重跑测试。在不同网络上关闭并锁屏 iPhone 应用，再从 Windows 创建、改期及取消测试提醒。检查锁屏收到的文案、次数和点击后的目标页面。记录真实结果，注明尚缺的签名或部署条件，通过的部分提交。

## 阶段二：日记与 AI 复盘

### 任务 3　日记草稿、冲突处理与每日提醒

**文件**　`app/lib/{journal/journal_page.dart,sync/offline_queue.dart}`、`app/test/journal/journal_test.dart`，更新 `server/journal/{sync.py,reminders.py}`、`server/tests/test_sync.py`。

**接口**　`kind=journal` 的内容为 `{date, text, status}`，`status` 为 `draft` 或 `finished`。冲突回执附上服务端版本与本次提交版本。`kind=settings` 持久化写日记时间和时区。

- [ ] 编写 `test_concurrent_journal_edits_keep_both_versions` 和 `offline draft survives a restart`，断网改同一篇日记后恢复连接，断言能读到两版，选择后两端一致。补测重复保存设置仍只有一条当日写日记通知。
- [ ] 运行 `python -m pytest server/tests/test_sync.py` 和 `flutter test test/journal/journal_test.dart`，确认新测试失败。
- [ ] 接入 SQLite 缓存和待传操作，保存日记草稿及状态。两端提供「写完了」动作，写日记通知复用服务端调度。
- [ ] 重跑测试，用 iPhone 断网写草稿、重启应用、恢复网络并在 Windows 续写。验收后提交。

### 任务 4　启用 AI 并完成一次复盘

**文件**　`server/journal/ai.py`、`server/tests/test_ai.py`、`app/lib/review/review_page.dart`、`app/test/review/review_test.dart`。

**接口**　`POST /v1/reviews` 接收 `{journal_id, tone, operation_id}`，返回 `review_id` 和第一条回复。`POST /v1/reviews/{id}/messages` 接收 `{text, operation_id}` 并返回回复。语气为知心兄弟、长辈、老师或爱人。同意状态在账户设置中保存。

- [ ] 编写 `test_review_requires_finished_journal_and_consent`，验证草稿或未同意时没有模型调用，条件满足时只发送当天记录及相关背景。编写 `draft is preserved on model failure`，验证超时后日记可读且可以重试。
- [ ] 运行 `python -m pytest server/tests/test_ai.py` 和 `flutter test test/review/review_test.dart`，确认新测试失败。
- [ ] 实现服务端模型适配器、复盘操作回执、同意入口和语气选择。点「写完了」后进入复盘，只有授权后才调用模型。保存复盘对话，以便在另一端继续。
- [ ] 重跑测试，用虚构日记走通首次同意、复盘、换端续聊和服务失败后的重试。通过后提交。

### 任务 5　明日计划与备忘选择

**文件**　`server/journal/{ai.py,reminders.py}`、`server/tests/{test_ai.py,test_reminders.py}`、`app/lib/review/plan_page.dart`、`app/test/review/plan_test.dart`。

**接口**　`POST /v1/reviews/{id}/plan` 返回 `plan_id` 和含 `item_id`、`title`、`due_at` 的计划项。`POST /v1/plans/{id}/memos` 接收 `{item_ids, operation_id}`，仅为勾选事项创建备忘。AI 在复盘中识别的提醒使用可持久化的 `suggestion_id` 跟踪确认和补问状态。

- [ ] 编写 `test_only_selected_plan_items_become_memos` 及 `test_missing_time_asked_once_across_retries`，验证重复勾选同一项不会生成第二条备忘，明确时间能自动安排，缺时间跨会话只问一次，未回复时不会安排定时任务。
- [ ] 运行 `python -m pytest server/tests/test_ai.py server/tests/test_reminders.py` 和 `flutter test test/review/plan_test.dart`，确认新测试失败。
- [ ] 保存明日计划和备忘之间的对应关系。首次识别提醒时保存「先确认」或「自动创建」偏好。计划页面允许勾选事项，再按偏好处理提醒。
- [ ] 重跑测试，在 iPhone 生成明日计划只选一项，确认 Windows 收到该备忘和完整计划。通过后提交。

## 阶段三：文件与课表

### 任务 6　课表提取、确认和上课提醒

**文件**　`app/lib/imports/{file_reader.dart,course_preview.dart}`、`app/test/imports/course_preview_test.dart`、`server/journal/course.py`、`server/tests/test_course.py`。

**接口**　`PUT /v1/courses/{course_id}` 接收已确认的 `{title, dates[], start_time, time_zone, lead_minutes}`。首版将核对后的重复规则保存为具体课程日期。`lead_minutes` 初始值为 `15`，对应的上课通知由任务 2 的服务生成。

- [ ] 编写 `test_unconfirmed_course_does_not_schedule`、`test_confirmed_course_reminds_15_minutes_before` 和 `ambiguous periods require correction`，用一份缺实际时间的样本验证先预览、补足信息后才创建提醒。
- [ ] 运行 `python -m pytest server/tests/test_course.py` 和 `flutter test test/imports/course_preview_test.dart`，确认新测试失败。
- [ ] 先接入 CSV/XLSX 和文本型 PDF，再接入清晰截图。原件留在 Windows，外部识别前单独询问。提供核对和手动录入入口。同步已确认的课程，改期或删除后更新未来的通知。
- [ ] 重跑测试，导入虚构课表并在真机核对上课通知。确认复盘生成次日计划时能读取次日课程，通过后提交。

### 任务 7　简历、代码主题与全流程验收

**文件**　`app/lib/imports/topic_import.dart`、`app/test/imports/topic_import_test.dart`、`server/journal/ai.py`、`server/tests/test_ai.py`。

**接口**　同步协议支持 `kind=topic`，字段为 `{title, summary, source_name, tags}`。复盘按话题匹配相关的有效主题，在上下文中附上来源名称。

- [ ] 编写 `test_deleted_topic_is_excluded_from_future_reviews` 和 `source upload requires separate approval`，验证删掉主题后未来复盘不读取它，未经许可时原件不会离开 Windows。
- [ ] 运行 `python -m pytest server/tests/test_ai.py` 和 `flutter test test/imports/topic_import_test.dart`，确认新测试失败。
- [ ] 为可读取的 PDF、DOCX 和纯文本代码提供提炼和预览。代码以文本解析。允许编辑或删除主题，跨端只同步确认后的提炼结果和来源。无法解析时提示原因并提供手动录入。
- [ ] 执行 `python -m pytest server/tests`、`flutter analyze` 和 `flutter test`，逐项记录设计文档的五个手动验收结果。所有代码检查通过且真机结果有记录后提交。
