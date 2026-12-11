import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/error_reporting.dart';
import '../core/i18n.dart';
import 'app_bottom_sheet.dart';
import 'nx_chrome.dart';
import 'nx_icons.dart';
import 'nx_search_debounce.dart';
import 'nx_back_handler.dart';

/// One choice inside a filter group.
class NxFilterOption {
  const NxFilterOption(this.value, this.label, {this.icon});
  final String value;
  final String label;

  /// Shown on the quick chip (e.g. notification categories).
  final IconData? icon;
}

/// A filter section (สถานะ, ประเภท, …). [multi] = several values may be on.
class NxFilterGroup {
  const NxFilterGroup({required this.key, required this.label, required this.options, this.multi = true});
  final String key;
  final String label;
  final List<NxFilterOption> options;
  final bool multi;
}

/// A sort choice. [key] is opaque to the toolbar (e.g. `createdtime:desc`).
class NxSortOption {
  const NxSortOption(this.key, this.label);
  final String key;
  final String label;
}

/// Search text + active filters + sort — what a list screen queries with.
@immutable
class NxListQuery {
  const NxListQuery({this.q = '', this.filters = const {}, this.sort});

  final String q;
  final Map<String, Set<String>> filters;
  final String? sort;

  bool has(String group, String value) => filters[group]?.contains(value) ?? false;
  Set<String> values(String group) => filters[group] ?? const {};
  String? single(String group) {
    final v = filters[group];
    return v == null || v.isEmpty ? null : v.first;
  }

  int get activeFilterCount => filters.values.fold(0, (n, s) => n + s.length);
  bool get isEmpty => q.isEmpty && activeFilterCount == 0;

  NxListQuery copyWith({String? q, Map<String, Set<String>>? filters, String? sort, bool clearSort = false}) =>
      NxListQuery(q: q ?? this.q, filters: filters ?? this.filters, sort: clearSort ? null : (sort ?? this.sort));

  /// Same query without any choice in group [key].
  NxListQuery cleared(String key) => copyWith(filters: {
        for (final e in filters.entries)
          if (e.key != key) e.key: {...e.value},
      });

  NxListQuery toggle(NxFilterGroup g, String value) {
    final next = {
      for (final e in filters.entries) e.key: {...e.value},
    };
    final set = next.putIfAbsent(g.key, () => <String>{});
    if (set.contains(value)) {
      set.remove(value);
    } else {
      if (!g.multi) set.clear();
      set.add(value);
    }
    if (set.isEmpty) next.remove(g.key);
    return copyWith(filters: next);
  }

  Map<String, dynamic> toJson() => {
    'filters': {for (final e in filters.entries) e.key: e.value.toList()},
    if (sort != null) 'sort': sort,
  };

  factory NxListQuery.fromJson(Map<String, dynamic> j) {
    final f = <String, Set<String>>{};
    final raw = j['filters'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is List && v.isNotEmpty) f[k.toString()] = {for (final x in v) x.toString()};
      });
    }
    return NxListQuery(filters: f, sort: j['sort']?.toString());
  }

  @override
  bool operator ==(Object other) =>
      other is NxListQuery && other.q == q && other.sort == sort && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => Object.hash(q, sort, jsonEncode(toJson()));
}

/// A named filter set the user saved ("มุมมองโปรด").
class NxSavedView {
  const NxSavedView(this.name, this.query);
  final String name;
  final NxListQuery query;
}

/// Per-menu memory: last filters/sort, recent searches and saved views.
class NxListPrefs {
  NxListPrefs(this.key);

  /// e.g. `crm_lead_<scope>` — include the user scope so accounts don't mix.
  final String key;

  String get _q => 'nx_list_q_$key';
  String get _r => 'nx_list_recent_$key';
  String get _v => 'nx_list_views_$key';

