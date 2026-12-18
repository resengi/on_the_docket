/// Exception thrown when a storage write operation fails.
///
/// Wraps the underlying database error with a human-readable context
/// string so callers can distinguish failure types without inspecting
/// the raw error.
class StorageException implements Exception {
  const StorageException(this.operation, this.cause);

  /// What was being attempted (e.g. 'saving event', 'deleting task').
  final String operation;

  /// The underlying error from the database layer.
  final Object cause;

  @override
  String toString() => 'StorageException($operation): $cause';
}
