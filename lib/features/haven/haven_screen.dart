import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import 'haven.dart';
import 'haven_files.dart';
import 'haven_list.dart';
import 'haven_lock.dart';
import 'haven_settings_screen.dart';
import 'haven_setup.dart';
import 'pin_pad.dart';

Future<void> openHaven(BuildContext context, Haven haven) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => HavenScreen(haven: haven)));

/// Asks for the PIN, or sets Haven up, for a move from another screen. The
/// caller locks Haven again afterwards.
Future<bool> unlockHaven(BuildContext context, Haven haven) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HavenScreen(haven: haven, onlyUnlock: true),
      ),
    ) ??
    false;

/// "45 seconds", "12 minutes", "23 hours 5 minutes".
String waitLabel(Duration left) {
  String count(int n, String unit) => '$n $unit${n == 1 ? '' : 's'}';
  if (left < const Duration(minutes: 1)) {
    return count((left.inMilliseconds / 1000).ceil(), 'second');
  }
  final minutes = (left.inSeconds / 60).ceil();
  if (minutes < 60) return count(minutes, 'minute');
  final rest = minutes % 60;
  return [
    count(minutes ~/ 60, 'hour'),
    if (rest > 0) count(rest, 'minute'),
  ].join(' ');
}

/// Haven: setup the first time, then the lock, then what is inside.
///
/// Every screen of Haven sits on top of this one. When the lock closes they
/// all leave, and this one shows the PIN pad again.
class HavenScreen extends StatefulWidget {
  const HavenScreen({super.key, required this.haven, this.onlyUnlock = false});

  final Haven haven;

  /// Leaves with true as soon as Haven is open, without showing what is in it.
  final bool onlyUnlock;

  HavenLock get lock => haven.lock;

  @override
  State<HavenScreen> createState() => _HavenScreenState();
}

class _HavenScreenState extends State<HavenScreen> {
  late HavenState _shown = widget.lock.state;
  bool _leaving = false;
  bool _handedOver = false;

  @override
  void initState() {
    super.initState();
    widget.lock
      ..enterScreen()
      ..addListener(_changed);
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      await widget.lock.refresh();
    } on HavenFailure {
      // Shown when the person tries to open Haven.
    }
  }

  void _changed() {
    final now = widget.lock.state;
    if (now == HavenState.locked && _shown != HavenState.locked && mounted) {
      final route = ModalRoute.of(context);
      // On its way out this screen is no longer in the stack, and looking for
      // it would close every other one.
      if (route != null && route.isActive && !route.isCurrent) {
        Navigator.of(context).popUntil((other) => other == route);
      }
    }
    _shown = now;
    if (widget.onlyUnlock && now == HavenState.open && !_leaving) {
      _leaving = true;
      unawaited(_handOver());
    }
  }

  Future<void> _handOver() async {
    // A new recovery code may still have to be read on top of this screen.
    do {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
    } while (!(ModalRoute.of(context)?.isCurrent ?? false));
    _leaving = false;
    if (!widget.lock.isOpen) return;
    _handedOver = true;
    Navigator.of(context).pop(true);
  }

  @override
  void dispose() {
    widget.lock.removeListener(_changed);
    // Going back out of Haven closes it, unless a move is about to use it.
    if (!_handedOver) widget.lock.lock();
    widget.lock.leaveScreen();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.lock,
    builder: (context, _) {
      final lock = widget.lock;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Haven'),
          actions: [
            if (lock.isOpen && !widget.onlyUnlock) ...[
              IconButton(
                tooltip: 'Haven settings',
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => HavenSettingsScreen(lock: lock),
                  ),
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
              IconButton(
                tooltip: 'Lock Haven',
                // Leaving locks it, and does not ask for a fingerprint again.
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.lock_outline),
              ),
            ],
          ],
        ),
        body: SafeArea(
          top: false,
          child: switch (lock.state) {
            HavenState.fresh ||
            HavenState.confirmingCode => HavenSetup(lock: lock),
            HavenState.locked => _Locked(lock: lock),
            HavenState.choosingPin => _NewPin(lock: lock),
            HavenState.open when widget.onlyUnlock => const SizedBox.shrink(),
            HavenState.open => _Inside(lock: lock, files: widget.haven.files),
            HavenState.damaged => const _Notice(
              icon: Icons.error_outline,
              title: 'Haven’s lock cannot be read',
              text:
                  'The file that holds Haven’s lock is damaged. PORTA has left '
                  'it and everything in Haven as they are. Do not uninstall '
                  'PORTA or clear its data: that would delete your files.',
            ),
          },
        ),
      );
    },
  );
}

class _Locked extends StatefulWidget {
  const _Locked({required this.lock});

  final HavenLock lock;

  @override
  State<_Locked> createState() => _LockedState();
}

class _LockedState extends State<_Locked> {
  String? _problem;
  Timer? _tick;

  HavenLock get _lock => widget.lock;