  Future<NxListQuery?> loadQuery() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_q);
      if (raw == null) return null;
      return NxListQuery.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e, s) {
      ErrorReporting.report(e, s);
      return null;
    }
  }

  Future<void> saveQuery(NxListQuery q) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_q, jsonEncode(q.toJson()));
    } catch (e, s) {
      ErrorReporting.report(e, s);
    }
  }

  Future<List<String>> recents() async {
    try {
      return (await SharedPreferences.getInstance()).getStringList(_r) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> addRecent(String q) async {
    final t = q.trim();
    if (t.isEmpty) return;
    final list = [t, ...(await recents()).where((e) => e != t)].take(8).toList();
    try {
      await (await SharedPreferences.getInstance()).setStringList(_r, list);
    } catch (_) {}
  }

  Future<void> clearRecents() async {
    try {
      await (await SharedPreferences.getInstance()).remove(_r);
    } catch (_) {}
  }

  Future<List<NxSavedView>> views() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_v);
      if (raw == null) return const [];
      return [
        for (final e in (jsonDecode(raw) as List))
          if (e is Map) NxSavedView(e['name'].toString(), NxListQuery.fromJson(Map<String, dynamic>.from(e))),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveViews(List<NxSavedView> views) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _v,
        jsonEncode([
          for (final v in views) {'name': v.name, ...v.query.toJson()},
        ]),
      );
    } catch (_) {}
  }
}

/// Search box + filter / sort chips + result count, shared by every list.
///
/// The screen owns the [NxListQuery] and reloads (server or local) in
/// [onChanged]. Quick filters from the first [quickGroups] show as chips;
/// the rest live in the filter sheet.
class NxListToolbar extends StatefulWidget {
  const NxListToolbar({
    super.key,
    required this.query,
    required this.onChanged,
    this.prefs,
    this.groups = const [],
    this.sorts = const [],
    this.searchHint = 'ค้นหา',
    this.showSearch = true,
    this.liveSearch = false,
    this.resultCount,
    this.quickGroup,
    this.leading = const [],
    this.allowSavedViews = true,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 8),
    this.collapsible = true,
    this.extraActions = const [],
    this.iconMode = true,
    this.openFilters,
    this.onSaveAsView,
  });

  /// "บันทึกเป็นมุมมอง" in the filter sheet (screens with server Custom Views):
  /// called with the chosen filters after the sheet closes.
  final Future<void> Function(NxListQuery query)? onSaveAsView;

  /// Opens a screen's own filter sheet instead of the generic one (returns the
  /// new query, or null when dismissed).
  final Future<NxListQuery?> Function(BuildContext context, NxListQuery query)? openFilters;

  /// Search and filter / sort live as header icons (search box opens on tap,
  /// ready to type); only the quick (status) chips stay under the header.
  /// Off: the classic search box + chip row.
  final bool iconMode;

  /// Fold away while the page reads down (inside [NxScrollScaffold]); search /
  /// filter then live as header icons.
  final bool collapsible;

  /// More header icons while folded (e.g. the board's view switcher), shown
  /// before search / filter.
  final List<NxChromeAction> extraActions;

  /// Chips placed first in the chip row (e.g. the Custom View picker).
  final List<Widget> leading;

  /// Local "saved views" in the filter sheet — off where the server has
  /// real Custom Views instead.
  final bool allowSavedViews;

  final NxListQuery query;
  final ValueChanged<NxListQuery> onChanged;
  final NxListPrefs? prefs;
  final List<NxFilterGroup> groups;
  final List<NxSortOption> sorts;
  final String searchHint;
  final bool showSearch;

  /// Filter as you type (local lists) instead of on submit (server search).
  final bool liveSearch;
  final int? resultCount;

  /// Key of a group whose options are shown inline as chips.
  final String? quickGroup;
  final EdgeInsets padding;

  @override
  State<NxListToolbar> createState() => _NxListToolbarState();
}

class _NxListToolbarState extends State<NxListToolbar> {
  late final TextEditingController _c = TextEditingController(text: widget.query.q);
  final _focus = FocusNode();

