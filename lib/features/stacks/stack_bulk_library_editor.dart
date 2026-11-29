part of 'stack_ui.dart';

class _StackBulkLibraryEditor extends StatefulWidget {
  const _StackBulkLibraryEditor({
    required this.controller,
    required this.library,
    required this.lease,
    required this.stack,
    required this.series,
    required this.canSubmit,
    required this.verifyAccess,
  });

  final StackController controller;
  final LibraryService library;
  final LibraryCacheLease lease;
  final StackSummary stack;
  final List<Series> series;
  final bool Function() canSubmit;
  final Future<bool> Function() verifyAccess;

  @override
  State<_StackBulkLibraryEditor> createState() =>
      _StackBulkLibraryEditorState();
}

class _StackBulkLibraryEditorState extends State<_StackBulkLibraryEditor>
    with EditorDismissal<_StackBulkLibraryEditor> {
  final _form = GlobalKey<FormState>();
  final _start = TextEditingController();
  final _finish = TextEditingController();
  final _chosen = <int>{};
  late final TextEditingController _note;
  late final String _source;
  String _state = 'plan_to_read';
  int _priority = 20;
  bool _private = false;
  bool _submitting = false;
  late Future<List<AccountLibraryList>> _lists;
  String? _errorMessage;

  @override
  bool get exitLocked => _submitting;
  @override
  bool get hasPendingEdits =>
      widget.canSubmit() &&
      (_state != 'plan_to_read' ||
          _priority != 20 ||
          _private ||
          _chosen.isNotEmpty ||
          _start.text.isNotEmpty ||
          _finish.text.isNotEmpty ||
          _note.text != _source);

  @override
  void initState() {
    super.initState();
    final link = widget.stack.canonicalUrl;
    _source = link == null || widget.stack.visibility == StackVisibility.draft
        ? ''
        : '[${_t('stack_bulk_source')}](<$link>)';
    _note = TextEditingController(text: _source);
    _lists = widget.library.fetchAccountLibraryLists(widget.lease);
  }

  @override
  void dispose() {
    _start.dispose();
    _finish.dispose();
    _note.dispose();
    super.dispose();
  }

  EntryField<String> _optional(String value) =>
      value.isEmpty ? const EntryField.omitted() : EntryField.set(value);

  Future<void> _save() async {
    if (_submitting || !widget.canSubmit()) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      unawaited(Scrollable.ensureVisible(invalid.first.context));
      return;
    }
    FocusScope.of(context).unfocus();
    final draft = LibraryEntryDraft(
      lease: widget.lease,
      seriesId: widget.series.first.id,
      state: EntryField.set(_state),
      priority: EntryField.set(_priority),
      startDate: _optional(_start.text.trim()),
      finishDate: _optional(_finish.text.trim()),
      lists: _chosen.isEmpty
          ? const EntryField.omitted()
          : EntryField.set(_chosen.toList()),
      isPrivate: EntryField.set(_private),
      note: _optional(_note.text),
    );
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      if (!await widget.verifyAccess()) {
        if (mounted) {
          setState(() => _errorMessage = _t('stack_refresh_required'));
        }
        return;
      }
      final result = await widget.library.insertLibraryBatch(
        draft,
        widget.series,
        canSubmit: widget.canSubmit,
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage = _t(
            widget.canSubmit()
                ? 'stack_bulk_rejected'
                : 'stack_authorization_changed',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _date(TextEditingController controller, String label, bool enabled) =>
      DetailedEditorField(
        label: _t(label),
        child: TextFormField(
          controller: controller,
          enabled: enabled,
          keyboardType: TextInputType.datetime,
          decoration: detailedEditorDecoration(
            context,
          ).copyWith(hintText: 'YYYY-MM-DD'),
          validator: (value) {
            final date = value?.trim() ?? '';
            if (date.isEmpty) return null;
            if (!LibraryEntryDraft.isValidDate(date)) {
              return _t('library_editor_invalid_date');
            }
            final start = _start.text.trim();
            if (controller == _finish &&
                LibraryEntryDraft.isValidDate(start) &&
                date.compareTo(start) < 0) {
              return _t('stack_bulk_date_order');
            }
            return null;
          },
        ),
      );

  Widget _memberships(bool enabled) => FutureBuilder<List<AccountLibraryList>>(
    future: _lists,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Wrap(
          children: [
            Text(_t('library_editor_lists_failed')),
            TextButton(
              onPressed: enabled
                  ? () => setState(
                      () => _lists = widget.library.fetchAccountLibraryLists(
                        widget.lease,
                      ),
                    )
                  : null,
              child: Text(_t('retry')),
            ),
          ],
        );
      }
      final lists = snapshot.data;
      if (lists == null) return Text(_t('library_editor_lists_loading'));
      if (lists.isEmpty) return Text(_t('library_editor_lists_empty'));
      return Wrap(
        spacing: 8,
        children: [
          for (final list in lists)
            FilterChip(
              label: Text(list.name),
              selected: _chosen.contains(list.id),
              onSelected:
                  !enabled ||
                      (_chosen.length == 30 && !_chosen.contains(list.id))
                  ? null
                  : (selected) => setState(() {
                      if (selected) {
                        _chosen.add(list.id);
                      } else {
                        _chosen.remove(list.id);
                      }
                    }),
            ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.controller,
      widget.library.auth,
      SettingsManager(),
    ]),
    builder: (context, _) {
      final live = widget.canSubmit();
      final enabled = live && !_submitting;
      return guardEditorDismissal(
        _editorSheet(
          context,
          compact: false,
          canDrag: () => !exitLocked,
          dismiss: requestEditorDismissal,
          body: (scroll) => SafeArea(
            top: false,
            minimum: _stackEditorInsets,
            child: Form(
              key: _form,
              child: SingleChildScrollView(
                controller: scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _count('stack_add_n_to_library', widget.series.length),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    if (!live)
                      Text(_t('stack_authorization_changed'))
                    else ...[
                      SizedBox(
                        height: 66,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.series.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final series = widget.series[index];
                            return Semantics(
                              label: _title(series),
                              image: true,
                              child: _seriesThumbnail(
                                context,
                                series,
                                width: 44,
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(_t('stack_bulk_shared_fields')),
                      const SizedBox(height: 12),
                      DetailedEditorField(
                        label: _t('status'),
                        child: LibraryStatusDropdown(
                          value: _state,
                          onChanged: enabled
                              ? (state) => setState(() => _state = state)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DetailedEditorField(
                        label: _t('library_editor_priority'),
                        child: DropdownButtonFormField<int>(
                          initialValue: _priority,
                          isExpanded: true,
                          decoration: detailedEditorDecoration(context),
                          items: [
                            for (final (value, key) in [
                              (10, 'stack_bulk_priority_low'),
                              (20, 'stack_bulk_priority_medium'),
                              (30, 'stack_bulk_priority_high'),
                            ])
                              DropdownMenuItem(
                                value: value,
                                child: Text(_t(key)),
                              ),
                          ],
                          onChanged: enabled
                              ? (value) => setState(() => _priority = value!)
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _date(_start, 'library_editor_start_date', enabled),
                      const SizedBox(height: 12),
                      _date(_finish, 'library_editor_finish_date', enabled),
                      const SizedBox(height: 16),
                      Text(
                        _t('library_editor_lists'),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      _memberships(enabled),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_t('library_editor_private')),
                        value: _private,
                        onChanged: enabled
                            ? (value) => setState(() => _private = value)
                            : null,
                      ),
                      LibraryNotesEditor(
                        controller: _note,
                        enabled: enabled,
                        decoration: detailedEditorDecoration(context),
                        validator: (_) => null,
                      ),
                    ],
                    if (_submitting) const LinearProgressIndicator(),
                    if (_errorMessage case final message?) Text(message),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        TextButton(
                          onPressed: exitLocked ? null : requestEditorDismissal,
                          child: Text(_t('cancel')),
                        ),
                        FilledButton(
                          onPressed: enabled ? _save : null,
                          child: Text(_t('save')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
