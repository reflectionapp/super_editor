import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test_runners/flutter_test_runners.dart';
import 'package:super_editor/super_editor.dart';
import 'package:super_editor/super_editor_test.dart';

import '../../test_tools.dart';

/// Gestures and IME reporting that outlive the app leaving the foreground.
///
/// iOS can keep delivering a gesture's events after the app goes inactive, e.g., when the
/// user swipes home mid-drag, while the app tears down focus, selection, and the IME.
void main() {
  group('SuperEditor > iOS > app lifecycle >', () {
    tearDown(() {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    testWidgetsOnIos('ends a handle drag when the app leaves the foreground', (tester) async {
      final context = await tester //
          .createDocument()
          .fromMarkdown('This is a paragraph')
          .withEditorSize(const Size(500, 500))
          .pump();
      final nodeId = context.document.first.id;

      // Select "This" and start dragging the downstream handle.
      await tester.doubleTapInParagraph(nodeId, 0);
      final selectionBeforeDrag = SuperEditorInspector.findDocumentSelection();
      final gesture = await tester.pressDownOnDownstreamMobileHandle();
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();

      // The app leaves the foreground, and the app clears the selection as it unfocuses
      // the editor, while the finger is still down.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      context.editor.execute([const ClearSelectionRequest()]);
      await tester.pump();

      // iOS keeps reporting the drag.
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump(kTapTimeout);

      // The late drag events neither crashed nor restored a selection.
      expect(tester.takeException(), isNull);
      expect(SuperEditorInspector.findDocumentSelection(), isNull);
      expect(selectionBeforeDrag, isNotNull);
    });

    testWidgetsOnIos('stops auto-scrolling when the selection is cleared mid-drag', (tester) async {
      final context = await tester //
          .createDocument()
          .fromMarkdown(List.filled(40, 'This is a paragraph').join('\n\n'))
          .withEditorSize(const Size(500, 500))
          .pump();
      final nodeId = context.document.first.id;

      // Select "This" and start dragging the downstream handle.
      await tester.doubleTapInParagraph(nodeId, 0);
      final gesture = await tester.pressDownOnDownstreamMobileHandle();
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();

      // The selection goes away while the finger is still down.
      context.editor.execute([const ClearSelectionRequest()]);
      await tester.pump();

      // The finger moves into the auto-scroll region at the bottom of the editor.
      await gesture.moveTo(tester.getBottomLeft(find.byType(SuperEditor)) + const Offset(100, -5));
      await tester.pump();
      await gesture.up();
      await tester.pump(kTapTimeout);
      await tester.pump(const Duration(seconds: 1));

      // The ended drag left no auto-scroll running and no magnifier up.
      expect(tester.takeException(), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(SuperEditorInspector.isMobileMagnifierVisible(), isFalse);
    });

    testWidgetsOnIos('ignores floating cursor movement after the app leaves the foreground', (tester) async {
      final context = await tester //
          .createDocument()
          .fromMarkdown('This is a paragraph')
          .withEditorSize(const Size(500, 500))
          .pump();
      final nodeId = context.document.first.id;

      // Place the caret at "|This is a paragraph" and start the floating cursor.
      await tester.placeCaretInParagraph(nodeId, 0);
      await tester.startFloatingCursorGesture();
      await tester.pump();

      // The app leaves the foreground with the floating cursor still active.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      // iOS keeps reporting floating cursor movement.
      await tester.updateFloatingCursorGesture(const Offset(100, 0));
      await tester.pump();

      // The caret didn't move, because the floating cursor session ended.
      expect(tester.takeException(), isNull);
      expect(
        SuperEditorInspector.findDocumentSelection(),
        selectionEquivalentTo(
          DocumentSelection.collapsed(
            position: DocumentPosition(nodeId: nodeId, nodePosition: const TextNodePosition(offset: 0)),
          ),
        ),
      );
    });

    testWidgetsOnIos('ignores floating cursor movement for a session that a recreated editor never saw start',
        (tester) async {
      final editorKey = ValueNotifier<Key>(UniqueKey());
      addTearDown(editorKey.dispose);
      final context = await tester //
          .createDocument()
          .fromMarkdown('This is a paragraph')
          .withEditorSize(const Size(500, 500))
          .withCustomWidgetTreeBuilder(
            (superEditor) => MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder<Key>(
                  valueListenable: editorKey,
                  builder: (context, key, _) => KeyedSubtree(key: key, child: superEditor),
                ),
              ),
            ),
          )
          .pump();
      final nodeId = context.document.first.id;

      // Place the caret and start the floating cursor.
      await tester.placeCaretInParagraph(nodeId, 0);
      await tester.startFloatingCursorGesture();
      await tester.pump();

      // The app recreates the editor mid-session, e.g., while rebuilding the page as it
      // leaves the foreground. The new editor takes over the shared IME connection.
      editorKey.value = UniqueKey();
      await tester.pump();

      // iOS keeps reporting movement for the session that began before the rebuild.
      await tester.updateFloatingCursorGesture(const Offset(100, 0));
      await tester.pump();
      await tester.stopFloatingCursorGesture();
      await tester.pump();

      expect(tester.takeException(), isNull);
    });

    testWidgetsOnIos('stops reporting its geometry to the IME while detached', (tester) async {
      final detacherKey = GlobalKey<_DetachableState>();
      final context = await tester //
          .createDocument()
          .fromMarkdown('This is a paragraph')
          .withEditorSize(const Size(500, 500))
          .withCustomWidgetTreeBuilder(
            (superEditor) => MaterialApp(
              home: Scaffold(
                body: _Detachable(key: detacherKey, child: superEditor),
              ),
            ),
          )
          .pump();

      // Attach to the IME, which starts reporting the editor's geometry every frame.
      await tester.placeCaretInParagraph(context.document.first.id, 0);

      // Detach the editor's render objects while its widgets stay mounted.
      detacherKey.currentState!.detach();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}

/// Removes its child's render object from the render tree on request, while leaving the
/// child's widgets and elements mounted, as happens to an editor that's being torn down.
class _Detachable extends StatefulWidget {
  const _Detachable({super.key, required this.child});

  final Widget child;

  @override
  State<_Detachable> createState() => _DetachableState();
}

class _DetachableState extends State<_Detachable> {
  final _renderKey = GlobalKey();

  void detach() {
    (_renderKey.currentContext!.findRenderObject()! as _RenderDetachable).detachChild();
  }

  @override
  Widget build(BuildContext context) => _DetachableRenderWidget(key: _renderKey, child: widget.child);
}

class _DetachableRenderWidget extends SingleChildRenderObjectWidget {
  const _DetachableRenderWidget({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDetachable();
}

class _RenderDetachable extends RenderProxyBox {
  void detachChild() {
    // Dropping the child detaches its whole subtree from the pipeline owner.
    child = null;
    markNeedsLayout();
  }
}
