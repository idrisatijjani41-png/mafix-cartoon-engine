import 'package:flutter/material.dart';

import '../services/owner_key_store.dart';
import '../stickman_engine/stickman_screen.dart';

/// Entry point of the Stickman-only app.
///
/// Loads the saved Owner Key. Without one it asks for it once, then opens
/// the Stickman prompt screen directly.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final OwnerKeyStore _store = OwnerKeyStore();
  final TextEditingController _keyController = TextEditingController();

  bool _loading = true;
  bool _hide = true;
  String? _ownerKey;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final key = await _store.read();

      if (!mounted) return;

      setState(() {
        _ownerKey = key;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = 'An kasa karanta Owner Key: $error';
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    final key = _keyController.text.trim();

    if (key.length < 8) {
      setState(() => _error = 'Rubuta cikakken Owner Key.');
      return;
    }

    try {
      await _store.save(key);

      if (!mounted) return;

      setState(() {
        _ownerKey = key;
        _error = '';
      });
    } catch (error) {
      if (!mounted) return;

      setState(() => _error = 'An kasa ajiye Owner Key: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final key = _ownerKey;

    if (key != null) {
      return StickmanScreen(ownerKey: key);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('MAFIX Stickman')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Saka MAFIX Owner Key sau ɗaya. Za a ajiye shi lafiya a wayarka.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _keyController,
              obscureText: _hide,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'MAFIX Owner Key',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _hide ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _hide = !_hide),
                ),
              ),
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(_error, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _save,
              child: const Text('Ajiye kuma ci gaba'),
            ),
          ],
        ),
      ),
    );
  }
}
