#include "memo_notifications.h"

#include <shellapi.h>

#include <algorithm>
#include <chrono>
#include <cstdio>

#include "resource.h"

namespace {

constexpr UINT kNotificationEvent = WM_APP + 1;
constexpr UINT_PTR kReminderTimer = 0xD411;
constexpr auto kAppName = L"Daynote";
constexpr auto kTestMemo = "__daynote_test__";
constexpr auto kJournalReminder = "__daynote_journal__";
constexpr int64_t kGraceMs = 10 * 60 * 1000;

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string LocalDay(const SYSTEMTIME& time) {
  char day[12];
  std::snprintf(day, sizeof(day), "%04d-%02d-%02d", time.wYear, time.wMonth, time.wDay);
  return day;
}

NOTIFYICONDATAW NotificationData(HWND window, UINT id) {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = id;
  return data;
}

}  // namespace

MemoNotifications::MemoNotifications(HWND window,
                                     flutter::BinaryMessenger* messenger)
    : window_(window),
      icon_(LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON))),
      taskbar_created_(RegisterWindowMessageW(L"TaskbarCreated")),
      channel_(messenger, "daynote/windows-reminders",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "setMemoSchedule") {
      const auto* args = call.arguments()
                             ? std::get_if<flutter::EncodableMap>(call.arguments())
                             : nullptr;
      if (!args) {
        result->Error("invalid_schedule", "A map of memo times is required.");
        return;
      }
      std::map<std::string, int64_t> schedule;
      for (const auto& entry : *args) {
        const auto* id = std::get_if<std::string>(&entry.first);
        const auto* time = std::get_if<int64_t>(&entry.second);
        if (id && time) schedule.emplace(*id, *time);
      }
      SetSchedule(std::move(schedule));
      result->Success();
    } else if (method == "testMemoNotification") {
      Dismiss(kTestMemo);
      test_timeout_.reset();
      test_due_ = NowMs() + 5000;
      CheckDue();
      result->Success();
    } else if (method == "setJournalReminder") {
      const auto* args = call.arguments();
      const auto* minutes = args ? std::get_if<int32_t>(args) : nullptr;
      if (minutes && *minutes >= 0 && *minutes < 1440) {
        journal_minutes_ = *minutes;
      } else {
        journal_minutes_.reset();
        Dismiss(kJournalReminder);
      }
      CheckDue();
      result->Success();
    } else if (method == "showJournalReminder") {
      const auto* day = call.arguments()
                            ? std::get_if<std::string>(call.arguments())
                            : nullptr;
      SYSTEMTIME local{};
      GetLocalTime(&local);
      if (journal_minutes_ && day && *day == journal_attempt_day_ &&
          *day == LocalDay(local) && !Show(kJournalReminder)) {
        result->Error("notification_failed", "Windows rejected the notification.");
        return;
      }
      result->Success();
    } else if (method == "dismissJournalReminder") {
      Dismiss(kJournalReminder);
      result->Success();
    } else if (method == "clearMemos") {
      Clear();
      result->Success();
    } else if (method == "takeOpenedMemo") {
      if (opened_memo_.empty()) {
        result->Success();
      } else {
        auto id = std::exchange(opened_memo_, {});
        result->Success(flutter::EncodableValue(id));
      }
    } else {
      result->NotImplemented();
    }
  });
}

MemoNotifications::~MemoNotifications() {
  channel_.SetMethodCallHandler(nullptr);
  Clear();
}

void MemoNotifications::SetSchedule(std::map<std::string, int64_t> schedule) {
  if (!started_at_) started_at_ = NowMs();
  for (const auto& entry : schedule_) {
    const auto new_time = schedule.find(entry.first);
    if (new_time == schedule.end() || new_time->second != entry.second) {
      Dismiss(entry.first);
    }
  }
  schedule_ = std::move(schedule);
  CheckDue();
}

void MemoNotifications::CheckDue() {
  KillTimer(window_, kReminderTimer);
  const auto now = NowMs();
  std::optional<int64_t> next;
  const auto consider = [&next](int64_t time) {
    if (!next || time < *next) next = time;
  };

  for (const auto& entry : schedule_) {
    if (entry.second < *started_at_ || sent_.count(entry)) continue;
    if (entry.second > now) {
      consider(entry.second);
    } else if (now - entry.second <= kGraceMs) {
      sent_.insert(entry);
      if (!Show(entry.first)) channel_.InvokeMethod("memoNotificationFailed", nullptr);
    }
  }
  if (test_due_ && *test_due_ <= now) {
    test_due_.reset();
    test_timeout_ = now + 15000;
    if (!Show(kTestMemo)) FinishTest(false);
  }
  if (test_timeout_ && *test_timeout_ <= now) FinishTest(false);
  if (test_due_) consider(*test_due_);
  if (test_timeout_) consider(*test_timeout_);
  if (journal_minutes_) consider(CheckJournalReminder(now));
  if (next) {
    const auto interval = std::clamp<int64_t>(*next - now, 10, 30000);
    if (!SetTimer(window_, kReminderTimer, static_cast<UINT>(interval), nullptr)) {
      if (test_due_ || test_timeout_) FinishTest(false);
      channel_.InvokeMethod("memoNotificationFailed", nullptr);
    }
  }
}

