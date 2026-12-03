import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/collapsing_header.dart';

void main() {
  testWidgets('the header hides top first before its list scrolls', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    late CollapsingHeaderController header;
    await tester.pumpWidget(
      MaterialApp(
        home: _Host(scroll: scroll, onHeader: (value) => header = value),
      ),
    );

    // A drag up is spent on the header; the list stays at its top.
    await tester.drag(find.text('Row 3'), const Offset(0, -60));
    await tester.pump();
    expect(header.hidden, greaterThan(0));
    expect(header.hidden, lessThan(100));
    expect(scroll.offset, 0);
    // The top line goes first.
    expect(find.text('Banner').hitTestable(), findsNothing);
    expect(find.text('Tabs').hitTestable(), findsOneWidget);

    // Once the header is gone the list scrolls.
    await tester.drag(find.text('Row 3'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(header.hidden, 100);
    expect(scroll.offset, greaterThan(0));

    // A drag down brings the header back before the list moves.
    final before = scroll.offset;
    await tester.drag(find.text('Row 8'), const Offset(0, 60));
    await tester.pump();
    expect(header.hidden, lessThan(100));
    expect(scroll.offset, before);
    expect(tester.takeException(), isNull);
  });
}

class _Host extends StatefulWidget {
  const _Host({required this.scroll, required this.onHeader});

  final ScrollController scroll;
  final ValueChanged<CollapsingHeaderController> onHeader;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final _header = CollapsingHeaderController(this);

  @override
  void initState() {
    super.initState();
    widget.onHeader(_header);
  }

  @override
  void dispose() {
    _header.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CollapsingHeader(
          controller: _header,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 50, child: Text('Banner')),
              SizedBox(height: 50, child: Text('Tabs')),
            ],
          ),
        ),
        Expanded(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              physics: CollapsingHeaderPhysics(
                header: _header,
                parent: const ClampingScrollPhysics(),
              ),
            ),
            child: ListView.builder(
              controller: widget.scroll,
              itemExtent: 50,
              itemCount: 60,
              itemBuilder: (context, index) => Text('Row $index'),
            ),
          ),
        ),
      ],
    ),
  );
}