  /// Server searches run 2.5 s after the last keystroke (or on the keyboard's
  /// Search key); local filters ([liveSearch]) stay instant.
  final _debounce = NxSearchDebounce();
  List<String> _recents = const [];
  bool _showRecents = false;

  /// Icon mode: search box shown after tapping the header icon.
  bool _searchOpen = false;
  bool get _iconMode => widget.iconMode && _chrome != null;

  void _openSearch() {
    setState(() => _searchOpen = true);
    _chrome?.expand();
    _focusSearchSoon();
  }

  void _closeSearch() {
    _debounce.cancel();
    _focus.unfocus();
    final had = _c.text.isNotEmpty;
    _c.clear();
    setState(() => _searchOpen = false);
    if (had || widget.query.q.isNotEmpty) widget.onChanged(widget.query.copyWith(q: ''));
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(() async {
      if (_focus.hasFocus && widget.prefs != null) {
        final r = await widget.prefs!.recents();
        if (mounted) setState(() => _recents = r);
      }
      if (mounted) setState(() => _showRecents = _focus.hasFocus && _c.text.isEmpty);
    });
  }

  @override
  void didUpdateWidget(covariant NxListToolbar old) {
    super.didUpdateWidget(old);
    if (widget.query.q != _c.text && !_focus.hasFocus) _c.text = widget.query.q;
  }

