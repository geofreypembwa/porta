/// The version PORTA reports in About. A test keeps these equal to the
/// `version:` line in pubspec.yaml, so the screen never shows a stale number.
const portaVersion = '0.0.5';

///
/// A release is built with the workflow's run number instead (see
/// `release.yml`), which arrives here as `PORTA_BUILD`.
const portaBuildNumber = String.fromEnvironment(
  'PORTA_BUILD',
  defaultValue: '5',
);

/// The public GitHub repository PORTA's releases are published in. The update
/// check reads only this repository's latest release.
const portaRepository = 'geofreypembwa/porta';
