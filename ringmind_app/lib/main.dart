import 'package:material_ui/material_ui.dart';

import 'services/app_controller.dart';
import 'theme/app_theme.dart';
import 'ui/app_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RingMindApp());
}

class RingMindApp extends StatefulWidget {
  const RingMindApp({super.key, this.controller});

  final AppController? controller;

  @override
  State<RingMindApp> createState() => _RingMindAppState();
}

class _RingMindAppState extends State<RingMindApp> {
  late final AppController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? AppController();
    _controller.initialize();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: '指尖记忆 · SR116',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildLightTheme(careMode: _controller.careModeEnabled),
          home: AppShell(controller: _controller),
        );
      },
    );
  }
}
