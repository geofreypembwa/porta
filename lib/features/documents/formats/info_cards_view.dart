import 'package:material_ui/material_ui.dart';

import 'info_cards.dart';

/// Contacts or events, one card each, with text that can be selected.
class InfoCardsView extends StatelessWidget {
  const InfoCardsView({
    super.key,
    required this.cards,
    required this.icon,
    required this.textSize,
    this.topInset = 0,
  });

  final List<InfoCard> cards;
  final IconData icon;
  final double textSize;

  /// Room at the top that a bar lies over.
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectionArea(
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(12, topInset + 8, 12, 24),
        itemCount: cards.length,
        itemBuilder: (context, index) {
          final card = cards[index];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          card.title,
                          style: TextStyle(
                            fontSize: textSize * 1.15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  for (final (label, value) in card.fields)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label, style: theme.textTheme.bodySmall),
                          Text(value, style: TextStyle(fontSize: textSize)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
