import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart' as tray;

/// PC 창의 상태.
///  - widget: 바탕화면 위젯(테두리 없음, 작업 표시줄에 안 나옴)
///  - popup: 트레이 아이콘이나 Ctrl+Alt+R로 여는 패널(다른 곳을 누르면 닫힘)
///  - full: 전체 앱
///  - hidden: 위젯을 숨긴 상태(트레이에서 다시 연다)
enum DesktopMode { widget, popup, full, hidden }

/// PC(Windows) 창과 알림 영역(트레이) 아이콘.
/// 창 모양, 바탕화면 고정, 단축키, 위치 기억, 시작 시 실행은 네이티브(windows/runner/desktop_widget.cpp)가
/// 하고, 여기서는 채널로 부르고 상태를 받아 화면과 트레이 메뉴에 반영한다.
class DesktopWindow extends ChangeNotifier {
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static const _channel = MethodChannel('routining/desktop');

  DesktopMode mode = DesktopMode.widget;

  /// 바탕화면에 고정: 켜면 위젯이 늘 모든 창 아래에 있다.
  bool bottom = true;

  /// Windows를 켜면 위젯으로 시작.
  bool autostart = false;

  tray.TrayIcon? _tray;
  tray.MenuItem? _widgetItem;
  tray.MenuItem? _bottomItem;
  tray.MenuItem? _autostartItem;

  bool get isFull => mode == DesktopMode.full;

  void init() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'state') _read(call.arguments);
    });
    _channel.invokeMethod<Object?>('getState').then(_read, onError: (Object e) => debugPrint('위젯 상태를 읽지 못했다: $e'));
    _initTray();
  }

  void _read(Object? value) {
    if (value is! Map) return;
    mode = DesktopMode.values.asNameMap()[value['mode']] ?? mode;
    bottom = value['bottom'] == true;
    autostart = value['autostart'] == true;
    _syncTray();
    notifyListeners();
  }

  void _initTray() {
    final icon = tray.TrayIcon.create();
    if (icon == null) {
      debugPrint('트레이 아이콘을 만들지 못했다');
      return;
    }
    icon.icon = tray.ImageAsset.fromAsset('assets/tray_icon.png');
    icon.setTooltip('루티닝 (Ctrl+Alt+R)');
    icon.addListener((event) {
      if (event is tray.TrayIconClickedEvent) togglePopup();
    });
    final menu = tray.Menu.create()!;
    tray.MenuItem add(String label, VoidCallback onClick, {bool check = false}) {
      final item = tray.MenuItem.createWithLabelAndType(
        label,
        check ? tray.MenuItemType.checkbox : tray.MenuItemType.normal,
      )!;
      item.addListener((e) {
        if (e is tray.MenuItemClickedEvent) onClick();
      });
      menu.addItem(item);
      return item;
    }

    add('열기', togglePopup);
    add('전체 앱', () => setMode(DesktopMode.full));
    menu.addSeparator();
    _widgetItem = add('바탕화면 위젯 보이기', () => setWidgetVisible(mode == DesktopMode.hidden), check: true);
    _bottomItem = add('항상 모든 창 아래에 두기', () => setBottom(!bottom), check: true);
    _autostartItem = add('Windows 시작 시 실행', () => setAutostart(!autostart), check: true);
    menu.addSeparator();
    add('종료', quit);
    icon.setContextMenu(menu);
    icon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
    icon.setVisible(true);
    _tray = icon;
    _syncTray();
  }

  void _syncTray() {
    tray.MenuItemState s(bool on) => on ? tray.MenuItemState.checked : tray.MenuItemState.unchecked;
    _widgetItem?.state = s(mode != DesktopMode.hidden);
    _bottomItem?.state = s(bottom);
    _autostartItem?.state = s(autostart);
  }

  Future<void> _invoke(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // 테스트처럼 네이티브가 없는 환경.
    }
  }

  void setMode(DesktopMode value) => _invoke('setMode', value.name);
  void togglePopup() => _invoke('togglePopup');
  void setWidgetVisible(bool visible) => setMode(visible ? DesktopMode.widget : DesktopMode.hidden);
  void setBottom(bool value) => _invoke('setBottom', value);
  void setAutostart(bool value) => _invoke('setAutostart', value);

  /// 위젯 머리 부분을 끌면 창을 옮긴다(화면 가장자리에 붙는다).
  void startDrag() => _invoke('startDrag');

  /// 오른쪽 아래 손잡이를 끌면 크기를 바꾼다.
  void startResize() => _invoke('startResize');

  /// 바탕화면 고정 위젯은 눌러도 키보드를 받지 않으므로, 입력칸을 누르면 이걸 불러 활성화한다.
  void activate() => _invoke('activate');

  void quit() {
    _tray?.dispose();
    _tray = null;
    _invoke('quit');
  }
}
