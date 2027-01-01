import 'package:material_ui/material_ui.dart';

/// The document families shown as Library tabs.
enum DocumentFamily {
  pdf('PDF', Icons.picture_as_pdf_outlined),
  word('Word', Icons.article_outlined),
  spreadsheet('Spreadsheets', Icons.table_chart_outlined),
  presentation('Slides', Icons.slideshow_outlined),
  text('Text & code', Icons.notes_outlined),
  web('Web', Icons.language_outlined),
  other('Other', Icons.insert_drive_file_outlined);

  const DocumentFamily(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// How faithfully PORTA can show a format. A successful open alone never
/// earns [faithful]; the tier names what the viewer actually reproduces.
enum CapabilityTier {
  faithful('Original layout'),
  structured('Preview with limitations'),
  textOnly('Text only'),
  unsupported('Recognized, not supported yet');

  const CapabilityTier(this.label);
  final String label;

  bool get opens => this != unsupported;
}

/// What PORTA knows about one document extension.
class DocumentFormat {
  const DocumentFormat(
    this.label,
    this.family,
    this.tier, {
    required this.viewer,
    this.limits = const [],
  });

  /// The name shown to people, such as "Word document".
  final String label;
  final DocumentFamily family;
  final CapabilityTier tier;

  /// Which PORTA viewer opens it, or why none does.
  final String viewer;

  /// Known omissions, stated plainly.
  final List<String> limits;
}

const _office = 'PORTA Office preview (pure Dart engine)';
const _grid = 'PORTA spreadsheet grid';
const _text = 'PORTA text reader';

const _docx = DocumentFormat(
  'Word document',
  DocumentFamily.word,
  CapabilityTier.structured,
  viewer: _office,
  limits: [
    'Pages are laid out by PORTA, so page breaks and page counts can differ from Word.',
    'Fonts that are not on this device are replaced.',
    'Comments, tracked changes, equations, charts and some floating objects may not be shown.',
    'Fields show their last saved values.',
  ],
);
const _book = DocumentFormat(
  'eBook',
  DocumentFamily.other,
  CapabilityTier.structured,
  viewer: 'PORTA book reader',
  limits: [
    'Chapters, contents and your place are kept; pictures, fonts and page layout are not shown.',
    'Books locked with DRM cannot be opened. PORTA does not remove locks.',
  ],
);
const _webArchive = DocumentFormat(
  'Web archive',
  DocumentFamily.web,
  CapabilityTier.textOnly,
  viewer: 'PORTA reading view',
  limits: [
    'The words of the saved page: no layout or pictures. Scripts are never run.',
  ],
);
const _xps = DocumentFormat(
  'XPS document',
  DocumentFamily.other,
  CapabilityTier.textOnly,
  viewer: 'PORTA reading view',
  limits: ['The words of each page: no layout or pictures.'],
);
const _word97 = DocumentFormat(
  'Word 97–2003 document',
  DocumentFamily.word,
  CapabilityTier.textOnly,
  viewer: _text,
  limits: [
    'The words only: no layout, pictures, headers, footers, notes or comments.',
  ],
);
const _xlsx = DocumentFormat(
  'Excel workbook',
  DocumentFamily.spreadsheet,
  CapabilityTier.structured,
  viewer: _grid,
  limits: [
    'Formulas show their last saved results; PORTA does not recalculate.',
    'Charts, images, shapes, borders, conditional formatting and pivot tables are not drawn.',
    'Theme colors are approximated.',
  ],
);
const _pptx = DocumentFormat(
  'PowerPoint presentation',
  DocumentFamily.presentation,
  CapabilityTier.structured,
  viewer: _office,
  limits: [
    'Slides are drawn by PORTA and can differ from PowerPoint.',
    'Animations, transitions, embedded media and some charts or SmartArt are not shown.',
    'Speaker notes are not shown.',
  ],
);
const _delimited = DocumentFormat(
  'Delimited text table',
  DocumentFamily.spreadsheet,
  CapabilityTier.faithful,
  viewer: _grid,
  limits: [
    'Values are shown exactly as written; nothing is converted to numbers or dates.',
  ],
);
const _plain = DocumentFormat(
  'Text',
  DocumentFamily.text,
  CapabilityTier.faithful,
  viewer: _text,
  limits: ['Files larger than 4 MB cannot be opened yet.'],
);
const _code = DocumentFormat(
  'Source code or configuration',
  DocumentFamily.text,
  CapabilityTier.faithful,
  viewer: _text,
  limits: [
    'Highlighting is approximate. Code is never run.',
    'Files larger than 4 MB cannot be opened yet.',
  ],
);
const _markdown = DocumentFormat(
  'Markdown',
  DocumentFamily.text,
  CapabilityTier.structured,
  viewer: 'PORTA Markdown view',
  limits: [
    'Raw HTML stays as text; pictures and links are named, never fetched or opened.',
    'Files larger than 4 MB cannot be opened yet.',
  ],
);
const _contacts = DocumentFormat(
  'Contacts',
  DocumentFamily.other,
  CapabilityTier.structured,
  viewer: 'PORTA contact cards',
  limits: [
    'Pictures in a card are not shown. Nothing is dialled, sent or added to your contacts.',
  ],
);
const _calendar = DocumentFormat(
  'Calendar',
  DocumentFamily.other,
  CapabilityTier.structured,
  viewer: 'PORTA event cards',
  limits: [
    'Repeats are named, not listed, and reminders are left out.',
    'A time in a named zone is shown as written.',
  ],
);
const _html = DocumentFormat(
  'Web page',
  DocumentFamily.web,
  CapabilityTier.structured,
  viewer: 'PORTA static web preview',
  limits: [
    'Scripts, network access, forms and remote images are blocked.',
    'Layout and styles are simplified; the source can be viewed exactly.',
  ],
);

DocumentFormat _unsupported(
  String label,
  DocumentFamily family,
  String reason,
) => DocumentFormat(
  label,
  family,
  CapabilityTier.unsupported,
  viewer: 'None',
  limits: [reason],
);

final Map<String, DocumentFormat> documentFormats = {
  'pdf': const DocumentFormat(
    'PDF document',
    DocumentFamily.pdf,
    CapabilityTier.faithful,
    viewer: 'PDFium (pdfrx)',
    limits: [
      'Form filling, annotation editing and signature checks are not available.',
    ],
  ),
  'docx': _docx,
  'xlsx': _xlsx,
  'xlsm': const DocumentFormat(
    'Excel macro-enabled workbook',
    DocumentFamily.spreadsheet,
    CapabilityTier.structured,
    viewer: _grid,
    limits: [
      'Macros are never run; only cell values are read.',
      'Formulas show their last saved results; PORTA does not recalculate.',
      'Charts, images, shapes, borders and conditional formatting are not drawn.',
    ],
  ),
  'pptx': _pptx,
  'csv': _delimited,
  'tsv': _delimited,
  'tab': _delimited,
  'txt': _plain,
  'text': _plain,
  'log': _plain,
  'md': _markdown,
  'markdown': _markdown,
  for (final extension in const [
    'json',
    'jsonl',
    'xml',
    'yaml',
    'yml',
    'toml',
    'ini',
    'conf',
    'cfg',
    'properties',
    'dart',
    'js',
    'mjs',
    'ts',
    'tsx',
    'jsx',
    'py',
    'java',
    'kt',
    'kts',
    'go',
    'rs',
    'rb',
    'c',
    'h',
    'cpp',
    'hpp',
    'cs',
    'swift',
    'sh',
    'bash',
    'css',
    'sql',
    'php',
    'lua',
    'r',
    'pl',
    'ps1',
    'gradle',
    'diff',
    'patch',
    'tex',
    'scss',
    'vue',
    'scala',
  ])
    extension: _code,
  'vcf': _contacts,
  'ics': _calendar,
  'html': _html,
  'htm': _html,
  'xhtml': _html,
  'doc': _word97,
  'docm': DocumentFormat(
    'Word macro-enabled document',
    DocumentFamily.word,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: [
      'The words only: no layout or pictures. Macros are never read or run.',
    ],
  ),
  'dotx': DocumentFormat(
    'Word template',
    DocumentFamily.word,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: [
      'The words only: no layout, pictures, headers, footers, notes or comments.',
    ],
  ),
  'odt': DocumentFormat(
    'OpenDocument text',
    DocumentFamily.word,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: [
      'The words only: no layout, pictures, headers, footers, notes or comments.',
    ],
  ),
  'rtf': DocumentFormat(
    'Rich Text Format',
    DocumentFamily.word,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: [
      'The words only: no layout, pictures, headers, footers, notes or comments.',
    ],
  ),
  'xls': DocumentFormat(
    'Excel 97–2003 workbook',
    DocumentFamily.spreadsheet,
    CapabilityTier.structured,
    viewer: _grid,
    limits: [
      'Values only: formulas, colours, borders and charts are not shown.',
      'Password-protected workbooks cannot be opened.',
    ],
  ),
  'xlsb': _unsupported(
    'Excel binary workbook',
    DocumentFamily.spreadsheet,
    'Binary workbooks are not supported. Save an XLSX copy.',
  ),
  'ods': DocumentFormat(
    'OpenDocument spreadsheet',
    DocumentFamily.spreadsheet,
    CapabilityTier.structured,
    viewer: _grid,
    limits: ['Saved values only: no colours, sizes or charts.'],
  ),
  'ppt': DocumentFormat(
    'PowerPoint 97–2003 presentation',
    DocumentFamily.presentation,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: ['The words of each slide only: no layout, pictures or notes.'],
  ),
  'pps': DocumentFormat(
    'PowerPoint 97–2003 show',
    DocumentFamily.presentation,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: ['The words of each slide only: no layout, pictures or notes.'],
  ),
  'ppsx': DocumentFormat(
    'PowerPoint show',
    DocumentFamily.presentation,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: ['The words of each slide only: no layout, pictures or notes.'],
  ),
  'pptm': DocumentFormat(
    'PowerPoint macro-enabled presentation',
    DocumentFamily.presentation,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: [
      'The words of each slide only: no layout, pictures or notes. Macros are never read or run.',
    ],
  ),
  'odp': DocumentFormat(
    'OpenDocument presentation',
    DocumentFamily.presentation,
    CapabilityTier.textOnly,
    viewer: _text,
    limits: ['The words of each slide only: no layout, pictures or notes.'],
  ),
  'epub': _book,
  'fb2': _book,
  for (final extension in const ['mobi', 'azw', 'azw3']) extension: _book,
  'mhtml': _webArchive,
  'mht': _webArchive,
  for (final extension in const ['xps', 'oxps']) extension: _xps,
  for (final extension in const ['xps', 'oxps', 'djvu', 'chm'])
    extension: _unsupported(
      'Document',
      DocumentFamily.other,
      'This format is not supported yet.',
    ),
};

/// The format for [extension] (lower case, without the dot), or null when
/// PORTA does not treat the file as a document.
DocumentFormat? documentFormatFor(String? extension) =>
    extension == null ? null : documentFormats[extension.toLowerCase()];

/// The lower-case extension of [name], or null.
String? extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return null;
  return name.substring(dot + 1).toLowerCase();
}
