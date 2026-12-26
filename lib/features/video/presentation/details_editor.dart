import 'package:material_ui/material_ui.dart';

import '../domain/details.dart';

/// What the editor returns. [title] is null when it was not offered.
typedef EditedDetails = ({String? title, VideoDetails details});

/// Asks for a film's or a show's details. A null [title] leaves out the title
/// field.
Future<EditedDetails?> editDetails(
  BuildContext context, {
  required VideoDetails details,
  String? title,
}) => Navigator.of(context).push<EditedDetails>(
  MaterialPageRoute(
    builder: (_) => _DetailsEditor(details: details, title: title),
  ),
);

class _DetailsEditor extends StatefulWidget {
  const _DetailsEditor({required this.details, this.title});

  final VideoDetails details;
  final String? title;

  @override
  State<_DetailsEditor> createState() => _DetailsEditorState();
}

class _DetailsEditorState extends State<_DetailsEditor> {
  late final _title = TextEditingController(text: widget.title);
  late final _year = TextEditingController(
    text: widget.details.year?.toString() ?? '',
  );
  late final _tags = TextEditingController(
    text: widget.details.tags.join(', '),
  );
  late final _note = TextEditingController(text: widget.details.note);
  late int _stars = widget.details.stars;

  @override
  void dispose() {
    for (final controller in [_title, _year, _tags, _note]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() => Navigator.pop<EditedDetails>(context, (
    title: widget.title == null ? null : _title.text.trim(),
    details: VideoDetails(
      year: VideoDetails.yearFrom(_year.text),
      stars: _stars,
      note: _note.text.trim(),
      tags: VideoDetails.tagsFrom(_tags.text.split(',')),
    ),
  ));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Edit details'),
      actions: [TextButton(onPressed: _save, child: const Text('Save'))],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.title != null)
            TextField(
              controller: _title,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Title (empty restores the original)',
                helperText: 'The file is not renamed.',
              ),
            ),
          TextField(
            controller: _year,
            maxLength: 4,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Year'),
          ),
          Wrap(
            children: [
              for (var star = 1; star <= 5; star++)
                IconButton(
                  tooltip: '$star of 5 stars',
                  isSelected: star <= _stars,
                  // Tapping the current rating clears it.
                  onPressed: () =>
                      setState(() => _stars = _stars == star ? 0 : star),
                  icon: const Icon(Icons.star_border_rounded),
                  selectedIcon: const Icon(Icons.star_rounded),
                ),
            ],
          ),
          TextField(
            controller: _tags,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Tags, separated by commas',
            ),
          ),
          TextField(
            controller: _note,
            maxLength: VideoDetails.maxNote,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
        ],
      ),
    ),
  );
}

/// The stars, tags and note, where any are set.
class DetailsSummary extends StatelessWidget {
  const DetailsSummary({
    super.key,
    required this.stars,
    required this.tags,
    this.note = '',
  });

  final int stars;
  final List<String> tags;
  final String note;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      if (stars > 0)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var star = 1; star <= 5; star++)
              Icon(
                star <= stars ? Icons.star_rounded : Icons.star_border_rounded,
                size: 20,
                semanticLabel: star == 1 ? '$stars of 5 stars' : null,
              ),
          ],
        ),
      if (tags.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [for (final tag in tags) Chip(label: Text(tag))],
        ),
      if (note.isNotEmpty) Text(note),
    ],
  );
}
