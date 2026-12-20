import 'package:flutter/material.dart';
import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MafixApp());
}

class MafixApp extends StatelessWidget {
  const MafixApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MAFIX Stickman',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4)),
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xFFF7F6FA),
    ),
    home: const HomeScreen(),
  );
}
