enum TextFormat {
  html('HTML'),
  plain('Text'),
  json('JSON'),
  xml('XML'),
  source('Source code');

  const TextFormat(this.label);
  final String label;

  static TextFormat? fromHints(String? extension, String? mimeType) {
    final byExtension = switch (extension) {
      'html' || 'htm' => html,
      'txt' || 'log' || 'text' => plain,
      'json' => json,
      'xml' => xml,
      'dart' ||
      'js' ||
      'mjs' ||
      'ts' ||
      'tsx' ||
      'jsx' ||
      'py' ||
      'java' ||
      'kt' ||
      'kts' ||
      'go' ||
      'rs' ||
      'rb' ||
      'c' ||
      'h' ||
      'cpp' ||
      'hpp' ||
      'cs' ||
      'swift' ||
      'sh' ||
      'bash' ||
      'css' ||
      'sql' ||
      'yaml' ||
      'yml' ||
      'toml' ||
      'jsonl' ||
      'ini' ||
      'conf' ||
      'cfg' ||
      'properties' ||
      'markdown' ||
      'md' => source,
      _ => null,
    };
    return byExtension ??
        switch (mimeType) {
          'text/html' => html,
          'text/plain' => plain,
          'application/json' || 'text/json' => json,
          'application/xml' || 'text/xml' => xml,
          _ => null,
        };
  }
}
