import 'package:flutter/foundation.dart';

/// Receives an error the player handled on its own, with what it was doing
/// ([what], e.g. `startup failed`). See [onEYZFlowPlayerError].
typedef EYZFlowPlayerErrorCallback =
    void Function(String what, Object error, StackTrace? stackTrace);

/// Set by the host to send the player's handled errors to its own error
/// tracker; the package imports none. Every error the player recovers from,
/// logs or turns into a viewer message passes through here: startup and
/// playback failures, DRM licence transport, the key check, the playback
/// session, tracks, ads, recaps and watch progress.
///
/// [error] is the raw error, as the platform raised it, and may hold URLs
/// or server responses: redact it on the way to your tracker. [stackTrace]
/// is null where the platform gives none. Called synchronously; a throw is
/// swallowed.
EYZFlowPlayerErrorCallback? onEYZFlowPlayerError;

/// Device-visible diagnostics. Messages must contain only safe fields.
/// Raw SDK errors and stack traces are deliberately never serialized here;
/// they go only to [onEYZFlowPlayerError].
void logPlayback(String message, {Object? error, StackTrace? stackTrace}) {
  if (error != null) {
    debugPrint('[eyzflow-streaming] $message error=operation_failed');
    try {
      onEYZFlowPlayerError?.call(message, error, stackTrace);
    } on Object catch (_) {
      debugPrint('[eyzflow-streaming] error callback failed');
    }
  } else if (kDebugMode) {
    debugPrint('[eyzflow-streaming] $message');
  }
}
