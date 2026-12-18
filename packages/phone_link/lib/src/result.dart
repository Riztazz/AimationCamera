/// One failure shape shared across the phone link package.
sealed class Result<T> {
  /// Creates a result.
  const Result();
}

/// Successful result carrying [value].
final class Ok<T> extends Result<T> {
  /// The produced value.
  final T value;

  /// Creates a successful result.
  const Ok(this.value);
}

/// Failed result carrying a dotted [id], human [message], and [fix] advice.
final class Err<T> extends Result<T> {
  /// Stable dotted error identifier, such as `link.certificate`.
  final String id;

  /// Evidence describing what failed.
  final String message;

  /// Plain action the caller or user should take.
  final String fix;

  /// Creates a failed result.
  const Err({required this.id, required this.message, required this.fix});

  @override
  String toString() => 'Err($id: $message Fix: $fix)';
}
