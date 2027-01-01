// Written for PORTA, in place of koni_archive_core's exception types.

/// Why an archive or one of its files cannot be read.
enum UnreadableProblem { damaged, tooLarge, encrypted, unsupported }

class UnreadableException implements Exception {
  UnreadableException(this.problem, this.detail);

  final UnreadableProblem problem;

  /// For a developer; never holds a name from the archive.
  final String detail;

  @override
  String toString() => 'UnreadableException(${problem.name}: $detail)';
}

class InvalidHeaderException extends UnreadableException {
  InvalidHeaderException(String detail, {String? format, int? offset})
    : super(UnreadableProblem.damaged, detail);
}

class UnexpectedEofException extends UnreadableException {
  UnexpectedEofException(String detail, {String? format, int? offset})
    : super(UnreadableProblem.damaged, detail);
}

class UnsupportedFeatureException extends UnreadableException {
  UnsupportedFeatureException(String detail, {String? format, int? offset})
    : super(UnreadableProblem.unsupported, detail);
}
