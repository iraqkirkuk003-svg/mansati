import 'package:nexa/features/account/profile_screen.dart';
import 'package:nexa/features/history/history_screen.dart';
import 'package:nexa/screens/settings_screen.dart';

import '../test/helpers/crawl.dart';

void main() => crawlScreens({
      'الإعدادات': () => const SettingsScreen(),
      'السجل': () => const HistoryScreen(),
      'الملف الشخصي': () => const ProfileScreen(),
    });
