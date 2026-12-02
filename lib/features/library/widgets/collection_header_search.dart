import 'package:flutter/material.dart';
import 'package:mangabaka_app/shared/widgets/floating_search_action.dart';

/// Keeps independent queries and field visibility for the two retained tabs.
class CollectionHeaderSearch extends ChangeNotifier {
  CollectionHeaderSearch() {
    lists.addListener(notifyListeners);
    stacks.addListener(notifyListeners);
  }

  final lists = FloatingSearchController();
  final stacks = FloatingSearchController();
  bool _showStacks = false;

  FloatingSearchController get _active => _showStacks ? stacks : lists;
  bool get expanded => _active.visible;

  void switchContext({required bool stacks}) {
    if (_showStacks == stacks) return;
    _active.focus.unfocus();
    _showStacks = stacks;
    notifyListeners();
  }

  void open() => _active.open();
  void close() => _active.close();

  void reset() {
    _showStacks = false;
    lists.close();
    stacks.close();
  }

  @override
  void dispose() {
    lists.dispose();
    stacks.dispose();
    super.dispose();
  }
}
