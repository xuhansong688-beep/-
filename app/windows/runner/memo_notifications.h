#ifndef RUNNER_MEMO_NOTIFICATIONS_H_
#define RUNNER_MEMO_NOTIFICATIONS_H_

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <map>
#include <string>

class MemoNotifications {
 public:
  MemoNotifications(HWND window, flutter::BinaryMessenger* messenger);
  ~MemoNotifications();

  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  bool Show(const std::string& memo_id);
  void Dismiss(const std::string& memo_id);
  void Remove(UINT notification_id);
  void Clear();

  HWND window_;
  HICON icon_;
  UINT taskbar_created_;
  UINT next_id_ = 1;
  std::map<UINT, std::string> memos_;
  std::string opened_memo_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_MEMO_NOTIFICATIONS_H_
