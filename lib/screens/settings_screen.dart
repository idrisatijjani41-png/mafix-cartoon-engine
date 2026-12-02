import 'package:flutter/material.dart';
import '../services/api_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override State<SettingsScreen> createState() => _SettingsScreenState();
}
class _SettingsScreenState extends State<SettingsScreen> {
  final keyController = TextEditingController();
  bool saving = false;
  String message = '';
  @override void dispose() { keyController.dispose(); super.dispose(); }
  Future<void> save() async {
    if (keyController.text.trim().isEmpty) { setState(() => message = 'Shigar da Owner Key.'); return; }
    setState(() => saving = true);
    try {
      await ApiService().saveOwnerKey(keyController.text);
      keyController.clear();
      setState(() => message = 'An ajiye key cikin secure storage na Android.');
    } catch (e) { setState(() => message = 'An samu kuskure: $e'); }
    finally { setState(() => saving = false); }
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Settings')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Backend security', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
      const Text('Saka MAFIX_OWNER_KEY. Ana adana shi a Android secure storage; ba a rubuta shi a source code ko SharedPreferences. Kada ka tura key ɗin a chat.'),
      const SizedBox(height: 16),
      TextField(controller: keyController, obscureText: true, autocorrect: false, decoration: const InputDecoration(labelText: 'MAFIX Owner Key', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      FilledButton(onPressed: saving ? null : save, child: Text(saving ? 'Saving...' : 'Save key')),
      if (message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message)),
    ]),
  );
}
