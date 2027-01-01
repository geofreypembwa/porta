import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../shared/decode_text.dart';
import '../documents/document_content.dart';
import '../documents/text_document_view.dart';
import '../viewers/viewer_chrome.dart';
import 'file_access.dart';
import 'file_actions.dart' show openWithOrSay, shareOrSay;
import 'file_kind.dart';
import 'file_sharing.dart' show canShareFiles;

/// How much of a file is read to show its text or bytes.
const anyFileLimit = 256 * 1024;

/// The screen for a file no viewer claims, so that none is a dead end: what
/// it looks like, why PORTA shows no more, and its start as text or as bytes.
/// Nothing in the file is parsed or run.
class AnyFileScreen extends StatefulWidget {
  const AnyFileScreen({super.key, required this.file, required this.reason});

  final SelectedFile file;
  final String reason;

  @override
  State<AnyFileScreen> createState() => _AnyFileScreenState();
}

class _Start {
  const _Start(this.bytes, this.kind, this.text, this.cut);

  final Uint8List bytes;
  final String? kind;

  /// Null when the bytes do not read as text.
  final DocumentContent? text;

  /// Whether the file goes on past what was read.
  final bool cut;
}

class _AnyFileScreenState extends State<AnyFileScreen> {
  late final Future<_Start> _start = _read();
  bool _bytes = false;
  bool _search = false;

  Future<_Start> _read() async {
    // One byte more than is shown, to know whether there is more.
    final read = await widget.file.access.readPrefix(anyFileLimit + 1);
    final cut = read.length > anyFileLimit;
    final bytes = cut ? Uint8List.sublistView(read, 0, anyFileLimit) : read;
    DocumentContent? text;
    if (looksLikeText(bytes)) {
      final decoded = decodeText(cut ? wholeCharacters(bytes) : bytes);
      text = DocumentContent(
        text: decoded.text,
        tokens: const [],
        encoding: decoded.encoding,
      );
    }
    return _Start(bytes, guessKind(bytes), text, cut);
  }

  /// Haven's files are not offered to other apps.
  Uri? get _sendable {
    final reference = widget.file.reference;
    return !widget.file.private && canShareFiles ? reference : null;
  }

  Widget _menu(_Start? start) => PopupMenuButton<String>(
    tooltip: 'More options',
    onSelected: (value) {
      switch (value) {
        case 'copy':
          unawaited(copyWholeText(context, start!.text!.text));
        case 'open':
          unawaited(
            openWithOrSay(
              context,
              _sendable!,
              mimeType: widget.file.details.mimeType ?? '*/*',
            ),
          );
        case 'share':
          unawaited(shareOrSay(context, [_sendable!]));
        default:
          unawaited(
            showFileInformation(
              context,
              widget.file.details,
              format: start?.kind ?? 'Unknown',
            ),
          );
      }
    },
    itemBuilder: (_) => [
      if (start?.text != null)
        const PopupMenuItem(value: 'copy', child: Text('Copy the text shown')),
      if (_sendable != null) ...const [
        PopupMenuItem(value: 'open', child: Text('Open with…')),
        PopupMenuItem(value: 'share', child: Text('Share')),
      ],
      const PopupMenuItem(value: 'info', child: Text('File information')),
    ],
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<_Start>(
    future: _start,
    builder: (context, snapshot) {
      final start = snapshot.data;
      final asText = start?.text != null && !_bytes;
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.file.details.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (asText)
              IconButton(
                tooltip: _search ? 'Close search' : 'Search',
                onPressed: () => setState(() => _search = !_search),
                icon: Icon(_search ? Icons.close : Icons.search),
              ),
            if (start?.text != null)
              IconButton(
                tooltip: _bytes ? 'Show as text' : 'Show bytes',
                onPressed: () => setState(() {
                  _bytes = !_bytes;
                  _search = false;
                }),
                icon: Icon(_bytes ? Icons.notes_outlined : Icons.data_array),
              ),
            _menu(start),
          ],
        ),
        body: SafeArea(
          child: snapshot.hasError
              ? const ViewerStatus.error('This file could not be read.')
              : start == null
              ? const ViewerStatus.loading('Reading the file…')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(context, start),
                    const Divider(height: 1),
                    Expanded(
                      child: start.bytes.isEmpty
                          ? const Center(
                              child: Text('There is nothing in this file.'),
                            )
                          : asText
                          ? TextDocumentView(
                              content: start.text!,
                              textSize: 14,
                              wrap: true,
                              showSearch: _search,
                              monospace: true,
                            )
                          : _HexView(start.bytes),
                    ),
                  ],
                ),
        ),
      );
    },
  );

  Widget _header(BuildContext context, _Start start) {
    final theme = Theme.of(context);
    final encoding = start.text?.encoding;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${start.kind ?? (start.text != null ? 'Text' : 'Unknown type')}'
            ' · ${widget.file.details.sizeLabel}',
            style: theme.textTheme.titleSmall,
          ),
          Text(widget.reason, style: theme.textTheme.bodySmall),
          if (start.cut || (encoding != null && encoding != 'UTF-8'))
            Text(
              [
                if (start.cut) 'Only the first 256 KB are shown.',
                if (!_bytes && encoding != null && encoding != 'UTF-8')
                  'Read as $encoding.',
              ].join(' '),
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// Rows of a place, its bytes in hexadecimal and the same bytes as letters.
class _HexView extends StatelessWidget {
  const _HexView(this.bytes);

  final Uint8List bytes;

  static String _row(Uint8List bytes, int start, int width) {
    final end = math.min(start + width, bytes.length);
    final hex = StringBuffer();
    final letters = StringBuffer();
    for (var i = start; i < start + width; i++) {
      if (i < end) {
        final byte = bytes[i];
        hex.write('${byte.toRadixString(16).padLeft(2, '0')} ');
        letters.write(
          byte >= 0x20 && byte < 0x7f ? String.fromCharCode(byte) : '.',
        );
      } else {
        hex.write('   ');
      }
    }
    return '${start.toRadixString(16).padLeft(6, '0')}  $hex $letters';
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth >= 600 ? 16 : 8;
      return ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: (bytes.length + width - 1) ~/ width,
        itemBuilder: (context, index) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _row(bytes, index * width, width),
            softWrap: false,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ),
      );
    },
  );
}
