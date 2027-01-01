import 'package:material_ui/material_ui.dart';

import 'haven_lock.dart';
import 'haven_screen.dart';
import 'haven_setup.dart';
import 'pin_pad.dart';
import '../../shared/messages.dart';

/// Haven's settings, behind the PIN once more: an open Haven left on a table
/// must not be enough to change its lock.
class HavenSettingsScreen extends StatefulWidget {
  const HavenSettingsScreen({super.key, required this.lock});

  final HavenLock lock;

  @override
  State<HavenSettingsScreen> createState() => _HavenSettingsScreenState();
}

class _HavenSettingsScreenState extends State<HavenSettingsScreen> {
  bool _confirmed = false;
  bool _busy = false;
  String? _problem;

  HavenLock get _lock => widget.lock;

  Future<void> _confirm(String pin) async {
    String? problem;
    try {
      switch (await _lock.confirmPin(pin)) {
        case PinResult.opened:
          if (mounted) setState(() => _confirmed = true);
          return;
        case PinResult.wrong:
          problem = 'Wrong PIN.';
        case PinResult.waiting:
          problem =
              'Too many wrong tries. Try again in '
              '${waitLabel(_lock.pinWait)}.';
      }
    } on HavenFailure catch (error) {
      problem = error.message;
    }
    if (mounted) setState(() => _problem = problem);
  }

  Future<void> _change(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on HavenFailure catch (error) {
      if (mounted) _tell(error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _tell(String message) => showMessage(context, message);

  Future<void> _changePin() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (route) => Scaffold(
          appBar: AppBar(title: const Text('Change PIN')),
          body: SafeArea(
            child: ChoosePin(
              computer: _lock.onComputer,
              title: 'Choose a new PIN',
              onChosen: (pin) async {
                await _lock.changePin(pin);
                if (route.mounted) Navigator.pop(route, true);
              },
            ),
          ),
        ),
      ),
    );
    if (done == true && mounted) _tell('PIN changed.');
  }

  Future<void> _newCode() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Make a new recovery code?'),
        content: const Text('The code you have now will stop working.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Make a new code'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _change(() async {
      final code = await _lock.renewCode();
      if (mounted) {
        await showNewCode(context, code, computer: _lock.onComputer);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Haven settings')),
    body: SafeArea(
      top: false,
      child: !_confirmed
          ? PinPad(
              title: 'Enter your PIN to change settings',
              message: _problem,
              problem: _problem != null,
              onSubmit: _confirm,
            )
          : ListenableBuilder(
              listenable: _lock,
              builder: (context, _) => ListView(
                children: [
                  ListTile(
                    leading: const Icon(Icons.pin_outlined),
                    title: const Text('Change PIN'),
                    onTap: _busy ? null : _changePin,
                  ),
                  if (!_lock.onComputer)
                    SwitchListTile(
                      secondary: const Icon(Icons.fingerprint),
                      title: const Text('Open with a fingerprint'),
                      subtitle: Text(
                        _lock.fingerprintStale
                            ? 'Turned off because the fingerprints on this phone '
                                  'changed. Any saved fingerprint will open Haven.'
                            : _lock.fingerprintOffered || _lock.fingerprintOn
                            ? 'Any fingerprint saved on this phone will open '
                                  'Haven.'
                            : 'This phone has no fingerprint ready to use.',
                      ),
                      value: _lock.fingerprintOn,
                      onChanged:
                          _busy ||
                              !(_lock.fingerprintOffered || _lock.fingerprintOn)
                          ? null
                          : (on) => _change(() => _lock.setFingerprint(on)),
                    ),
                  ListTile(
                    leading: const Icon(Icons.key_outlined),
                    title: const Text('New recovery code'),
                    subtitle: const Text('If you lost the one you saved'),
                    onTap: _busy ? null : _newCode,
                  ),
                  const Divider(),
                  const ListTile(
                    title: Text('Lock Haven when PORTA leaves the screen'),
                  ),
                  RadioGroup<HavenAutoLock>(
                    groupValue: _lock.autoLock,
                    onChanged: (value) {
                      if (value != null) {
                        _change(() => _lock.setAutoLock(value));
                      }
                    },
                    child: Column(
                      children: [
                        for (final option in HavenAutoLock.values)
                          RadioListTile(
                            value: option,
                            title: Text(option.label),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    ),
  );
}
