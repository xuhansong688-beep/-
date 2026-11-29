# 日记与提醒双入口实施计划

> 在当前开发分支逐项实现并验证，设计依据见[第一版设计](../specs/2026-11-29-cross-device-journal-design.md)中的「日记和提醒的入口」。

**目标**　通过同级入口打开日记和提醒，日记里可以更新当天提醒的完成状态。

**架构**　Flutter 导航保留两页的页面状态。两页共享 `DaynoteClient` 里的提醒数据，沿用现有同步接口与服务端调度。

1. `app/lib/sync/api.dart` 读取备忘完成状态，新增 `setMemoCompleted`。测试检查完成或恢复时的记录 ID、时间与状态。后端测试检查勾选完成后不再发送原提醒。
2. `app/lib/workspace_navigation.dart` 提供 Windows 侧边导航和 iPhone 底部导航。`app/lib/reminders/memo_page.dart` 将已登录页面接到两个入口，登录后才可打开本机日记。切换时保留日记草稿和所选日期。
3. `app/lib/journal/journal_page.dart` 展示所选日期的可收起清单，复用提醒页的勾选处理。测试覆盖所选日期筛选、完成与取消完成，以及切换后看到一致状态。
4. 跑完 Flutter 分析、客户端和 PostgreSQL 测试后构建 Windows 版，并把更新推送到开发分支。
