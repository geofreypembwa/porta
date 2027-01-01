# PORTA changes to koni_archive

The 7z reading parts of `koni_sevenz`, `koni_codecs` and `koni_archive_core` 0.9.0 (MIT, see `LICENSE`; https://github.com/zenbaku/koni_archive), copied from pub.dev into one package so that PORTA can bound what a hostile archive costs. PORTA depends on it through a path dependency. Writers, encryption, the DEFLATE codec (PORTA uses Dart's zlib), other formats and the upstream tests are not included. The root `analysis_options.yaml` excludes `third_party/**`; PORTA's tests are `test/sevenz_test.dart`.

| File | Comes from | PORTA's changes |
| --- | --- | --- |
| `lib/src/header.dart` | `koni_sevenz` | Every count that sizes a list or a loop is limited (100,000 files, blocks or streams, also in sum; 8 coders a block; 4 inputs and 1 output a coder; names of 4,096 units). Stream numbers must exist. Substream sizes must fit their block. A file property appears once and stays inside its own size. |
| `lib/src/lzma.dart` | `koni_codecs` | The literal table is reused when its size is unchanged. |
| `lib/src/lzma2.dart` | `koni_codecs` | `lc + lp` may be 4 at most, as LZMA2 says. |
| `lib/src/filters.dart` | `koni_codecs` | None. |
| `lib/src/byte_reader.dart` | `koni_archive_core` | Imports PORTA's `errors.dart`. |
| `lib/src/sevenz_reader.dart` | `koni_sevenz`, adapted | Rewritten to read a file synchronously. Header of 16 MB and solid block of 256 MB at most, and no block more than 20,000 times its packed bytes. Decoders stop being fed once their output is full. No password support: encrypted entries are reported. |
| `lib/src/errors.dart`, `lib/src/crc32.dart` | PORTA | Small stand-ins for the upstream core package. |

Why: as published, an 84-byte file made the reader use 922 MB, and a 450 KB file kept it busy for 45 seconds. Both are refused in under 0.1 s now.

Besides these limits, PORTA runs the reader in its own isolate and stops it after a minute (`runWithin` in `lib/features/archives/archive_reader.dart`). Memory cannot be limited that way, so any new count or size read from a file needs its own check.

Updating: upstream changes do not arrive by themselves. Compare a new release with the table above before copying anything over.
