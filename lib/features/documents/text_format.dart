/// Code and configuration beyond the first ones PORTA knew.
const moreSourceExtensions = {
  'php', 'lua', 'r', 'pl', 'ps1', 'bat', 'cmd', 'gradle', 'cmake', 'mk', //
  'diff', 'patch', 'tex', 'scss', 'less', 'vue', 'svelte', 'ex', 'exs', //
  'erl', 'hs', 'clj', 'ml', 'scala', 'zig', 'nim', 'jl', 'asm', 's', //
  'm', 'mm', 'vb', 'fs', 'groovy', 'proto', 'graphql', 'tf', 'plist', //
  'kml', 'gpx', 'opml', 'rss', 'atom', 'xsd', 'xsl', 'desktop', 'service', //
  'reg', 'inf', 'lock', 'env', 'gitignore', 'dockerfile',
};

enum TextFormat {
  html('HTML'),
  plain('Text'),
  json('JSON'),
  xml('XML'),
  source('Source code'),
  markdown('Markdown'),
  contacts('Contacts'),
  calendar('Calendar'),
  // Files whose words are taken out. No extension leads here: the router
  // picks these after seeing how the file begins.
  word97('Word 97–2003', extracted: true),
  slides97('PowerPoint 97–2003', extracted: true),
  rich('Rich Text', extracted: true),
  openText('OpenDocument text', extracted: true),
  openSlides('OpenDocument presentation', extracted: true),
  wordPackage('Word document', extracted: true),
  slidesPackage('PowerPoint presentation', extracted: true);

  const TextFormat(this.label, {this.extracted = false});
  final String label;
  final bool extracted;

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
      'properties' => source,
      'md' || 'markdown' => markdown,
      'vcf' || 'vcard' => contacts,
      'ics' || 'vcs' => calendar,
      // Subtitles, lyrics, playlists and more code, read as they are.
      _ when moreSourceExtensions.contains(extension) => source,
      'srt' || 'vtt' || 'ass' || 'ssa' || 'lrc' || 'cue' => plain,
      'm3u' || 'm3u8' || 'nfo' => plain,
      _ => null,
    };
    return byExtension ??
        switch (mimeType) {
          'text/html' => html,
          'text/plain' => plain,
          'application/json' || 'text/json' => json,
          'application/xml' || 'text/xml' => xml,
          'text/markdown' => markdown,
          'text/vcard' || 'text/x-vcard' => contacts,
          'text/calendar' => calendar,
          _ => null,
        };
  }
}
