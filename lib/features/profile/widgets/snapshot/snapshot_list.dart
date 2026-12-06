import 'package:mangabaka_app/core/theme/theme_context.dart';
import 'package:mangabaka_app/core/localization/localization_service.dart';
import 'package:mangabaka_app/core/theme/app_typography.dart';
import 'package:mangabaka_app/features/library/models/library_entry.dart';
import 'package:mangabaka_app/features/profile/widgets/snapshot/snapshot_list_item.dart';
import 'package:flutter/material.dart';

class SnapshotList extends StatefulWidget {
  final String title;
  final List<LibraryEntry> entries;
  final VoidCallback onFetchMore;
  final bool hasMore;
  final VoidCallback? onRetry;

  const SnapshotList({
    super.key,
    required this.title,
    required this.entries,
    required this.onFetchMore,
    required this.hasMore,
    this.onRetry,
  });

  @override
  State<SnapshotList> createState() => _SnapshotListState();
}

class _SnapshotListState extends State<SnapshotList> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (widget.hasMore &&
        widget.onRetry == null &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200) {
      widget.onFetchMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title.toUpperCase(),
          style: AppTypography.display(
            color: context.colors.text,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 8),
        if (widget.entries.isEmpty && !widget.hasMore)
          Text(LocalizationService().translate('profile_rail_empty')),
        if (widget.entries.isNotEmpty)
          SizedBox(
            height: 180,
            child: ListView.separated(
              controller: _scrollController,
              scrollDirection: Axis.horizontal,
              itemCount: widget.entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  SnapshotListItem(series: widget.entries[index].series),
            ),
          ),
        if (widget.onRetry case final retry?)
          TextButton(
            onPressed: retry,
            child: Text(LocalizationService().translate('retry')),
          ),
      ],
    );
  }
}