  NxChrome? _chrome;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = NxChrome.maybeRead(context);
    if (c != _chrome) {
      _chrome?.removeActions(this);
      _chrome = c;
    }
  }

  @override
  void dispose() {
    _chrome?.removeActions(this);
    _debounce.dispose();
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Search icon in the header → open the box *and* the keyboard, ready to
  /// type (the box may only be laid out after the header unfolds).
  void _focusSearchSoon([int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _focus.requestFocus();
      if (_focus.hasFocus || tries >= 6) {
        _c.selection = TextSelection.collapsed(offset: _c.text.length);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      _focusSearchSoon(tries + 1);
    });
  }

  /// Header icons left behind while folded: search, filter (with badge).
  void _registerChrome({required int filterBadge, required bool hasFilters}) {
    final chrome = _chrome;
    if (chrome == null) return;
    if (!widget.collapsible && !widget.iconMode) {
      chrome.removeActions(this);
      return;
    }
    final pin = widget.iconMode;
    chrome.setActions(this, [
      ...widget.extraActions,
      if (widget.showSearch)
        NxChromeAction(
          id: 'search',
          icon: NxI.magnifyingGlass,
          tooltip: 'ค้นหา',
          badge: widget.query.q.isEmpty ? 0 : 1,
          pinned: pin,
          onTap: () {
            if (pin) {
              _searchOpen && widget.query.q.isEmpty && _c.text.isEmpty ? _closeSearch() : _openSearch();
              return;
            }
            chrome.expand();
            _focusSearchSoon();
          },
        ),
      if (hasFilters)
        NxChromeAction(
          id: 'filter',
          icon: NxI.funnel,
          tooltip: 'ตัวกรอง',
          badge: filterBadge,
          pinned: pin,
          onTap: () {
            HapticFeedback.selectionClick();
            _openFilters();
          },
        ),
    ]);
  }

  /// Countdown finished: search, keep the keyboard up for more typing.
  void _searchNow(String v) {
    final t = v.trim();
    if (!mounted || t == widget.query.q) return;
    if (t.isNotEmpty) widget.prefs?.addRecent(t);
    widget.onChanged(widget.query.copyWith(q: t));
  }

  void _submit(String v) {
    _debounce.cancel();
    final t = v.trim();
    widget.prefs?.addRecent(t);
    _focus.unfocus();
    setState(() => _showRecents = false);
    widget.onChanged(widget.query.copyWith(q: t));
  }

  NxFilterGroup? get _quick =>
      widget.quickGroup == null ? null : widget.groups.where((g) => g.key == widget.quickGroup).firstOrNull;

  String? get _sortLabel {
    final s = widget.query.sort;
    if (s == null || widget.sorts.isEmpty) return null;
    return widget.sorts.where((o) => o.key == s).firstOrNull?.label;
  }

  Future<void> _openFilters() async {
    if (widget.openFilters != null) {
      final custom = await widget.openFilters!(context, widget.query);
      if (custom != null) widget.onChanged(custom);
      return;
    }
    final next = await showNxSnapSheet<NxListQuery>(
      context: context,
      title: 'ตัวกรอง',
      snaps: const [0.6, 0.85],
      builder: (ctx, controller) => _FilterSheet(
        query: widget.query,
        groups: widget.groups,
        sorts: widget.sorts,
        prefs: widget.allowSavedViews ? widget.prefs : null,
        controller: controller,
        saveAsView: widget.onSaveAsView != null,
      ),
    );
    if (next == null) return;
    if (next is _SaveAsView) {
      await widget.onSaveAsView?.call(next.query);
      return;
    }
    widget.onChanged(next);
  }

  Future<void> _openSort() async {
    final cs = Theme.of(context).colorScheme;
    final picked = await showAppBottomSheet<String>(
      context: context,
      title: 'เรียงตาม',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in widget.sorts)
            ListTile(
              title: Text(tr(o.label)),
              trailing: (widget.query.sort ?? widget.sorts.first.key) == o.key
                  ? Icon(NxI.check, color: cs.primary)
                  : null,
              onTap: () => Navigator.pop(context, o.key),
            ),
        ],
      ),
    );
    if (picked != null) widget.onChanged(widget.query.copyWith(sort: picked));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final q = widget.query;
    final quick = _quick;
    final sheetGroups = widget.groups.where((g) => g.key != widget.quickGroup).toList();
    final sheetCount = [for (final g in sheetGroups) q.values(g.key).length].fold(0, (a, b) => a + b);

    Widget chip({required String label, required bool on, required VoidCallback onTap, IconData? icon, int badge = 0}) {
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          avatar: icon == null ? null : Icon(icon, size: 16, color: on ? cs.onPrimary : cs.onSurfaceVariant),
          label: Text(badge > 0 ? '${tr(label)} · $badge' : tr(label)),
          selected: on,
          showCheckmark: false,
          onSelected: (_) {
            HapticFeedback.selectionClick();
            onTap();
          },
          labelStyle: TextStyle(color: on ? cs.onPrimary : cs.onSurface, fontWeight: FontWeight.w500),
          selectedColor: cs.primary,
          side: BorderSide(color: on ? cs.primary : cs.outlineVariant.withValues(alpha: 0.7)),
          visualDensity: VisualDensity.compact,
        ),
      );
    }

    final hasChips =
        quick != null ||
        widget.leading.isNotEmpty ||
        (!_iconMode && (sheetGroups.isNotEmpty || widget.sorts.isNotEmpty));
    final sortOn = q.sort != null && widget.sorts.isNotEmpty && q.sort != widget.sorts.first.key;
    _registerChrome(
      hasFilters: widget.groups.isNotEmpty || widget.sorts.isNotEmpty,
      filterBadge: q.activeFilterCount + (sortOn ? 1 : 0),
    );
    // Back closes an open search box before leaving the page.
    return NxBackHandler(
      active: _iconMode && _searchOpen,
      onBack: _closeSearch,
      child: NxChromeCollapse(
        // Keep it open while the user is typing in it.
        enabled: widget.collapsible && !_focus.hasFocus,
        child: _body(context, q, quick, sheetGroups, sheetCount, chip, hasChips),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    NxListQuery q,
    NxFilterGroup? quick,
    List<NxFilterGroup> sheetGroups,
    int sheetCount,
    Widget Function({required String label, required bool on, required VoidCallback onTap, IconData? icon, int badge})
    chip,
    bool hasChips,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showSearch && (!_iconMode || _searchOpen || q.q.isNotEmpty))
            TextField(
              key: const ValueKey('nx-list-search'),
              controller: _c,
              focusNode: _focus,
              textInputAction: TextInputAction.search,
              onSubmitted: _submit,
              onChanged: (v) {
                setState(() => _showRecents = _focus.hasFocus && v.isEmpty);
                if (widget.liveSearch) {
                  widget.onChanged(q.copyWith(q: v.trim()));
                } else {
                  _debounce.schedule(() => _searchNow(_c.text));
                }
              },
              decoration: InputDecoration(
                hintText: tr(widget.searchHint),
                prefixIcon: const Icon(NxI.magnifyingGlass, size: 20),
                isDense: true,
                suffixIcon: _c.text.isEmpty && !_iconMode
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          NxSearchCountdown(debounce: _debounce),
                          IconButton(
                            tooltip: tr(_iconMode ? 'ปิดค้นหา' : 'ล้าง'),
                            icon: const Icon(NxI.x, size: 18),
                            onPressed: () {
                              if (_iconMode) {
                                _closeSearch();
                                return;
                              }
                              _debounce.cancel();
                              _c.clear();
                              setState(() {});
                              widget.onChanged(q.copyWith(q: ''));
                            },
                          ),
                        ],
                      ),
              ),
            ),
          if (hasChips || _recents.isNotEmpty) ...[
            const SizedBox(height: 8),
            // While the empty search box is focused the chip row shows recent
            // searches instead (same height, so floating headers don't jump).
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _showRecents && _recents.isNotEmpty
                  ? Row(
                      children: [
                        Icon(NxI.clockCounterClockwise, size: 16, color: cs.onSurfaceVariant),
                        const SizedBox(width: 6),
                        for (final r in _recents)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ActionChip(
                              label: Text(r),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                _c.text = r;
                                _submit(r);
                              },
                            ),
                          ),
                        TextButton(
                          onPressed: () async {
                            await widget.prefs?.clearRecents();
                            if (mounted) setState(() => _recents = const []);
                          },
                          child: Text(tr('ล้างประวัติ')),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        ...widget.leading,
                        if (sheetGroups.isNotEmpty && !_iconMode)
                          chip(
                            label: 'ตัวกรอง',
                            icon: NxI.funnel,
                            on: sheetCount > 0,
                            badge: sheetCount,
                            onTap: _openFilters,
                          ),
                        if (widget.sorts.isNotEmpty && !_iconMode)
                          chip(
                            label: _sortLabel ?? 'เรียง',
                            icon: NxI.sortAscending,
                            on: q.sort != null && q.sort != widget.sorts.first.key,
                            onTap: _openSort,
                          ),
                        if (quick != null)
                          for (final o in quick.options)
                            chip(
                              label: o.label,
                              icon: o.icon,
                              on: q.has(quick.key, o.value),
                              onTap: () => widget.onChanged(q.toggle(quick, o.value)),
                            ),
                      ],
                    ),
            ),
          ],
          if (!q.isEmpty || widget.resultCount != null)
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  if (widget.resultCount != null)
                    Text(
                      tr('${widget.resultCount} รายการ'),
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  const Spacer(),
                  if (!q.isEmpty)
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: () {
                        _c.clear();
                        widget.onChanged(NxListQuery(sort: q.sort));
                      },
                      icon: const Icon(NxI.x, size: 16),
                      label: Text(tr('ล้างตัวกรอง')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The sheet's answer "save these filters as a view" (not applied to the list).
class _SaveAsView extends NxListQuery {
  _SaveAsView(this.query);
  final NxListQuery query;
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.query, required this.groups, this.prefs, this.controller, this.sorts = const [], this.saveAsView = false});

  /// Offer "บันทึกเป็นมุมมอง" (pops a [_SaveAsView]).
  final bool saveAsView;
  final NxListQuery query;
  final List<NxFilterGroup> groups;

  /// Sort choices on top (the folded header has one funnel for both).
  final List<NxSortOption> sorts;
  final NxListPrefs? prefs;
  final ScrollController? controller;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late NxListQuery _q = widget.query;
  List<NxSavedView> _views = const [];
  String _find = '';

  /// Groups with many options start folded to their first few choices.
  final Set<String> _expanded = {};
  static const _foldAt = 8;

  /// Long sheets list groups as headers that open on tap: the first group and
  /// those with a choice start open.
  late final Set<String> _open = {
    // The first group with real choices (สถานะ); one-choice groups are a single row anyway.
    ?widget.groups.where((g) => g.options.length > 1).firstOrNull?.key,
    for (final g in widget.groups)
      if (widget.query.values(g.key).isNotEmpty) g.key,
  };
  bool get _accordion => widget.groups.length > 5;

  @override
  void initState() {
    super.initState();
    widget.prefs?.views().then((v) {
      if (mounted) setState(() => _views = v);
    });
  }

  Future<void> _saveView() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('บันทึกมุมมอง')),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('ชื่อมุมมอง')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ยกเลิก'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('บันทึก'))),
        ],
      ),
    );
    final n = name.text.trim();
    name.dispose();
    if (ok != true || n.isEmpty || widget.prefs == null) return;
    final next = [..._views.where((v) => v.name != n), NxSavedView(n, _q.copyWith(q: ''))];
    await widget.prefs!.saveViews(next);
    if (mounted) setState(() => _views = next);
  }

  Future<void> _deleteView(NxSavedView v) async {
    final next = _views.where((e) => e.name != v.name).toList();
    await widget.prefs?.saveViews(next);
    if (mounted) setState(() => _views = next);
  }

  bool _groupMatches(NxFilterGroup g) {
    if (_find.isEmpty) return true;
    final f = _find.toLowerCase();
    return tr(g.label).toLowerCase().contains(f) ||
        g.label.toLowerCase().contains(f) ||
        g.options.any((o) => tr(o.label).toLowerCase().contains(f));
  }

  /// One rounded card per part of the sheet (sort, each filter group, views).
  Widget _card(BuildContext context, {required Widget title, required Widget child, Key? key}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, const SizedBox(height: 10), child]),
    );
  }

  Widget _chip(BuildContext context, {required String label, required bool on, required VoidCallback onTap, Key? key}) {
    final cs = Theme.of(context).colorScheme;
    return FilterChip(
      key: key,
      label: Text(tr(label)),
      selected: on,
      showCheckmark: on,
      onSelected: (_) {
        HapticFeedback.selectionClick();
        onTap();
      },
      shape: const StadiumBorder(),
      selectedColor: cs.primary,
      checkmarkColor: cs.onPrimary,
      side: BorderSide(color: on ? cs.primary : cs.outlineVariant),
      labelStyle: TextStyle(color: on ? cs.onPrimary : null, fontWeight: on ? FontWeight.w600 : null),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = widget.groups.where(_groupMatches).toList();
    // Everything chosen, as removable chips at the top.
    final active = <(NxFilterGroup, NxFilterOption)>[
      for (final g in widget.groups)
        for (final o in g.options)
          if (_q.has(g.key, o.value)) (g, o),
    ];
    final canClear = _q.activeFilterCount > 0 || _q.sort != null;
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: widget.controller,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            children: [
              if (widget.groups.length > 5)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    onChanged: (v) => setState(() => _find = v.trim()),
                    decoration: InputDecoration(
                      hintText: tr('ค้นหาฟิลด์…'),
                      prefixIcon: const Icon(NxI.magnifyingGlass, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor: cs.onSurface.withValues(alpha: 0.05),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: cs.primary)),
                    ),
                  ),
                ),
              if (active.isNotEmpty && _find.isEmpty)
                Padding(
                  key: const ValueKey('filter-active'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final (g, o) in active)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InputChip(
                            label: Text('${tr(g.label)}: ${tr(o.label)}'),
                            deleteIcon: const Icon(NxI.x, size: 14),
                            onDeleted: () => setState(() => _q = _q.toggle(g, o.value)),
                            shape: const StadiumBorder(),
                            backgroundColor: cs.primary.withValues(alpha: 0.10),
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                    ]),
                  ),
                ),
              if (_views.isNotEmpty && _find.isEmpty)
                _card(
                  context,
                  title: Text(tr('มุมมองที่บันทึกไว้'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final v in _views)
                      InputChip(
                        deleteIcon: const Icon(NxI.x, size: 16),
                        avatar: const Icon(NxI.star, size: 16),
                        label: Text(v.name),
                        shape: const StadiumBorder(),
                        onPressed: () => Navigator.pop(context, v.query.copyWith(q: widget.query.q)),
                        onDeleted: () => _deleteView(v),
                      ),
                  ]),
                ),
              // Sort: one scrolling row, no card.
              if (widget.sorts.isNotEmpty && _find.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 8),
                      child: Row(children: [
                        Icon(NxI.sortAscending, size: 15, color: cs.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Text(tr('เรียงตาม'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final o in widget.sorts)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _chip(
                              context,
                              label: o.label,
                              on: (_q.sort ?? widget.sorts.first.key) == o.key,
                              onTap: () => setState(() => _q = _q.copyWith(sort: o.key)),
                            ),
                          ),
                      ]),
                    ),
                  ]),
                ),
              for (final g in groups) _group(context, g),
            ],
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.paddingOf(context).bottom),
          decoration: BoxDecoration(
            color: theme.bottomSheetTheme.backgroundColor ?? cs.surface,
            border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5), width: 0.5)),
          ),
          child: Row(
            children: [
              if (widget.saveAsView && _q.activeFilterCount > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: IconButton.outlined(
                    key: const ValueKey('filter-save-view'),
                    tooltip: tr('บันทึกเป็นมุมมอง'),
                    style: IconButton.styleFrom(minimumSize: const Size(48, 48), side: BorderSide(color: cs.outlineVariant)),
                    onPressed: () => Navigator.pop(context, _SaveAsView(_q)),
                    icon: Icon(NxI.star, color: cs.primary),
                  ),
                )
              else if (widget.prefs != null && _q.activeFilterCount > 0)
                IconButton(tooltip: tr('บันทึกมุมมอง'), onPressed: _saveView, icon: const Icon(NxI.star)),
              SizedBox(
                height: 48,
                child: OutlinedButton(
                  key: const ValueKey('filter-clear'),
                  style: OutlinedButton.styleFrom(
                    shape: const StadiumBorder(),
                    foregroundColor: cs.onSurface,
                    side: BorderSide(color: canClear ? cs.outline : cs.outlineVariant.withValues(alpha: 0.5)),
                  ),
                  onPressed: canClear ? () => setState(() => _q = NxListQuery(q: _q.q)) : null,
                  child: Text(tr('ล้างทั้งหมด')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    key: const ValueKey('filter-apply'),
                    style: FilledButton.styleFrom(shape: const StadiumBorder()),
                    onPressed: () => Navigator.pop(context, _q),
                    child: Text(_q.activeFilterCount > 0 ? tr('ใช้ตัวกรอง (${_q.activeFilterCount})') : tr('ใช้ตัวกรอง')),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One filter group: a card whose header (title · what is chosen · count)
  /// folds it open / closed when the sheet is long.
  Widget _group(BuildContext context, NxFilterGroup g) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final f = _find.toLowerCase();
    var opts = g.options;
    if (f.isNotEmpty && !tr(g.label).toLowerCase().contains(f)) {
      opts = opts.where((o) => tr(o.label).toLowerCase().contains(f)).toList();
    }
    final fold = opts.length > _foldAt && !_expanded.contains(g.key) && _find.isEmpty;
    // Keep selected choices visible even when folded.
    final shown = fold ? [...opts.take(_foldAt), ...opts.skip(_foldAt).where((o) => _q.has(g.key, o.value))] : opts;
    final chosen = [for (final o in g.options) if (_q.has(g.key, o.value)) tr(o.label)];
    final n = chosen.length;
    // One choice only (ขอบเขต: ของฉัน): title and its chip on one row.
    if (_accordion && g.options.length == 1 && _find.isEmpty) {
      final o = g.options.first;
      final on = _q.has(g.key, o.value);
      return Container(
        key: ValueKey('filter-group-${g.key}'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: (on ? cs.primary : cs.outlineVariant).withValues(alpha: on ? 0.45 : 0.35)),
        ),
        child: Row(children: [
          Expanded(child: Text(tr(g.label), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
          _chip(context, label: o.label, on: on, onTap: () => setState(() => _q = _q.toggle(g, o.value))),
        ]),
      );
    }
    final open = !_accordion || _find.isNotEmpty || _open.contains(g.key);
    final title = Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr(g.label), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          if (!open && n > 0)
            Text(
              chosen.join(', '),
              key: ValueKey('filter-summary-${g.key}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
            ),
        ]),
      ),
      if (n > 0) ...[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(10)),
          child: Text('$n', style: theme.textTheme.labelSmall?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w700)),
        ),
        if (open)
          TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: () => setState(() => _q = _q.cleared(g.key)),
            child: Text(tr('ล้าง')),
          ),
      ],
      if (_accordion && _find.isEmpty) ...[
        const SizedBox(width: 4),
        AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: const Duration(milliseconds: 180),
          child: Icon(NxI.caretDown, size: 18, color: cs.onSurfaceVariant),
        ),
      ],
    ]);
    return Container(
      key: ValueKey('filter-group-${g.key}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: (n > 0 ? cs.primary : cs.outlineVariant).withValues(alpha: n > 0 ? 0.45 : 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: ValueKey('filter-head-${g.key}'),
          borderRadius: BorderRadius.circular(18),
          onTap: !_accordion || _find.isNotEmpty
              ? null
              : () => setState(() => _open.contains(g.key) ? _open.remove(g.key) : _open.add(g.key)),
          child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 12, 12), child: title),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final o in shown)
                      _chip(context, label: o.label, on: _q.has(g.key, o.value), onTap: () => setState(() => _q = _q.toggle(g, o.value))),
                    if (fold)
                      ActionChip(
                        shape: const StadiumBorder(),
                        label: Text(tr('ดูทั้งหมด (${opts.length})')),
                        onPressed: () => setState(() => _expanded.add(g.key)),
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}

