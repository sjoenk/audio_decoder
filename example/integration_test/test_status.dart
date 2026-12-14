import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' as ft;

/// Drop-in replacement for [ft.testWidgets] that shows on the device which
/// test runs, for how long, and how the earlier tests ended.
///
/// Without it the screen says "Test starting..." for the whole run, because
/// these tests never pump a widget of their own. Import it in place of
/// flutter_test's version:
///
/// ```dart
/// import 'package:flutter_test/flutter_test.dart' hide testWidgets;
/// import 'test_status.dart';
/// ```
///
/// The screen redraws once a second, which costs next to nothing next to the
/// decoding the tests measure.
void testWidgets(
  String description,
  ft.WidgetTesterCallback callback, {
  bool? skip,
  ft.Timeout? timeout,
}) {
  ft.testWidgets(
    description,
    (tester) async {
      _ensureLive();
      final number = _finished.length + 1;
      await tester.pumpWidget(_StatusScreen(number: number, description: description, finished: List.of(_finished)));
      final stopwatch = Stopwatch()..start();
      try {
        await callback(tester);
        _finished.add(_Result(description, passed: true, elapsed: stopwatch.elapsed));
      } catch (_) {
        _finished.add(_Result(description, passed: false, elapsed: stopwatch.elapsed));
        rethrow;
      }
    },
    skip: skip,
    timeout: timeout,
  );
}

final _finished = <_Result>[];

/// Let the binding draw frames while a test awaits the plugin; by default
/// it only draws on an explicit pump.
void _ensureLive() {
  final binding = ft.TestWidgetsFlutterBinding.instance;
  if (binding is ft.LiveTestWidgetsFlutterBinding) {
    binding.framePolicy = ft.LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  }
}

class _Result {
  _Result(this.description, {required this.passed, required this.elapsed});

  final String description;
  final bool passed;
  final Duration elapsed;
}

class _StatusScreen extends StatefulWidget {
  const _StatusScreen({required this.number, required this.description, required this.finished});

  final int number;
  final String description;
  final List<_Result> finished;

  @override
  State<_StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<_StatusScreen> {
  final _stopwatch = Stopwatch()..start();
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    const grey = Color(0xFF9E9E9E);
    final passed = widget.finished.where((r) => r.passed).length;
    final failed = widget.finished.length - passed;
    final recent = widget.finished.reversed;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF101418),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: DefaultTextStyle(
              style: const TextStyle(color: white, fontSize: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'audio_decoder tests: $passed passed${failed > 0 ? ', $failed failed' : ''}',
                    style: const TextStyle(color: grey),
                  ),
                  const SizedBox(height: 16),
                  Text('Running test ${widget.number}', style: const TextStyle(color: grey)),
                  const SizedBox(height: 4),
                  Text(widget.description, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  Text('${_stopwatch.elapsed.inSeconds} s', style: const TextStyle(fontSize: 32)),
                  const SizedBox(height: 24),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        for (final r in recent)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '${r.passed ? '✓' : '✗'}  ${r.description}  (${_format(r.elapsed)})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: r.passed ? const Color(0xFF81C784) : const Color(0xFFE57373)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _format(Duration d) =>
      d.inSeconds >= 10 ? '${d.inSeconds} s' : '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
}
