import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart';

/// PC(Windows) 창과 알림 영역(트레이) 아이콘.
///  - 처음에는 작은 미니 창으로 뜨고 항상 위에 둔다.
///  - 창의 X를 누르면 끄지 않고 트레이로 숨긴다. 트레이 아이콘을 누르면 다시 보인다.
///  - 트레이 메뉴(오른쪽 클릭)로 미니 창, 전체 앱, 종료를 고른다.
class DesktopWindow extends ChangeNotifier {
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static const miniSize = Size(380, 600);
  static const fullSize = Size(1000, 760);

  bool compact = true;
  bool pinned = true;
  tray.TrayIcon? _tray;

  Window get _window => WindowManager.instance.getCurrent()!;

  void init() {
    final w = _window;
    w.title = '루티닝';
    w.addListener((event) {
      if (event is WindowCloseRequestedEvent) {
        event.request.cancel();
        w.hide();
      }
    });
    _apply();
    w.center();

    final icon = tray.TrayIcon.create();
    if (icon == null) {
      // 트레이를 만들지 못하면 X로 숨긴 창을 다시 열 길이 없으므로, 닫기를 그대로 둔다.
      debugPrint('트레이 아이콘을 만들지 못했다');
      return;
    }
    icon.icon = tray.ImageAsset.fromAsset('assets/tray_icon.png');
    icon.setTooltip('루티닝');
    icon.addListener((event) {
      if (event is tray.TrayIconClickedEvent) toggleVisible();
    });
    final menu = tray.Menu.create()!;
    void add(String label, VoidCallback onClick) {
      final item = tray.MenuItem.createWithLabelAndType(label, tray.MenuItemType.normal)!;
      item.addListener((e) {
        if (e is tray.MenuItemClickedEvent) onClick();
      });
      menu.addItem(item);
    }

    add('미니 창', () => setCompact(true));
    add('전체 앱', () => setCompact(false));
    menu.addSeparator();
    add('종료', quit);
    icon.setContextMenu(menu);
    icon.setContextMenuTrigger(tray.ContextMenuTrigger.rightClicked);
    icon.setVisible(true);
    _tray = icon;
  }

  void _apply() {
    final w = _window;
    w.setSize((compact ? miniSize : fullSize).toNative(), false);
    w.isAlwaysOnTop = compact && pinned;
    w.show();
    w.focus();
  }

  void setCompact(bool value) {
    compact = value;
    _apply();
    notifyListeners();
  }

  void togglePin() {
    pinned = !pinned;
    _window.isAlwaysOnTop = compact && pinned;
    notifyListeners();
  }

  void toggleVisible() {
    final w = _window;
    if (w.isVisible) {
      w.hide();
    } else {
      w.show();
      w.focus();
    }
  }

  void quit() {
    _tray?.dispose();
    exit(0);
  }
}
