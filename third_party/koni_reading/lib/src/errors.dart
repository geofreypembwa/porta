// Written for PORTA, in place of koni_archive_core's exception types.

/// Why a 7z archive or one of its files cannot be read.
enum SevenZProblem { damaged, tooLarge, encrypted, unsupported }

class SevenZException implements Exception {
  SevenZException(this.problem, this.detail);

  final SevenZProblem problem;

  /// For a developer; never holds a name from the archive.
  final String detail;

  @override
  String toString() => 'SevenZException(${problem.name}: $detail)';
}

class InvalidHeaderException extends SevenZException {
  InvalidHeaderException(String detail, {String? format, int? offset})
    : super(SevenZProblem.damaged, detail);
}

class UnexpectedEofException extends SevenZException {
  UnexpectedEofException(String detail, {String? format, int? offset})
    : super(SevenZProblem.damaged, detail);
}

class UnsupportedFeatureException extends SevenZException {
  UnsupportedFeatureException(String detail, {String? format, int? offset})
    : super(SevenZProblem.unsupported, detail);
}
