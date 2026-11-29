import 'package:material_ui/material_ui.dart';

import 'reminders/memo_page.dart';

void main() {
  runApp(const MainApp());
}

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) {
    const paper = Color(0xFFF5F4ED);
    const ink = Color(0xFF1B372E);
    return MaterialApp(
      title: '日记与备忘',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: ink, surface: paper),
        scaffoldBackgroundColor: paper,
        inputDecorationTheme: const InputDecorationThemeData(
          border: OutlineInputBorder(),
        ),
      ),
      home: const MemoPage(),
    );
  }
}
