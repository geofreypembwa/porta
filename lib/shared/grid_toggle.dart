import 'package:material_ui/material_ui.dart';

/// The one button that turns a list into a grid and back, with the same words
/// and pictures in every section.
class GridToggle extends StatelessWidget {
  const GridToggle({
    super.key,
    required this.grid,
    required this.onChanged,
    this.folders = false,
  });

  /// The button for the folders above a list that has its own.
  final bool folders;

  /// What is shown now.
  final bool grid;

  /// Null while the list cannot change.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Show ${folders ? 'folders ' : ''}as ${grid ? 'list' : 'grid'}',
    icon: Icon(grid ? Icons.view_list_outlined : Icons.grid_view_outlined),
    onPressed: onChanged == null ? null : () => onChanged!(!grid),
  );
}
