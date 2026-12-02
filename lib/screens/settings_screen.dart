import 'package:flutter/material.dart';

import '../services/api_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ApiService api = ApiService();
  final TextEditingController keyController = TextEditingController();

  bool saving = false;
  bool checking = false;
  bool keySaved = false;
  bool hideKey = true;

  String message = '';
  bool messageIsError = false;

  Map<String, dynamic>? backend;

  @override
  void initState() {
    super.initState();
    loadSettings();
  }

  @override
  void dispose() {
    keyController.dispose();
    super.dispose();
  }

  // LOAD SAVED KEY STATUS

  Future<void> loadSettings() async {
    try {
      final key = await api.getOwnerKey();

      if (!mounted) return;

      setState(() {
        keySaved = key != null && key.trim().isNotEmpty;
      });

      if (keySaved) {
        await testConnection();
      }
    } catch (e) {
      showMessage('An kasa karanta settings: $e', error: true);
    }
  }

  // SAVE OWNER KEY

  Future<void> saveKey() async {
    final key = keyController.text.trim();

    if (key.isEmpty) {
      showMessage('Da fatan za ka saka Owner Key.', error: true);
      return;
    }

    setState(() {
      saving = true;
      message = '';
    });

    try {
      await api.saveOwnerKey(key);

      if (!mounted) return;

      keyController.clear();

      setState(() {
        keySaved = true;
      });

      showMessage('An adana Owner Key cikin amintaccen ajiyar Android.');

      await testConnection();
    } catch (e) {
      showMessage('An kasa adana key: $e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          saving = false;
        });
      }
    }
  }

  // TEST BACKEND CONNECTION

  Future<void> testConnection() async {
    if (checking) return;

    setState(() {
      checking = true;
      backend = null;
    });

    try {
      final result = await api.status();

      if (!mounted) return;

      setState(() {
        backend = result;
        keySaved = true;
      });

      showMessage('An samu nasarar haɗawa da MAFIX backend.');
    } catch (e) {
      if (!mounted) return;

      setState(() {
        backend = null;
      });

      showMessage('Haɗin backend bai yi nasara ba: $e', error: true);
    } finally {
      if (mounted) {
        setState(() {
          checking = false;
        });
      }
    }
  }

  // REMOVE OWNER KEY

  Future<void> removeKey() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cire Owner Key?'),
        content: const Text(
          'Idan ka cire key, app ba zai iya haɗawa da backend ba '
          'sai ka sake saka shi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('A'a'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cire key'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await api.clearOwnerKey();

      if (!mounted) return;

      setState(() {
        keySaved = false;
        backend = null;
        keyController.clear();
      });

      showMessage('An cire Owner Key daga ajiyar Android.');
    } catch (e) {
      showMessage('An kasa cire key: $e', error: true);
    }
  }

  // MESSAGE

  void showMessage(String text, {bool error = false}) {
    if (!mounted) return;

    setState(() {
      message = text;
      messageIsError = error;
    });
  }

  // BACKEND INFORMATION

  Widget informationRow(String label, dynamic value) {
    if (value == null || value.toString().isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 115,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: SelectableText(value.toString()),
          ),
        ],
      ),
    );
  }

  Widget backendCard() {
    final online = backend != null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  online ? Icons.cloud_done : Icons.cloud_off,
                  color: online ? Colors.green : Colors.red,
                  size: 30,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Backend connection',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                        ),
                      ),
                      Text(
                        checking
                            ? 'Ana duba haɗi...'
                            : online
                                ? 'Connected'
                                : 'Not connected',
                        style: TextStyle(
                          color: online ? Colors.green : Colors.red,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: checking || !keySaved
                      ? null
                      : testConnection,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Sake gwada haɗi',
                ),
              ],
            ),
            if (checking) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (backend != null) ...[
              const Divider(height: 24),
              informationRow('Service', backend!['service']),
              informationRow('Version', backend!['version']),
              informationRow('Status', backend!['status']),
              informationRow('Storage', backend!['storage']),
              informationRow('R2', backend!['r2']),
              informationRow('Total jobs', backend!['jobs_total']),
              informationRow('Server time', backend!['time']),
            ],
          ],
        ),
      ),
    );
  }

  // OWNER KEY CARD

  Widget ownerKeyCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_outline, size: 26),
                SizedBox(width: 10),
                Text(
                  'MAFIX Owner Key',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Wannan key ne da app ke amfani da shi wajen '
              'shiga MAFIX Cartoon Engine. Ana adana shi a '
              'Android Secure Storage.',
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: keySaved
                    ? Colors.green.withValues(alpha: 0.08)
                    : Colors.orange.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    keySaved ? Icons.verified_user : Icons.warning_amber,
                    color: keySaved ? Colors.green : Colors.orange,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      keySaved
                          ? 'Owner Key yana cikin ajiyar Android.'
                          : 'Ba a saka Owner Key ba tukuna.',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: keyController,
              obscureText: hideKey,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Saka MAFIX Owner Key',
                hintText: 'Owner Key',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  onPressed: () {
                    setState(() {
                      hideKey = !hideKey;
                    });
                  },
                  icon: Icon(
                    hideKey ? Icons.visibility : Icons.visibility_off,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: saving ? null : saveKey,
                icon: const Icon(Icons.save),
                label: Text(
                  saving ? 'Ana adanawa...' : 'SAVE OWNER KEY',
                ),
              ),
            ),
            if (keySaved) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: removeKey,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('REMOVE SAVED KEY'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // BACKEND ADDRESS

  Widget backendAddressCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.dns_outlined),
                SizedBox(width: 10),
                Text(
                  'Backend server',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const SelectableText(
              'https://mafix-cartoon-engine.idrisatijjani41.workers.dev',
            ),
            const SizedBox(height: 8),
            const Text(
              'Wannan shi ne adireshin backend da app ke amfani da shi.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  // SECURITY INFORMATION

  Widget securityCard() {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.security),
                SizedBox(width: 10),
                Text(
                  'Security information',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            SizedBox(height: 12),
            Text('• Kada ka tura Owner Key ga wani.'),
            Text('• Kada ka saka key cikin GitHub source code.'),
            Text('• Ana adana key ta Android Secure Storage.'),
            Text('• Idan ka cire key, sai ka sake saka shi kafin amfani.'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('MAFIX Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Backend management',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Sarrafa tsaro da haɗin MAFIX AI da Cartoon Engine.',
          ),
          const SizedBox(height: 16),

          ownerKeyCard(),

          const SizedBox(height: 12),

          backendCard(),

          const SizedBox(height: 12),

          backendAddressCard(),

          const SizedBox(height: 12),

          securityCard(),

          if (message.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: messageIsError
                    ? Colors.red.withValues(alpha: 0.08)
                    : Colors.green.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                message,
                style: TextStyle(
                  color: messageIsError ? Colors.red : Colors.green,
                ),
              ),
            ),
          ],
          const SizedBox(height: 30),
        ],
      ),
    );
  }
          }
