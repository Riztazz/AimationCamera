/// One failure shape across all layers of the app.
sealed class Result<T> {
  /// Creates a result.
  const Result();
}

/// A successful result carrying [value].
final class Ok<T> extends Result<T> {
  /// Creates a successful result.
  const Ok(this.value);

  /// The produced value.
  final T value;
}

/// A failed result carrying a stable [id], a plain [message], and a [fix].
final class Err<T> extends Result<T> {
  /// Creates a failed result.
  const Err({required this.id, required this.message, required this.fix});

  /// Stable dotted error identifier, such as `probe.native`.
  final String id;

  /// Plain description of what failed.
  final String message;

  /// Plain next step for the caller or user.
  final String fix;
}
