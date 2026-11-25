import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/errors.dart';

/// How long password notes stay unlocked without being used.
const vaultTimeout = Duration(minutes: 5);

/// How long a copied password stays on the clipboard.
const clipboardTimeout = Duration(seconds: 30);

enum UnlockResult { unlocked, cancelled, unavailable }

/// Whether password notes are currently unlocked. Unlocking uses the
/// device's own lock (Windows Hello, fingerprint, face or PIN), so there's
/// no separate password to remember. This hides notes from someone using
/// the device; it does not encrypt the database.
class Vault extends Notifier<bool> {
  final _auth = LocalAuthentication();
  Timer? _timer;

  @override
  bool build() {
    ref.onDispose(() => _timer?.cancel());
    return false;
  }

  Future<UnlockResult> unlock() async {
    if (state) {
      touch();
      return UnlockResult.unlocked;
    }
    try {
      if (!await _auth.isDeviceSupported()) return UnlockResult.unavailable;
      final ok = await _auth.authenticate(localizedReason: 'Unlock password notes in TaskTrail');
      if (!ok) return UnlockResult.cancelled;
    } on LocalAuthException catch (e) {
      debugPrint('Unlock failed: ${e.code}');
      return switch (e.code) {
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricHardware ||
        LocalAuthExceptionCode.noBiometricsEnrolled =>
          UnlockResult.unavailable,
        _ => UnlockResult.cancelled,
      };
    } catch (e) {
      debugPrint('Unlock failed: ${describeError(e)}');
      return UnlockResult.unavailable;
    }
    state = true;
    touch();
    return UnlockResult.unlocked;
  }

  /// Restarts the auto-lock countdown; call when the user does something.
  void touch() {
    if (!state) return;
    _timer?.cancel();
    _timer = Timer(vaultTimeout, lock);
  }

  void lock() {
    _timer?.cancel();
    _timer = null;
    state = false;
  }
}

final vaultProvider = NotifierProvider<Vault, bool>(Vault.new);

Timer? _clipboardTimer;

/// Copies [secret] and clears it from the clipboard after
/// [clipboardTimeout], unless something else was copied meanwhile.
Future<void> copySecret(String secret) async {
  await Clipboard.setData(ClipboardData(text: secret));
  _clipboardTimer?.cancel();
  _clipboardTimer = Timer(clipboardTimeout, () async {
    final now = await Clipboard.getData(Clipboard.kTextPlain);
    if (now?.text == secret) await Clipboard.setData(const ClipboardData(text: ''));
  });
}
