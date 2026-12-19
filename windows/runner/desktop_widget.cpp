#include "desktop_widget.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <cstdlib>
#include <string>

namespace {

constexpr wchar_t kRegKey[] = L"Software\\Routining\\Desktop";
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunValue[] = L"Routining";

constexpr int kHotkeyId = 0x5254;
constexpr UINT kMsgClosePopup = WM_APP + 0x53;
constexpr UINT kMsgQuit = WM_APP + 0x54;

// 크기는 논리 픽셀(배율 100% 기준).
constexpr int kWidgetW = 340;
constexpr int kWidgetH = 540;
constexpr int kPopupW = 360;
constexpr int kPopupH = 580;
constexpr int kFullW = 1000;
constexpr int kFullH = 760;
constexpr int kMinW = 260;
constexpr int kMinH = 240;
constexpr int kMargin = 16;
constexpr int kSnap = 16;

// Windows 11 둥근 모서리(DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_ROUND).
constexpr DWORD kCornerAttr = 33;
constexpr int kCornerRound = 2;

DesktopWidget* g_widget = nullptr;

void CALLBACK OnWinEvent(HWINEVENTHOOK, DWORD, HWND hwnd, LONG id_object,
                         LONG, DWORD, DWORD) {
  if (g_widget && id_object == OBJID_WINDOW) {
    g_widget->OnForegroundChanged(hwnd);
  }
}

bool IsDesktopWindow(HWND hwnd) {
  wchar_t name[32] = {};
  if (!hwnd || !GetClassName(hwnd, name, 32)) return false;
  return wcscmp(name, L"WorkerW") == 0 || wcscmp(name, L"Progman") == 0;
}

bool ReadDword(const wchar_t* name, DWORD* out) {
  DWORD size = sizeof(DWORD);
  return RegGetValue(HKEY_CURRENT_USER, kRegKey, name, RRF_RT_REG_DWORD,
                     nullptr, out, &size) == ERROR_SUCCESS;
}

void WriteDword(const wchar_t* name, DWORD value) {
  RegSetKeyValue(HKEY_CURRENT_USER, kRegKey, name, REG_DWORD, &value,
                 sizeof(value));
}

const char* ModeName(int mode) {
  switch (mode) {
    case 1:
      return "popup";
    case 2:
      return "full";
    case 3:
      return "hidden";
    default:
      return "widget";
  }
}

}  // namespace

DesktopWidget::DesktopWidget(HWND hwnd, flutter::BinaryMessenger* messenger)
    : hwnd_(hwnd) {
  g_widget = this;
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "routining/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });

  DWORD bottom = 1;
  if (ReadDword(L"Bottom", &bottom)) bottom_ = bottom != 0;

  DWORD x = 0, y = 0, w = 0, h = 0;
  if (ReadDword(L"X", &x) && ReadDword(L"Y", &y) && ReadDword(L"W", &w) &&
      ReadDword(L"H", &h)) {
    RECT r{static_cast<LONG>(x), static_cast<LONG>(y),
           static_cast<LONG>(x) + static_cast<LONG>(w),
           static_cast<LONG>(y) + static_cast<LONG>(h)};
    // 모니터를 뺐거나 배치를 바꿔 화면 밖이면 기본 위치를 쓴다.
    if (w > 0 && h > 0 && MonitorFromRect(&r, MONITOR_DEFAULTTONULL)) {
      widget_rect_ = r;
      has_widget_rect_ = true;
    }
  }

  // 단축키가 이미 다른 앱에 있으면 실패하지만, 트레이 아이콘으로 열 수 있으니 그냥 둔다.
  RegisterHotKey(hwnd_, kHotkeyId, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'R');

  // 다른 앱이 앞으로 올 때만 불린다(폴링 없음).
  hook_ = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND,
                          nullptr, OnWinEvent, 0, 0,
                          WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
}

DesktopWidget::~DesktopWidget() {
  if (hook_) UnhookWinEvent(hook_);
  UnregisterHotKey(hwnd_, kHotkeyId);
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  g_widget = nullptr;
}

