#ifndef RUNNER_DESKTOP_WIDGET_H_
#define RUNNER_DESKTOP_WIDGET_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>

// 두 번째 실행이 이미 떠 있는 창에 "전체 앱을 열어라"고 보내는 메시지.
constexpr UINT kMsgShowFull = WM_APP + 0x52;

// PC 위젯 창 제어. Dart의 DesktopWindow가 채널 "routining/desktop"으로 부른다.
//
// 모드
//  - widget: 테두리 없는 둥근 카드. 작업 표시줄과 Alt+Tab에 안 나온다.
//            "바탕화면에 고정"이 켜져 있으면 늘 모든 창 아래에 있고, 눌러도 앞으로 오거나
//            포커스를 뺏지 않는다(게임 중에 실수로 눌러도 게임이 밀려나지 않게).
//  - popup:  트레이 아이콘이나 Ctrl+Alt+R로 여는 패널. 작업 표시줄 위, 맨 앞에 뜨고
//            다른 곳을 누르면 닫힌다.
//  - full:   일반 창(전체 앱).
//  - hidden: 위젯을 숨긴 상태. 트레이에서 다시 연다.
//
// 성능: 위젯이나 숨김 상태에서는 프로세스를 EcoQoS(효율 모드)와 낮은 우선순위로 둬서
// 게임이나 다른 작업이 CPU를 먼저 쓰게 한다. 팝업과 전체 앱에서는 보통으로 되돌린다.
// 주기적으로 깨어나는 일(폴링, 타이머)은 하지 않는다. 바탕화면이 앞으로 왔는지는
// Windows 이벤트(EVENT_SYSTEM_FOREGROUND)로만 안다.
class DesktopWidget {
 public:
  DesktopWidget(HWND hwnd, flutter::BinaryMessenger* messenger);
  ~DesktopWidget();

  // 첫 프레임 전에 위젯 모양과 위치로 바꿔 둔다. 일반 창이 잠깐 보였다 바뀌지 않게.
  void ApplyInitial();
  // 첫 프레임 뒤 창을 보인다. 위젯은 포커스를 가져가지 않는다.
  void ShowFirst();

  // 창 메시지 중 위젯이 처리할 것. 처리했으면 결과를 돌려준다.
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

  // 다른 창이 앞으로 왔을 때(WinEvent 훅에서 부른다).
  void OnForegroundChanged(HWND foreground);

 private:
  enum class Mode { kWidget, kPopup, kFull, kHidden };

  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void SetMode(Mode mode);
  void TogglePopup();
  void ApplyStyle(bool full);
  void SetEfficiency(bool efficient);
  void SaveWidgetRect();
  void SaveBottom() const;
  void NotifyState();
  void ReleaseMouseToFlutter();
  flutter::EncodableValue StateValue() const;

  RECT DefaultWidgetRect() const;
  RECT PopupRect() const;
  RECT FullRect() const;
  RECT ClampToWorkArea(RECT r) const;
  RECT SnapToEdges(RECT r) const;
  RECT WorkAreaFor(const RECT& r) const;
  double Scale() const;
  LONG Px(int logical) const;

  bool GetAutostart() const;
  void SetAutostart(bool enabled) const;

  HWND hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  Mode mode_ = Mode::kWidget;
  // 팝업이나 전체 앱을 닫으면 돌아갈 상태(위젯 또는 숨김).
  Mode rest_mode_ = Mode::kWidget;
  bool bottom_ = true;
  // 바탕화면이 앞에 와서 위젯을 잠시 위로 올린 상태.
  bool raised_ = false;
  bool style_full_ = true;
  RECT widget_rect_{};
  bool has_widget_rect_ = false;
  ULONGLONG popup_closed_at_ = 0;
  HWINEVENTHOOK hook_ = nullptr;
};

#endif  // RUNNER_DESKTOP_WIDGET_H_
