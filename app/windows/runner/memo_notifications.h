#ifndef RUNNER_MEMO_NOTIFICATIONS_H_
#define RUNNER_MEMO_NOTIFICATIONS_H_

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <map>
#include <optional>
#include <set>
#include <string>
#include <utility>

class MemoNotifications {
 public:
  MemoNotifications(HWND window, flutter::BinaryMessenger* messenger);
  ~MemoNotifications();

  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void SetSchedule(std::map<std::string, int64_t> schedule);
  void CheckDue();
  int64_t CheckJournalReminder(int64_t now);
  void FinishTest(bool shown);
  bool Show(const std::string& memo_id);
  void Dismiss(const std::string& memo_id);
  void Remove(UINT notification_id);
  void Clear();

  HWND window_;
  HICON icon_;
  UINT taskbar_created_;
  UINT next_id_ = 1;
  std::map<UINT, std::string> memos_;
  std::map<std::string, int64_t> schedule_;
  std::set<std::pair<std::string, int64_t>> sent_;
  std::optional<int64_t> started_at_;
  std::optional<int64_t> test_due_;
  std::optional<int64_t> test_timeout_;
  std::optional<int> journal_minutes_;
  std::string journal_attempt_day_;
  std::string opened_memo_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_MEMO_NOTIFICATIONS_H_