int64_t MemoNotifications::CheckJournalReminder(int64_t now) {
  SYSTEMTIME local{};
  GetLocalTime(&local);
  const auto day = LocalDay(local);
  const int remaining = *journal_minutes_ - (local.wHour * 60 + local.wMinute);
  const int64_t wait_ms = remaining * int64_t{60000} -
                          local.wSecond * 1000 - local.wMilliseconds;
  if (wait_ms > 0) return now + wait_ms;
  if (wait_ms >= -kGraceMs && day != journal_attempt_day_) {
    journal_attempt_day_ = day;
    channel_.InvokeMethod("journalDue", std::make_unique<flutter::EncodableValue>(day));
  }
  // Recheck local time throughout the day to handle midnight and clock changes.
  return now + 30000;
}

void MemoNotifications::FinishTest(bool shown) {
  if (!test_timeout_ && !test_due_) return;
  test_due_.reset();
  test_timeout_.reset();
  if (!shown) Dismiss(kTestMemo);
  channel_.InvokeMethod(shown ? "testNotificationShown" : "testNotificationFailed", nullptr);
}

bool MemoNotifications::Show(const std::string& memo_id) {
  Dismiss(memo_id);
  const UINT notification_id = next_id_++;
  auto data = NotificationData(window_, notification_id);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kNotificationEvent;
  data.hIcon = icon_;
  wcscpy_s(data.szTip, kAppName);
  if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;

  memos_.emplace(notification_id, memo_id);
  data.uVersion = NOTIFYICON_VERSION;
  Shell_NotifyIconW(NIM_SETVERSION, &data);
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
  if (memo_id == kJournalReminder) {
    wcscpy_s(data.szInfoTitle, L"Daynote \u65e5\u8bb0\u63d0\u9192");
    wcscpy_s(data.szInfo, L"\u8be5\u5199\u4eca\u5929\u7684\u65e5\u8bb0\u4e86\u3002\u70b9\u51fb\u6253\u5f00\u3002");
  } else {
    wcscpy_s(data.szInfoTitle, L"Daynote \u5907\u5fd8\u63d0\u9192");
    wcscpy_s(data.szInfo, memo_id == kTestMemo
      ? L"Daynote \u6d4b\u8bd5\u901a\u77e5\u3002"
      : L"\u4f60\u6709\u4e00\u6761\u5907\u5fd8\u5230\u671f\u4e86\u3002\u70b9\u51fb\u67e5\u770b\u3002");
  }
  if (Shell_NotifyIconW(NIM_MODIFY, &data)) return true;

  Remove(notification_id);
  return false;
}

void MemoNotifications::Dismiss(const std::string& memo_id) {
  for (const auto& entry : memos_) {
    if (entry.second != memo_id) continue;
    Remove(entry.first);
    break;
  }
  if (opened_memo_ == memo_id) opened_memo_.clear();
}

void MemoNotifications::Remove(UINT notification_id) {
  auto data = NotificationData(window_, notification_id);
  memos_.erase(notification_id);
  Shell_NotifyIconW(NIM_DELETE, &data);
}

void MemoNotifications::Clear() {
  KillTimer(window_, kReminderTimer);
  schedule_.clear();
  sent_.clear();
  started_at_.reset();
  test_due_.reset();
  test_timeout_.reset();
  journal_minutes_.reset();
  journal_attempt_day_.clear();
  while (!memos_.empty()) Remove(memos_.begin()->first);
  opened_memo_.clear();
}

bool MemoNotifications::HandleMessage(UINT message, WPARAM wparam,
                                      LPARAM lparam) {
  if (message == WM_TIMER && wparam == kReminderTimer) {
    CheckDue();
    return true;
  }
  if (taskbar_created_ && message == taskbar_created_) {
    memos_.clear();
    return false;
  }
  if (message != kNotificationEvent) return false;
  const auto id = static_cast<UINT>(wparam);
  const auto item = memos_.find(id);
  if (item == memos_.end()) return true;
  const bool is_test = item->second == kTestMemo;
  const bool is_journal = item->second == kJournalReminder;

  switch (lparam) {
    case NIN_BALLOONSHOW:
      if (is_test) FinishTest(true);
      break;
    case NIN_BALLOONUSERCLICK:
    case NIN_SELECT:
    case NIN_KEYSELECT:
      if (!is_test && !is_journal) opened_memo_ = item->second;
      Remove(id);
      if (IsIconic(window_)) ShowWindow(window_, SW_RESTORE);
      SetForegroundWindow(window_);
      if (!is_test) channel_.InvokeMethod(is_journal ? "journalOpened" : "memoOpened", nullptr);
      break;
    case NIN_BALLOONHIDE:
    case NIN_BALLOONTIMEOUT:
      Remove(id);
      if (is_test) FinishTest(false);
      break;
  }
  return true;
}