  @override
  void initState() {
    super.initState();
    // Keeps the waits on screen up to date.
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      final waiting = _lock.pinWait > Duration.zero;
      final reset = _lock.resetLeft;
      final resetting = reset != null && reset > Duration.zero;
      if (waiting || (resetting && timer.tick % 30 == 0)) {
        unawaited(_quietly(_lock.refresh));
      }
    });
    if (_lock.fingerprintOn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_do(_lock.openWithFingerprint));
      });
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } on HavenFailure {
      // The next try reports it.
    }
  }

  Future<void> _do(Future<void> Function() work) async {
    try {
      await work();
      if (mounted) setState(() => _problem = null);
    } on HavenFailure catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _tryPin(String pin) => _do(() async {
    if (await _lock.openWithPin(pin) == PinResult.wrong) {
      final left = _lock.triesLeft;
      throw HavenFailure(
        left <= 2
            ? 'Wrong PIN. $left ${left == 1 ? 'try' : 'tries'} left before a '
                  'wait.'
            : 'Wrong PIN.',
      );
    }
  });

  Future<void> _forgot() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Forgot your PIN?'),
        content: Text(
          _lock.onComputer
              ? 'Your recovery code opens Haven at once. Without your PIN it '
                    'is the only way in.'
              : 'Your recovery code opens Haven at once.\n\n${_lock.screenLockCanReset ? 'Without it, confirm this phone’s screen lock and wait 24 hours. '
                          'Then you can choose a new PIN. Entering the right PIN '
                          'cancels the reset.' : 'This phone’s screen lock is not set up to reset Haven, so the '
                          'recovery code is the only way.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          if (_lock.screenLockCanReset && _lock.resetLeft == null)
            TextButton(
              onPressed: () => Navigator.pop(dialog, 'reset'),
              child: const Text('Start 24-hour reset'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, 'code'),
            child: const Text('Use recovery code'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'reset') await _do(_lock.startReset);
    if (choice == 'code' && mounted) {
      await showDialog<void>(
        context: context,
        builder: (_) => _CodeDialog(lock: _lock),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final wait = _lock.pinWait;
    final waiting = wait > Duration.zero;
    final reset = _lock.resetLeft;
    return PinPad(
      title: 'Enter your Haven PIN',
      message: waiting
          ? 'Too many wrong tries. Try again in ${waitLabel(wait)}.'
          : _problem,
      problem: waiting || _problem != null,
      enabled: !waiting,
      action: 'Open',
      onSubmit: _tryPin,
      onFingerprint: _lock.fingerprintOn
          ? () => unawaited(_do(_lock.openWithFingerprint))
          : null,
      footer: Column(
        children: [
          const SizedBox(height: 8),
          if (reset != null)
            Text(
              reset > Duration.zero
                  ? 'A PIN reset is running: ${waitLabel(reset)} left. '
                        'Entering the right PIN cancels it.'
                  : 'The wait is over. You can choose a new PIN.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (reset == Duration.zero)
            TextButton(
              onPressed: () => unawaited(_do(_lock.finishReset)),
              child: const Text('Choose a new PIN'),
            ),
          TextButton(onPressed: _forgot, child: const Text('Forgot PIN?')),
        ],
      ),
    );
  }
}

class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.lock});

  final HavenLock lock;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _code = TextEditingController();
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    setState(() => _busy = true);
    String? problem;
    try {
      if (await widget.lock.useCode(_code.text)) {
        if (mounted) Navigator.pop(context);
        return;
      }
      problem = 'That is not the recovery code. Check each group.';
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
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Recovery code'),
    content: TextField(
      controller: _code,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      textCapitalization: TextCapitalization.characters,
      decoration: InputDecoration(
        hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
        errorText: _problem,
        errorMaxLines: 3,
      ),
      onSubmitted: (_) => _busy ? null : _use(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _use,
        child: const Text('Open Haven'),
      ),
    ],
  );
}

/// After a recovery code or a finished reset.
class _NewPin extends StatelessWidget {
  const _NewPin({required this.lock});

  final HavenLock lock;

  @override
  Widget build(BuildContext context) => ChoosePin(
    computer: lock.onComputer,
    title: 'Choose a new PIN',
    onChosen: (pin) async {
      final navigator = Navigator.of(context);
      final code = await lock.choosePin(pin);
      if (navigator.mounted) await showNewCode(navigator.context, code);
    },
  );
}

class _Inside extends StatelessWidget {
  const _Inside({required this.lock, required this.files});

  final HavenLock lock;
  final HavenFiles files;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (lock.resetLeft != null)
        MaterialBanner(
          content: const Text(
            'Someone started a PIN reset with this phone’s screen lock. '
            'If it was not you, cancel it.',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  unawaited(lock.cancelReset().catchError((Object _) {})),
              child: const Text('Cancel the reset'),
            ),
          ],
        ),
      Expanded(
        child: HavenList(
          files: files,
          empty: const _Notice(
            icon: Icons.shield_outlined,
            title: 'Haven is empty',
            text:
                'Choose “Move to Haven” in a file’s menu. Files here open only '
                'with your Haven PIN.',
          ),
        ),
      ),
    ],
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: PortaPalette.of(context).accent),
            const SizedBox(height: 16),
            Text(
              title,
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    ),
  );
}
