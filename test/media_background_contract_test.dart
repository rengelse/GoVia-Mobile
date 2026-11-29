import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('activity and OS recovery share one engine and one journal', () {
    const root = 'android/app/src/main/kotlin/no/govia/mobile/';
    final activity = File('${root}MainActivity.kt').readAsStringSync();
    final host = File('${root}MediaEngineHost.kt').readAsStringSync();
    final job = File('${root}MediaRecoveryJob.kt').readAsStringSync();
    final service = File('${root}MediaTransferService.kt').readAsStringSync();
    final runtime = File('lib/features/media/data/media_transfer_runtime.dart').readAsStringSync();
    expect(activity, contains('MediaEngineHost.obtain(context)'));
    expect(activity, contains('shouldDestroyEngineWithHost(): Boolean = false'));
    expect(activity, isNot(contains('stopService(')));
    expect(host, contains('engine?.let { return it }'));
    expect(host, contains('MediaRecoveryJob.arm(app)'));
    expect(host, contains('MediaRecoveryJob.disarm(app)'));
    expect(job, contains('.setPersisted(true)'));
    expect(job, contains('MediaEngineHost.obtain(applicationContext)'));
    expect(service, contains('MediaEngineHost.obtain(applicationContext)'));
    expect(service, contains('return START_STICKY'));
    expect(runtime, contains('engine.loaded && !engine.busy'));
  });
}
