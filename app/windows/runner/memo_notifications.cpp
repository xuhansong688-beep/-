#include "memo_notifications.h"

#include <shellapi.h>

#include <utility>

#include "resource.h"

namespace {

constexpr UINT kNotificationEvent = WM_APP + 1;
constexpr auto kAppName = L"Daynote";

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
    if (method == "showMemo" || method == "dismissMemo") {
      const auto* id = call.arguments()
                           ? std::get_if<std::string>(call.arguments())
                           : nullptr;
      if (!id || id->empty()) {
        result->Error("invalid_memo", "A memo ID is required.");
      } else if (method == "dismissMemo") {
        Dismiss(*id);
        result->Success();
      } else if (Show(*id)) {
        result->Success();
      } else {
        result->Error("notification_failed", "Windows rejected the notification.");
      }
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
  wcscpy_s(data.szInfoTitle, L"Daynote \u5907\u5fd8\u63d0\u9192");
  wcscpy_s(data.szInfo, L"\u4f60\u6709\u4e00\u6761\u5907\u5fd8\u5230\u671f\u4e86\u3002\u70b9\u51fb\u67e5\u770b\u3002");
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
  while (!memos_.empty()) Remove(memos_.begin()->first);
  opened_memo_.clear();
}

bool MemoNotifications::HandleMessage(UINT message, WPARAM wparam,
                                      LPARAM lparam) {
  if (taskbar_created_ && message == taskbar_created_) {
    memos_.clear();
    return false;
  }
  if (message != kNotificationEvent) return false;
  const auto id = static_cast<UINT>(wparam);
  const auto item = memos_.find(id);
  if (item == memos_.end()) return true;

  switch (lparam) {
    case NIN_BALLOONUSERCLICK:
    case NIN_SELECT:
    case NIN_KEYSELECT:
      opened_memo_ = item->second;
      Remove(id);
      if (IsIconic(window_)) ShowWindow(window_, SW_RESTORE);
      SetForegroundWindow(window_);
      channel_.InvokeMethod("memoOpened", nullptr);
      break;
    case NIN_BALLOONHIDE:
    case NIN_BALLOONTIMEOUT:
      Remove(id);
      break;
  }
  return true;
}
