import 'package:drift/native.dart' show SqliteException;
// Only for unwrapping errors from drift's background isolate. If drift ever
// changes this class, test/errors_test.dart will fail and show it.
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;

/// Describes [error] in a way that is safe to log or show on screen.
///
/// A database error's own text includes the SQL statement and the values
/// bound to it, which can be window titles, note text or even a password.
/// This keeps only SQLite's result code and message (e.g. "disk I/O error").
String describeError(Object error) {
  var e = error;
  // Drift runs queries on a background isolate and wraps their errors.
  while (e is DriftRemoteException) {
    e = e.remoteCause;
  }
  if (e is SqliteException) {
    final during = e.operation == null ? '' : ' while ${e.operation}';
    return 'Database error ${e.extendedResultCode}$during: ${e.message}';
  }
  return e.toString();
}
