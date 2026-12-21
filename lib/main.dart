import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'app/app_dependencies.dart';
import 'app/desktop_window.dart';
import 'app/widget_background.dart';
import 'data/services/cloud_backend.dart';
import 'data/services/home_widget_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: cloudUrl, publishableKey: cloudKey);
  final deps = await AppDependencies.create();
  if (HomeWidgetService.supported) {
    await HomeWidgetService.configure();
    await HomeWidget.registerInteractivityCallback(widgetBackgroundCallback);
  }
  final desktop = DesktopWindow.supported ? (DesktopWindow()..init()) : null;
  runApp(RoutiningApp(deps: deps, desktop: desktop));
}
