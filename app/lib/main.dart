import 'package:flutter/widgets.dart';

import 'app.dart';
import 'core/guard/guard_bridge.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(BearTimeApp(guard: ChannelGuardBridge()));
}