/// Applies a [NxListQuery] to an in-memory list (menus whose API has no
/// server-side filters): free-text search, per-group predicates, sort.
List<T> nxApplyLocalQuery<T>(
  List<T> items,
  NxListQuery q, {
  required String Function(T item) text,
  Map<String, bool Function(T item, Set<String> values)> filters = const {},
  Map<String, int Function(T a, T b)> sorts = const {},
}) {
  final needle = q.q.trim().toLowerCase();
  final out = items.where((it) {
    if (needle.isNotEmpty && !text(it).toLowerCase().contains(needle)) return false;
    for (final e in q.filters.entries) {
      final f = filters[e.key];
      if (f != null && e.value.isNotEmpty && !f(it, e.value)) return false;
    }
    return true;
  }).toList();
  final s = q.sort == null ? null : sorts[q.sort];
  if (s != null) out.sort(s);
  return out;
}

/// The toolbar's filter + sort sheet on its own (screens whose filters live
/// behind a header icon, e.g. the calendar). Returns the new query or null.
Future<NxListQuery?> showNxFilterSheet(
  BuildContext context, {
  required NxListQuery query,
  required List<NxFilterGroup> groups,
  List<NxSortOption> sorts = const [],
}) => showNxSnapSheet<NxListQuery>(
  context: context,
  title: 'ตัวกรอง',
  snaps: const [0.6, 0.92],
  builder: (ctx, controller) => _FilterSheet(query: query, groups: groups, sorts: sorts, controller: controller),
);
