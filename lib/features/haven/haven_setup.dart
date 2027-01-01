import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import 'haven_lock.dart';
import 'pin_pad.dart';
import '../../shared/messages.dart';

/// What Haven does and does not do, in the words used everywhere in PORTA.
const havenFacts = [
  (
    Icons.visibility_off_outlined,
    'Out of sight',
    'Files in Haven leave your folders, the gallery, PORTA’s lists and '
        'search. Other apps and a USB cable cannot open them on a normal '
        'phone.',
  ),
  (
    Icons.info_outline,
    'Locked, not encrypted',
    'PORTA does not encrypt these files. Someone with root access to the '
        'phone could read them.',
  ),
  (
    Icons.copy_all_outlined,
    'Older copies stay',
    'Copies you made before, such as a cloud backup or a chat, are not '
        'changed.',
  ),
  (
    Icons.warning_amber_outlined,
    'Uninstalling deletes them',
    'Uninstalling PORTA or clearing its data deletes everything in Haven. '
        'Haven is never backed up. Move your files out first.',
  ),
];

/// The same on a computer, where the files are encrypted instead.
const havenComputerFacts = [
  (
    Icons.visibility_off_outlined,
    'Out of sight',
    'Files in Haven leave your folders, the gallery, PORTA’s lists and '
        'search.',
  ),
  (
    Icons.enhanced_encryption_outlined,
    'Encrypted',
    'They are encrypted on this computer. Your PIN works with this '
        'computer’s keyring; the recovery code works without it.',
  ),
  (
    Icons.warning_amber_outlined,
    'Lose both and they are lost',
    'If you lose both your PIN and your recovery code, nobody can get the '
        'files back.',
  ),
  (
    Icons.info_outline,
    'While a file is open',
    'PORTA keeps an unlocked copy until you close it. Other programs you run '
        'could read it then.',
  ),
  (
    Icons.copy_all_outlined,
    'Older copies stay',
    'Copies you made before, and traces a moved file leaves on the disk, are '
        'not wiped. Deleting PORTA’s data deletes everything in Haven.',
  ),
];

class HavenSetup extends StatefulWidget {
  const HavenSetup({super.key, required this.lock});

  final HavenLock lock;

  @override
  State<HavenSetup> createState() => _HavenSetupState();
}

class _HavenSetupState extends State<HavenSetup> {
  bool _choosing = false;

  @override
  Widget build(BuildContext context) {
    final code = widget.lock.codeToConfirm;
    if (code != null) return _ConfirmCode(lock: widget.lock, code: code);
    if (_choosing) {
      return ChoosePin(
        computer: widget.lock.onComputer,
        title: 'Choose a Haven PIN',
        onChosen: widget.lock.begin,
      );
    }
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'A locked place for private files',
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            for (final (icon, title, text)
                in widget.lock.onComputer ? havenComputerFacts : havenFacts)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                leading: Icon(icon, color: PortaPalette.of(context).accent),
                title: Text(title),
                subtitle: Text(text),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => setState(() => _choosing = true),
              child: const Text('Choose a PIN'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a new PIN twice.
class ChoosePin extends StatefulWidget {
  const ChoosePin({
    super.key,
    required this.title,
    required this.onChosen,
    this.computer = false,
  });

  final bool computer;
  final String title;
  final Future<void> Function(String pin) onChosen;

  @override
  State<ChoosePin> createState() => _ChoosePinState();
}

class _ChoosePinState extends State<ChoosePin> {
  String? _first;
  String? _problem;

  Future<void> _submit(String pin) async {
    final first = _first;
    if (first == null) {
      final problem = HavenLock.checkPin(pin);
      setState(() {
        _problem = problem;
        if (problem == null) _first = pin;
      });
      return;
    }
    if (pin != first) {
      setState(() {
        _first = null;
        _problem = 'The two PINs were different. Start again.';
      });
      return;
    }
    try {
      await widget.onChosen(pin);
    } on HavenFailure catch (error) {
      if (mounted) {
        setState(() {
          _first = null;
          _problem = error.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PinPad(
    title: _first == null ? widget.title : 'Enter it again',
    message:
        _problem ??
        (_first == null
            ? 'Six digits or more is best. Do not use your '
                  '${widget.computer ? 'computer’s password or ' : ''}'
                  'phone’s PIN.'
            : null),
    problem: _problem != null,
    onSubmit: _submit,
  );
}

/// The code in large groups that are easy to copy by hand.
class RecoveryCode extends StatelessWidget {
  const RecoveryCode(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) => Semantics(
    label: code.split('').join(' '),
    excludeSemantics: true,
    child: PortaCard(
      raised: true,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            for (final group in code.split('-'))
              Text(
                group,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  letterSpacing: 2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

String _codeAdvice(bool computer) =>
    'If you forget your PIN, this code opens Haven at once. Write it down or '
    'keep it in a password manager, away from this '
    '${computer ? 'computer' : 'phone'}. PORTA does not keep it and cannot '
    'show it again.';

/// Shows a code that replaced the old one.
Future<void> showNewCode(
  BuildContext context,
  String code, {
  bool computer = false,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (dialog) => AlertDialog(
    scrollable: true,
    title: const Text('Your new recovery code'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RecoveryCode(code),
          const SizedBox(height: 16),
          Text('${_codeAdvice(computer)}\n\nYour old code no longer works.'),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(dialog),
        child: const Text('I saved it'),
      ),
    ],
  ),
);

class _ConfirmCode extends StatefulWidget {
  const _ConfirmCode({required this.lock, required this.code});

  final HavenLock lock;
  final String code;

  @override
  State<_ConfirmCode> createState() => _ConfirmCodeState();
}

class _ConfirmCodeState extends State<_ConfirmCode> {
  final _group = TextEditingController();
  bool _fingerprint = false;
  bool _typing = false;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _group.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    String? problem;
    try {
      if (await widget.lock.confirmCode(_group.text)) {
        if (!_fingerprint) return;
        try {
          await widget.lock.setFingerprint(true);
        } on HavenFailure catch (error) {
          messenger?.say('Fingerprint is off. ${error.message}');
        }
        return;
      }
      problem = 'That is not the last group of your code.';
    } on HavenFailure catch (error) {
      problem = error.message;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _problem = problem;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Your recovery code',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          if (!_typing) ...[
            RecoveryCode(widget.code),
            const SizedBox(height: 16),
            Text(_codeAdvice(widget.lock.onComputer)),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => setState(() => _typing = true),
              child: const Text('I saved it'),
            ),
          ] else ...[
            const Text('Type the last group of the code to check your copy.'),
            const SizedBox(height: 12),
            TextField(
              controller: _group,
              autofocus: true,
              maxLength: 4,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Last group',
                errorText: _problem,
              ),
              onSubmitted: (_) => _busy ? null : _finish(),
            ),
            if (widget.lock.fingerprintOffered)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Also open with a fingerprint'),
                subtitle: const Text(
                  'Any fingerprint saved on this phone will open Haven.',
                ),
                value: _fingerprint,
                onChanged: (on) => setState(() => _fingerprint = on),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _finish,
              child: const Text('Finish'),
            ),
            TextButton(
              onPressed: () => setState(() => _typing = false),
              child: const Text('Show the code again'),
            ),
          ],
        ],
      ),
    ),
  );
}