double DesktopWidget::Scale() const {
  return FlutterDesktopGetDpiForHWND(hwnd_) / 96.0;
}

LONG DesktopWidget::Px(int logical) const {
  return static_cast<LONG>(logical * Scale() + 0.5);
}

RECT DesktopWidget::WorkAreaFor(const RECT& r) const {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST), &info);
  return info.rcWork;
}

RECT DesktopWidget::DefaultWidgetRect() const {
  POINT origin{0, 0};
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY), &info);
  const RECT& wa = info.rcWork;
  LONG w = Px(kWidgetW), h = Px(kWidgetH), m = Px(kMargin);
  return RECT{wa.right - w - m, wa.top + m, wa.right - m, wa.top + m + h};
}

RECT DesktopWidget::PopupRect() const {
  POINT cursor{};
  GetCursorPos(&cursor);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST), &info);
  const RECT& wa = info.rcWork;
  LONG w = Px(kPopupW), h = Px(kPopupH), m = Px(12);
  return RECT{wa.right - w - m, wa.bottom - h - m, wa.right - m,
              wa.bottom - m};
}

RECT DesktopWidget::FullRect() const {
  RECT current{};
  GetWindowRect(hwnd_, &current);
  RECT wa = WorkAreaFor(current);
  LONG w = Px(kFullW), h = Px(kFullH);
  if (w > wa.right - wa.left) w = wa.right - wa.left;
  if (h > wa.bottom - wa.top) h = wa.bottom - wa.top;
  LONG x = wa.left + (wa.right - wa.left - w) / 2;
  LONG y = wa.top + (wa.bottom - wa.top - h) / 2;
  return RECT{x, y, x + w, y + h};
}

RECT DesktopWidget::ClampToWorkArea(RECT r) const {
  RECT wa = WorkAreaFor(r);
  LONG w = r.right - r.left, h = r.bottom - r.top;
  if (r.left < wa.left) r.left = wa.left;
  if (r.top < wa.top) r.top = wa.top;
  if (r.left + w > wa.right) r.left = wa.right - w;
  if (r.top + h > wa.bottom) r.top = wa.bottom - h;
  r.right = r.left + w;
  r.bottom = r.top + h;
  return r;
}

RECT DesktopWidget::SnapToEdges(RECT r) const {
  RECT wa = WorkAreaFor(r);
  LONG t = Px(kSnap);
  LONG w = r.right - r.left, h = r.bottom - r.top;
  if (std::labs(r.left - wa.left) < t) {
    r.left = wa.left;
  } else if (std::labs(r.right - wa.right) < t) {
    r.left = wa.right - w;
  }
  if (std::labs(r.top - wa.top) < t) {
    r.top = wa.top;
  } else if (std::labs(r.bottom - wa.bottom) < t) {
    r.top = wa.bottom - h;
  }
  r.right = r.left + w;
  r.bottom = r.top + h;
  return r;
}

void DesktopWidget::ApplyStyle(bool full) {
  LONG_PTR style = GetWindowLongPtr(hwnd_, GWL_STYLE);
  LONG_PTR ex = GetWindowLongPtr(hwnd_, GWL_EXSTYLE);
  style &= ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW | WS_POPUP);
  ex &= ~static_cast<LONG_PTR>(WS_EX_TOOLWINDOW | WS_EX_APPWINDOW);
  if (full) {
    style |= WS_OVERLAPPEDWINDOW;
    ex |= WS_EX_APPWINDOW;
  } else {
    // 테두리는 WM_NCCALCSIZE에서 없앤다. WS_THICKFRAME은 크기 조절과 그림자 때문에 둔다.
    style |= WS_POPUP | WS_THICKFRAME;
    ex |= WS_EX_TOOLWINDOW;
  }
  SetWindowLongPtr(hwnd_, GWL_STYLE, style);
  SetWindowLongPtr(hwnd_, GWL_EXSTYLE, ex);

  int corner = kCornerRound;
  DwmSetWindowAttribute(hwnd_, kCornerAttr, &corner, sizeof(corner));
  MARGINS margins = full ? MARGINS{0, 0, 0, 0} : MARGINS{0, 0, 0, 1};
  DwmExtendFrameIntoClientArea(hwnd_, &margins);
  style_full_ = full;
}

