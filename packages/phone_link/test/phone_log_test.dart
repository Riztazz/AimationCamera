import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

final class _StepClock implements Clock {
  int _t = 1000;
  @override
  int nowNs() => _t += 100;
}

void main() {
  test('PhoneLog keeps only the last 2,000 lines by default', () {
    final log = PhoneLog(clock: _StepClock());
    for (var i = 0; i < 2050; i++) {
      log.info('line $i');
    }
    expect(log.length, 2000, reason: 'ring buffer caps at 2,000 lines');
    expect(log.lines.first.line, 'line 50');
    expect(log.lines.last.line, 'line 2049');
  });

  test('PhoneLog forwards live lines while attached and flushes offline lines on reconnect without duplicates', () {
    final log = PhoneLog(clock: _StepClock());
    final sent = <LogMessage>[];

    log.info('before connect');
    expect(sent, isEmpty);

    log.attach((msg) {
      sent.add(msg);
      return const Ok(null);
    });
    expect(sent.map((m) => m.line).toList(), <String>[
      'before connect',
    ], reason: 'attach flushes buffered offline lines');

    log.warn('while live');
    expect(sent.map((m) => m.line).toList(), <String>[
      'before connect',
      'while live',
    ]);

    log.detach();
    log.error('offline 1');
    log.debug('offline 2');
    expect(sent.length, 2, reason: 'detached log does not send');

    var failNext = true;
    log.attach((msg) {
      if (failNext) {
        failNext = false;
        return const Err(id: 'link.send', message: 'dropped', fix: 'retry');
      }
      sent.add(msg);
      return const Ok(null);
    });
    expect(
      sent.length,
      2,
      reason: 'failed flush stops and keeps unsent lines queued',
    );

    final flushed = log.flush();
    expect(flushed, 2);
    expect(sent.map((m) => (m.level, m.line)).toList(), <(LogLevel, String)>[
      (LogLevel.info, 'before connect'),
      (LogLevel.warn, 'while live'),
      (LogLevel.error, 'offline 1'),
      (LogLevel.debug, 'offline 2'),
    ]);
  });
}
