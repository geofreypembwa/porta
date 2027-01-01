# PORTA changes to koni_archive

The 7z and RAR reading parts of `koni_sevenz`, `koni_rar`, `koni_codecs` and `koni_archive_core` 0.9.0 (MIT, see `LICENSE`, which also holds `koni_rar`'s BSD notices; https://github.com/zenbaku/koni_archive), copied from pub.dev into one package so that PORTA can bound what a hostile archive costs. PORTA depends on it through a path dependency. Writers, encryption, the DEFLATE codec (PORTA uses Dart's zlib), other formats and the upstream tests are not included. The root `analysis_options.yaml` excludes `third_party/**`; PORTA's tests are `test/sevenz_test.dart` and `test/rar_test.dart`, with some of the upstream RAR test files.

## 7z

| File | Comes from | PORTA's changes |
| --- | --- | --- |
| `lib/src/header.dart` | `koni_sevenz` | Every count that sizes a list or a loop is limited (100,000 files, blocks or streams, also in sum; 8 coders a block; 4 inputs and 1 output a coder; names of 4,096 units). Stream numbers must exist. Substream sizes must fit their block. A file property appears once and stays inside its own size. |
| `lib/src/lzma.dart` | `koni_codecs` | The literal table is reused when its size is unchanged. |
| `lib/src/lzma2.dart` | `koni_codecs` | `lc + lp` may be 4 at most, as LZMA2 says. |
| `lib/src/filters.dart` | `koni_codecs` | None. |
| `lib/src/byte_reader.dart` | `koni_archive_core` | Imports PORTA's `errors.dart`. |
| `lib/src/sevenz_reader.dart` | `koni_sevenz`, adapted | Rewritten to read a file synchronously. Header of 16 MB and solid block of 256 MB at most, and no block more than 20,000 times its packed bytes. Decoders stop being fed once their output is full. No password support: encrypted entries are reported. |

## RAR

| File | Comes from | PORTA's changes |
| --- | --- | --- |
| `lib/src/rar5_decoder.dart` | `koni_rar` | A block may not claim more bits than its data holds. Filters follow one another without overlapping, 100,000 at most. |
| `lib/src/rar4_decoder.dart` | `koni_rar` | PPMd removed: such a block is reported as unsupported. |
| `lib/src/rar4_filters.dart` | `koni_rar` | Only the five standard filters; the bytecode interpreter is not carried over. 100,000 filters and 1,024 programs at most, and no more than four times the file's size is filtered. |
| `lib/src/rar_bits.dart` | `koni_rar` | None. |
| `lib/src/rar_reader.dart` | `koni_rar` containers and reader, adapted | One synchronous reader. 100,000 files and 300,000 blocks, names of 4,096 bytes; one file, or a solid run, of 256 MB at most, with the window sized from the files and not from what the header declares. A file behind an unreadable one in a solid run is not opened. |

Left out, and reported as unsupported or protected: PPMd, other filter programs, RAR 2.0/2.6, the RAR 7 method, passwords, split volumes, links. The PPMd model and the interpreter are some 1,600 lines that run what the file describes; they were not audited and so are not here.

## Shared

`lib/src/errors.dart` and `lib/src/crc32.dart` are PORTA's, small stand-ins for the upstream core package.

Why: as published, an 84-byte 7z file made the reader use 922 MB, and a 450 KB one kept it busy for 45 seconds. Both are refused in under 0.1 s now. In RAR5 the window was sized from header bits, up to 4 GB.

Besides these limits, PORTA runs both readers in their own isolate and stops them after a minute (`runWithin` in `lib/features/archives/archive_reader.dart`). Memory cannot be limited that way, so any new count or size read from a file needs its own check.

Updating: upstream changes do not arrive by themselves. Compare a new release with the tables above before copying anything over.