void DesktopWidget::SetEfficiency(bool efficient) {
  PROCESS_POWER_THROTTLING_STATE state{};
  state.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
  state.ControlMask = PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
  state.StateMask = efficient ? PROCESS_POWER_THROTTLING_EXECUTION_SPEED : 0;
  SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state,
                        sizeof(state));
  SetPriorityClass(GetCurrentProcess(), efficient ? BELOW_NORMAL_PRIORITY_CLASS
                                                  : NORMAL_PRIORITY_CLASS);
}

void DesktopWidget::ApplyInitial() {
  if (!has_widget_rect_) widget_rect_ = DefaultWidgetRect();
  ApplyStyle(false);
  const RECT& r = widget_rect_;
  SetWindowPos(hwnd_, HWND_BOTTOM, r.left, r.top, r.right - r.left,
               r.bottom - r.top, SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void DesktopWidget::ShowFirst() { SetMode(Mode::kWidget); }

void DesktopWidget::SetMode(Mode mode) {
  bool full = mode == Mode::kFull;
  bool was_visible = IsWindowVisible(hwnd_) != FALSE;
  // 작업 표시줄에 나올지(WS_EX_TOOLWINDOW)는 숨긴 상태에서 바꿔야 반영된다.
  if (full != style_full_) {
    if (was_visible) ShowWindow(hwnd_, SW_HIDE);
    ApplyStyle(full);
  }
  if (mode == Mode::kWidget || mode == Mode::kHidden) rest_mode_ = mode;
  mode_ = mode;
  raised_ = false;
  SetEfficiency(mode == Mode::kWidget || mode == Mode::kHidden);

  const UINT common = SWP_FRAMECHANGED | SWP_SHOWWINDOW;
  switch (mode) {
    case Mode::kWidget: {
      RECT r = ClampToWorkArea(widget_rect_);
      widget_rect_ = r;
      // 팝업에서 돌아올 때 맨 위 속성을 먼저 뗀다.
      SetWindowPos(hwnd_, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      SetWindowPos(hwnd_, bottom_ ? HWND_BOTTOM : HWND_TOP, r.left, r.top,
                   r.right - r.left, r.bottom - r.top, common | SWP_NOACTIVATE);
      break;
    }
    case Mode::kPopup: {
      RECT r = PopupRect();
      SetWindowPos(hwnd_, HWND_TOPMOST, r.left, r.top, r.right - r.left,
                   r.bottom - r.top, common);
      SetForegroundWindow(hwnd_);
      break;
    }
    case Mode::kFull: {
      RECT r = FullRect();
      SetWindowPos(hwnd_, HWND_NOTOPMOST, r.left, r.top, r.right - r.left,
                   r.bottom - r.top, common);
      SetForegroundWindow(hwnd_);
      break;
    }
    case Mode::kHidden:
      ShowWindow(hwnd_, SW_HIDE);
      break;
  }
  NotifyState();
}

void DesktopWidget::TogglePopup() {
  if (mode_ == Mode::kPopup) {
    SetMode(rest_mode_);
    return;
  }
  // 팝업이 열린 채 트레이 아이콘을 누르면 "다른 곳 클릭"으로 먼저 닫힌다. 그 직후의
  // 클릭으로 다시 열리지 않게 잠깐 무시한다.
  if (GetTickCount64() - popup_closed_at_ < 400) return;
  SetMode(Mode::kPopup);
}

void DesktopWidget::OnForegroundChanged(HWND foreground) {
  if (mode_ != Mode::kWidget || !bottom_) return;
  // Win+D나 바탕화면 클릭으로 바탕화면이 앞에 오면 위젯을 그 위로 잠시 올린다.
  // 바탕화면 고정 위젯이 바탕화면 보기에서 사라지지 않게 하는 것.
  if (IsDesktopWindow(foreground)) {
    if (!raised_) {
      raised_ = true;
      SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
  } else if (raised_) {
    raised_ = false;
    SetWindowPos(hwnd_, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    SetWindowPos(hwnd_, HWND_BOTTOM, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
}

std::optional<LRESULT> DesktopWidget::HandleMessage(HWND, UINT message,
                                                    WPARAM wparam,
                                                    LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      // 위젯과 팝업은 창 전체가 내용(테두리, 제목 표시줄 없음).
      if (wparam && !style_full_) return 0;
      break;

    case WM_WINDOWPOSCHANGING:
      if (mode_ == Mode::kWidget && bottom_ && !raised_) {
        auto* pos = reinterpret_cast<WINDOWPOS*>(lparam);
        if (!(pos->flags & SWP_NOZORDER)) pos->hwndInsertAfter = HWND_BOTTOM;
      }
      break;

    case WM_MOUSEACTIVATE:
      // 바탕화면 고정 위젯은 눌러도 활성화되지 않는다. 체크는 그대로 된다.
      if (mode_ == Mode::kWidget && bottom_) return MA_NOACTIVATE;
      break;

    case WM_ACTIVATE:
      if (mode_ == Mode::kPopup && LOWORD(wparam) == WA_INACTIVE) {
        PostMessage(hwnd_, kMsgClosePopup, 0, 0);
      }
      break;

    case kMsgClosePopup:
      if (mode_ == Mode::kPopup) {
        popup_closed_at_ = GetTickCount64();
        SetMode(rest_mode_);
      }
      return 0;

    case kMsgQuit:
      // 창을 없애면 이 객체도 지워지므로 그 뒤로는 멤버를 건드리지 않는다.
      DestroyWindow(hwnd_);
      return 0;

    case kMsgShowFull:
      SetMode(Mode::kFull);
      return 0;

    case WM_HOTKEY:
      if (wparam == static_cast<WPARAM>(kHotkeyId)) {
        TogglePopup();
        return 0;
      }
      break;

    case WM_MOVING:
      if (mode_ == Mode::kWidget) {
        auto* r = reinterpret_cast<RECT*>(lparam);
        *r = SnapToEdges(*r);
        return TRUE;
      }
      break;

    case WM_EXITSIZEMOVE:
      if (mode_ == Mode::kWidget) SaveWidgetRect();
      break;

    case WM_GETMINMAXINFO:
      if (!style_full_) {
        auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
        info->ptMinTrackSize.x = Px(kMinW);
        info->ptMinTrackSize.y = Px(kMinH);
        return 0;
      }
      break;

    case WM_CLOSE:
      // X나 Alt+F4는 앱을 끄지 않는다. 전체 앱과 팝업은 위젯으로, 위젯은 숨김으로.
      if (mode_ == Mode::kWidget) {
        SetMode(Mode::kHidden);
      } else if (mode_ != Mode::kHidden) {
        SetMode(rest_mode_);
      }
      return 0;
  }
  return std::nullopt;
}

void DesktopWidget::SaveWidgetRect() {
  RECT r{};
  if (!GetWindowRect(hwnd_, &r)) return;
  widget_rect_ = r;
  has_widget_rect_ = true;
  WriteDword(L"X", static_cast<DWORD>(r.left));
  WriteDword(L"Y", static_cast<DWORD>(r.top));
  WriteDword(L"W", static_cast<DWORD>(r.right - r.left));
  WriteDword(L"H", static_cast<DWORD>(r.bottom - r.top));
}

void DesktopWidget::SaveBottom() const { WriteDword(L"Bottom", bottom_ ? 1 : 0); }

bool DesktopWidget::GetAutostart() const {
  return RegGetValue(HKEY_CURRENT_USER, kRunKey, kRunValue, RRF_RT_REG_SZ,
                     nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

void DesktopWidget::SetAutostart(bool enabled) const {
  if (!enabled) {
    RegDeleteKeyValue(HKEY_CURRENT_USER, kRunKey, kRunValue);
    return;
  }
  wchar_t path[MAX_PATH * 2] = {};
  DWORD len = GetModuleFileName(nullptr, path, MAX_PATH * 2);
  if (len == 0 || len >= MAX_PATH * 2) return;
  std::wstring command = L"\"" + std::wstring(path, len) + L"\" --autostart";
  RegSetKeyValue(HKEY_CURRENT_USER, kRunKey, kRunValue, REG_SZ, command.c_str(),
                 static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
}

flutter::EncodableValue DesktopWidget::StateValue() const {
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("mode"),
       flutter::EncodableValue(ModeName(static_cast<int>(mode_)))},
      {flutter::EncodableValue("bottom"), flutter::EncodableValue(bottom_)},
      {flutter::EncodableValue("autostart"),
       flutter::EncodableValue(GetAutostart())},
  });
}

void DesktopWidget::NotifyState() {
  channel_->InvokeMethod("state",
                         std::make_unique<flutter::EncodableValue>(StateValue()));
}

void DesktopWidget::ReleaseMouseToFlutter() {
  // 이동이나 크기 조절이 끝나면 Flutter는 마우스를 뗀 것을 모른다. 대신 알려 준다.
  HWND child = GetWindow(hwnd_, GW_CHILD);
  if (!child) return;
  POINT p{};
  GetCursorPos(&p);
  ScreenToClient(child, &p);
  PostMessage(child, WM_LBUTTONUP, 0, MAKELPARAM(p.x, p.y));
}

void DesktopWidget::HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableValue* args = call.arguments();

  if (method == "getState") {
    result->Success(StateValue());
  } else if (method == "setMode") {
    const auto* name = args ? std::get_if<std::string>(args) : nullptr;
    if (!name) {
      result->Error("bad_args", "mode needed");
      return;
    }
    Mode mode = *name == "popup"    ? Mode::kPopup
                : *name == "full"   ? Mode::kFull
                : *name == "hidden" ? Mode::kHidden
                                    : Mode::kWidget;
    result->Success();
    SetMode(mode);
  } else if (method == "togglePopup") {
    result->Success();
    TogglePopup();
  } else if (method == "setBottom") {
    const auto* value = args ? std::get_if<bool>(args) : nullptr;
    if (!value) {
      result->Error("bad_args", "bool needed");
      return;
    }
    bottom_ = *value;
    SaveBottom();
    result->Success();
    if (mode_ == Mode::kWidget) {
      SetMode(Mode::kWidget);
    } else {
      NotifyState();
    }
  } else if (method == "setAutostart") {
    const auto* value = args ? std::get_if<bool>(args) : nullptr;
    if (!value) {
      result->Error("bad_args", "bool needed");
      return;
    }
    SetAutostart(*value);
    result->Success();
    NotifyState();
  } else if (method == "startDrag" || method == "startResize") {
    result->Success();
    if (mode_ == Mode::kFull) return;
    ReleaseCapture();
    // 창 이동/크기 조절은 Windows가 직접 한다(가장자리 붙기는 WM_MOVING에서).
    WPARAM command = method == "startDrag"
                         ? static_cast<WPARAM>(SC_MOVE | HTCAPTION)
                         : static_cast<WPARAM>(SC_SIZE | WMSZ_BOTTOMRIGHT);
    SendMessage(hwnd_, WM_SYSCOMMAND, command, 0);
    ReleaseMouseToFlutter();
  } else if (method == "activate") {
    // 위젯의 입력칸을 눌렀을 때만 키보드를 받으려고 활성화한다.
    SetForegroundWindow(hwnd_);
    result->Success();
  } else if (method == "quit") {
    result->Success();
    PostMessage(hwnd_, kMsgQuit, 0, 0);
  } else {
    result->NotImplemented();
  }
}
