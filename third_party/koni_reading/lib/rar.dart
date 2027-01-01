/// Reading RAR4 and RAR5 archives. See PORTA_CHANGES.md.
library;

export 'src/errors.dart' show UnreadableException, UnreadableProblem;
export 'src/rar_reader.dart' show RarArchive, RarEntry;
