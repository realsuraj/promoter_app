// ignore_for_file: deprecated_member_use

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/security/token_store.dart';
import '../../core/widgets/loacker_page.dart';
import '../authentication/presentation/bloc/auth_cubit.dart';
import 'india_locations.dart';
import 'tracker_dashboard_widgets.dart';

const _ink = Color(0xFF192134);
const _muted = Color(0xFF64748B);
const _canvas = Color(0xFFF8F7F9);
const _line = Color(0xFFE2E5EA);

Color _statusColor(String status) => switch (status) {
  'Planned' => const Color(0xFF986008),
  'Live' => const Color(0xFF167448),
  'Completed' => const Color(0xFF236099),
  _ => const Color(0xFFB32632),
};

String _dateRange(Map<String, dynamic> row) {
  final start = DateTime.parse(row['start']);
  final end = DateTime.parse(row['end']);
  final format = DateFormat('d MMM');
  return start == end
      ? format.format(start)
      : '${format.format(start)} – ${format.format(end)}';
}

class TrackerScreen extends StatefulWidget {
  const TrackerScreen({super.key});

  @override
  State<TrackerScreen> createState() => _TrackerScreenState();
}

class _TrackerScreenState extends State<TrackerScreen> {
  final search = TextEditingController();
  final scheduleHeading = GlobalKey();
  String tracker = 'visibility';
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String role = '';
  String brand = '', city = '', asm = '', status = '';
  bool travelFullYear = false;
  bool visibilityFullYear = false;
  Map<String, dynamic>? data;
  Object? error;
  int request = 0;

  bool get travel => tracker == 'travel';
  bool get allYear => travel ? travelFullYear : visibilityFullYear;
  bool get isAsm => role == 'ASM';
  bool get canSeeStoreAndVisitTabs =>
      const {
        'PROMOTER_MANAGER',
        'INVENTORY_MANAGER',
        'ASM',
        'HO',
        'BRAND_MANAGER',
        'ADMIN',
        'SUPER_ADMIN',
      }.contains(role);
  bool get canEditTravel =>
      isAsm || const {'HO', 'ADMIN', 'SUPER_ADMIN'}.contains(role);
  bool get canEditVisibility =>
      canEditTravel || role == 'BRAND_MANAGER';
  bool get canEditCurrentTracker =>
      travel ? canEditTravel : canEditVisibility;
  List<String> get statuses =>
      travel
          ? ['Planned', 'Completed', 'Cancelled']
          : ['Planned', 'Live', 'Completed', 'Not executed'];
  List<Map<String, dynamic>> get rows =>
      (data?['rows'] as List? ?? []).cast<Map<String, dynamic>>();

  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    final current = await context.read<TokenStore>().role();
    if (!mounted) return;
    setState(() {
      role = current;
    });
    await load();
  }

  Future<void> load() async {
    final id = ++request;
    setState(() {
      data = null;
      error = null;
    });
    try {
      final result = await context.read<ApiClient>().tracker(
        tracker,
        month.year,
      );
      if (mounted && id == request) setState(() => data = result);
    } catch (e) {
      if (mounted && id == request) setState(() => error = e);
    }
  }

  void changeTracker(String value) {
    if (tracker == value) return;
    FocusScope.of(context).unfocus();
    setState(() {
      tracker = value;
      brand = city = asm = status = '';
    });
    load();
  }

  void showFullYear(bool value) => setState(() {
    if (travel) {
      travelFullYear = value;
    } else {
      visibilityFullYear = value;
    }
  });

  void changeMonth(DateTime next) {
    final reload = next.year != month.year;
    setState(() {
      month = next;
      if (reload) brand = city = asm = status = '';
    });
    if (reload) load();
  }

  Future<void> pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
      helpText: 'Jump to a date',
    );
    if (picked != null && mounted) {
      changeMonth(DateTime(picked.year, picked.month));
    }
  }

  List<Map<String, dynamic>> get periodRows {
    final end = DateTime(month.year, month.month + 1, 0);
    final query = travel ? '' : search.text.trim().toLowerCase();
    return rows
        .where(
          (row) =>
              (allYear ||
                  (!DateTime.parse(row['start']).isAfter(end) &&
                      !DateTime.parse(row['end']).isBefore(month))) &&
              (brand.isEmpty || row['brand'] == brand) &&
              (city.isEmpty || row['city'] == city) &&
              (asm.isEmpty || row['asmName'] == asm) &&
              (query.isEmpty ||
                  ['store', 'brand', 'city'].any(
                    (key) => (row[key]?.toString() ?? '')
                        .toLowerCase()
                        .contains(query),
                  )),
        )
        .toList();
  }

  int get filterCount =>
      [brand, city, asm].where((value) => value.isNotEmpty).length +
      (!travel && visibilityFullYear ? 1 : 0);

  Future<void> showFilters() async {
    var nextBrand = brand, nextCity = city, nextAsm = asm;
    var nextFullYear = visibilityFullYear;
    Widget field(
      String title,
      String key,
      String value,
      ValueChanged<String> changed,
    ) {
      final values =
          rows
              .map((row) => row[key]?.toString() ?? '')
              .where((v) => v.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      return DropdownButtonFormField<String>(
        key: ValueKey('$key-$value'),
        isExpanded: true,
        initialValue: values.contains(value) ? value : '',
        decoration: InputDecoration(labelText: title),
        items: [
          DropdownMenuItem(value: '', child: Text('All $title')),
          ...values.map(
            (v) => DropdownMenuItem(
              value: v,
              child: Text(v, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        onChanged: (v) => changed(v ?? ''),
      );
    }

    final applied = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder:
          (sheetContext) => StatefulBuilder(
            builder:
                (context, update) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Filter activities',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 20),
                        if (!isAsm) ...[
                          field(
                            'ASMs',
                            'asmName',
                            nextAsm,
                            (v) => update(() => nextAsm = v),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (!travel) ...[
                          field(
                            'brands',
                            'brand',
                            nextBrand,
                            (v) => update(() => nextBrand = v),
                          ),
                          const SizedBox(height: 12),
                        ],
                        field(
                          'cities',
                          'city',
                          nextCity,
                          (v) => update(() => nextCity = v),
                        ),
                        if (!travel)
                          SwitchListTile(
                            title: const Text('Show full year'),
                            contentPadding: EdgeInsets.zero,
                            value: nextFullYear,
                            onChanged:
                                (value) => update(() => nextFullYear = value),
                          ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, true),
                          child: const Text('Apply filters'),
                        ),
                        TextButton(
                          onPressed:
                              () => update(() {
                                nextBrand = nextCity = nextAsm = '';
                                nextFullYear = false;
                              }),
                          child: const Text('Reset filters'),
                        ),
                      ],
                    ),
                  ),
                ),
          ),
    );
    if (applied == true && mounted) {
      setState(() {
        brand = nextBrand;
        city = nextCity;
        asm = nextAsm;
        if (!travel) visibilityFullYear = nextFullYear;
      });
    }
  }

  Future<void> open(Map<String, dynamic>? row) async {
    if (row == null && !canEditCurrentTracker) return;
    if (row != null && !canEditCurrentTracker) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(travel ? '${row['purpose']}' : '${row['store']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Dates: ${_dateRange(row)}'),
              Text('Status: ${row['status']}'),
              Text('ASM: ${row['asmName']}'),
              Text('City: ${row['city']}'),
              if (!travel) ...[
                Text('Brand: ${row['brand']}'),
                Text('Channel: ${row['channel'] ?? '—'}'),
                Text('Visibility: ${row['displayType']}'),
                Text('Location: ${row['location'] ?? '—'}'),
              ] else if ((row['purpose'] as String?)?.isNotEmpty == true)
                Text('Purpose: ${row['purpose']}'),
            ],
          ),
          actions: [TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          )],
        ),
      );
      return;
    }
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder:
            (_) => _ActivityDialog(
              api: context.read<ApiClient>(),
              tracker: tracker,
              role: role,
              data: data!,
              row: row,
              month: month,
            ),
      ),
    );
    if (result == true && mounted) await load();
  }

  Widget periodControl() => TrackerPanel(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Row(
      children: [
        if (travel)
          IconButton(
            tooltip: 'Previous ${allYear ? 'year' : 'month'}',
            onPressed:
                month.year == 1900 && (allYear || month.month == 1)
                    ? null
                    : () => changeMonth(
                      DateTime(
                        month.year - (allYear ? 1 : 0),
                        month.month - (allYear ? 0 : 1),
                      ),
                    ),
            icon: const Icon(Icons.chevron_left),
          ),
        Expanded(
          child: TextButton(
            onPressed: pickMonth,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 45),
            ),
            child: Row(
              mainAxisSize: travel ? MainAxisSize.min : MainAxisSize.max,
              children: [
                const Icon(
                  Icons.calendar_month_outlined,
                  size: 20,
                  color: loackerAccent,
                ),
                const SizedBox(width: 8),
                Flexible(
                  fit: travel ? FlexFit.loose : FlexFit.tight,
                  child: Text(
                    allYear
                        ? '${month.year}'
                        : DateFormat('MMMM yyyy').format(month),
                    style: const TextStyle(
                      fontSize: 15,
                      color: _ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (!travel)
                  const Icon(Icons.expand_more, size: 18, color: _ink),
              ],
            ),
          ),
        ),
        if (travel)
          IconButton(
            tooltip: 'Next ${allYear ? 'year' : 'month'}',
            onPressed:
                month.year == 9999 && (allYear || month.month == 12)
                    ? null
                    : () => changeMonth(
                      DateTime(
                        month.year + (allYear ? 1 : 0),
                        month.month + (allYear ? 0 : 1),
                      ),
                    ),
            icon: const Icon(Icons.chevron_right),
          ),
      ],
    ),
  );

  Widget filtersButton() => TextButton.icon(
    onPressed: data == null ? null : showFilters,
    icon: const Icon(Icons.tune_rounded, size: 18),
    label: Text(filterCount == 0 ? 'Filters' : 'Filters ($filterCount)'),
    style: TextButton.styleFrom(
      foregroundColor: loackerAccent,
      backgroundColor: loackerBlush,
      disabledBackgroundColor: const Color(0xFFF3EFF1),
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );

  Widget periodToggle(String label, IconData icon, bool yearly) {
    final selected = allYear == yearly;
    return Semantics(
      selected: selected,
      child: FilledButton.icon(
        onPressed: () => showFullYear(yearly),
        icon: Icon(icon, size: 17),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: selected ? loackerAccent : Colors.white,
          foregroundColor: selected ? Colors.white : _ink,
          side: BorderSide(color: selected ? loackerAccent : _line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
          minimumSize: const Size(0, 44),
        ),
      ),
    );
  }

  Widget travelControls() => LayoutBuilder(
    builder: (context, constraints) {
      final stackFilter =
          constraints.maxWidth < 325 ||
          MediaQuery.textScalerOf(context).scale(14) > 17;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          periodControl(),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: periodToggle(
                  'Month',
                  Icons.calendar_month_outlined,
                  false,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: periodToggle(
                  'Full year',
                  Icons.calendar_view_month,
                  true,
                ),
              ),
              if (!stackFilter) ...[const SizedBox(width: 8), filtersButton()],
            ],
          ),
          if (stackFilter) ...[const SizedBox(height: 4), filtersButton()],
        ],
      );
    },
  );

  Widget visibilityControls() => Column(
    children: [
      Row(
        children: [
          Expanded(child: periodControl()),
          const SizedBox(width: 8),
          filtersButton(),
        ],
      ),
      const SizedBox(height: 8),
      TextField(
        controller: search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search by store, brand or city',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon:
              search.text.isEmpty
                  ? null
                  : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(search.clear),
                    icon: const Icon(Icons.close_rounded),
                  ),
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _line),
          ),
        ),
      ),
    ],
  );

  Widget statusTiles(List<Map<String, dynamic>> period) {
    final displayed = travel ? statuses : statuses.take(3).toList();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final state in displayed) ...[
          if (state != displayed.first) const SizedBox(width: 7),
          Expanded(
            child: TrackerStatusTile(
              label: state,
              count: period.where((row) => row['status'] == state).length,
              icon: switch (state) {
                'Planned' => Icons.event_outlined,
                'Live' => Icons.play_circle_outline_rounded,
                'Completed' => Icons.check_circle_outline_rounded,
                _ => Icons.cancel_outlined,
              },
              color:
                  travel && state == 'Completed'
                      ? _statusColor('Live')
                      : _statusColor(state),
              selected: status == state,
              onTap:
                  () => setState(() => status = status == state ? '' : state),
            ),
          ),
        ],
      ],
    );
  }

  Widget activityCard(Map<String, dynamic> row) {
    final state = row['status'].toString();
    final color = _statusColor(state);
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => open(row),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      state,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _dateRange(row),
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F2F5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      travel ? Icons.route_outlined : Icons.storefront_outlined,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${travel ? row['city'] : row['store']}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          travel
                              ? '${row['purpose']}'
                              : '${row['brand']} · ${row['displayType']}',
                          style: const TextStyle(color: _muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: _muted),
                ],
              ),
              if (!travel) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: _line),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    _detail(Icons.location_on_outlined, '${row['city']}'),
                    if (!isAsm)
                      _detail(Icons.person_outline, '${row['asmName']}'),
                    _detail(
                      row['hasPhoto'] == true
                          ? Icons.check_circle_outline
                          : Icons.photo_camera_outlined,
                      row['hasPhoto'] == true ? 'Photo added' : 'No photo',
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: _muted),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 12, color: _muted)),
    ],
  );

  Widget addVisibilityButton({bool outlined = false}) {
    const icon = Icon(Icons.add_rounded, size: 19);
    const label = Text('Add Visibility');
    final add = data == null ? null : () => open(null);
    if (outlined) {
      return OutlinedButton.icon(
        onPressed: add,
        icon: icon,
        label: label,
        style: OutlinedButton.styleFrom(
          foregroundColor: loackerAccent,
          side: const BorderSide(color: loackerAccent),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        ),
      );
    }
    return FilledButton.icon(
      onPressed: add,
      icon: icon,
      label: label,
      style: FilledButton.styleFrom(
        backgroundColor: loackerAccent,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      ),
    );
  }

  Widget travelSummary(List<Map<String, dynamic>> period) {
    final periodName =
        allYear ? '${month.year}' : DateFormat.MMMM().format(month);
    final trips = period.length == 1 ? 'trip' : 'trips';
    return TrackerPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            spacing: 8,
            children: [
              Text(
                '${period.length} $trips in $periodName',
                style: const TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              TextButton(
                onPressed: () {
                  final target = scheduleHeading.currentContext;
                  if (target != null) {
                    Scrollable.ensureVisible(
                      target,
                      duration: const Duration(milliseconds: 250),
                      alignment: .14,
                    );
                  }
                },
                style: TextButton.styleFrom(
                  foregroundColor: loackerAccent,
                  backgroundColor: const Color(0xFFFFEEF0),
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  minimumSize: const Size(0, 34),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('View Details'),
                    Icon(Icons.chevron_right, size: 16),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          statusTiles(period),
        ],
      ),
    );
  }

  Widget resultHeading(int count) => OverflowBar(
    key: travel ? scheduleHeading : null,
    alignment: MainAxisAlignment.spaceBetween,
    overflowAlignment: OverflowBarAlignment.start,
    spacing: 8,
    children: [
      Text(
        travel ? 'Schedule' : 'Visibility ($count)',
        style: const TextStyle(
          color: _ink,
          fontSize: 19,
          fontWeight: FontWeight.w800,
        ),
      ),
      if (travel && status.isNotEmpty)
        TextButton(
          onPressed: () => setState(() => status = ''),
          child: const Text('Show all'),
        ),
      if (!travel && canEditVisibility) addVisibilityButton(),
    ],
  );

  Widget emptyResults() {
    final filtered = status.isNotEmpty || filterCount > 0;
    final hasSearch = !travel && search.text.trim().isNotEmpty;
    final message =
        hasSearch
            ? 'No displays match your search. Try another store, brand or city.'
            : filtered
            ? 'Try changing the filters.'
            : travel
            ? 'Add a trip to start your schedule.'
            : 'There are no store displays for the selected period.';
    return TrackerEmptyCard(
      travel: travel,
      message: message,
      action: !travel && canEditVisibility
          ? addVisibilityButton(outlined: true)
          : null,
      secondaryAction:
          !allYear && rows.isNotEmpty && !hasSearch
              ? TextButton(
                onPressed: () => showFullYear(true),
                child: Text('View all ${rows.length} this year'),
              )
              : null,
    );
  }

  Widget trackerNavigation() => TrackerPanel(
    padding: EdgeInsets.zero,
    child: NavigationBar(
      height: 62,
      backgroundColor: Colors.transparent,
      indicatorColor: loackerBlush,
      selectedIndex: travel ? 1 : 0,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      onDestinationSelected:
          (index) => changeTracker(index == 0 ? 'visibility' : 'travel'),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.storefront_outlined, color: _muted),
          selectedIcon: Icon(Icons.storefront_rounded, color: loackerAccent),
          label: 'Store',
        ),
        NavigationDestination(
          icon: Icon(Icons.route_outlined, color: _muted),
          selectedIcon: Icon(Icons.route_rounded, color: loackerAccent),
          label: 'Visit',
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final period = periodRows;
    final visible =
        period
            .where((row) => status.isEmpty || row['status'] == status)
            .toList();
    final notExecuted =
        travel
            ? 0
            : period.where((row) => row['status'] == 'Not executed').length;
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        backgroundColor: loackerAccent,
        foregroundColor: Colors.white,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        scrolledUnderElevation: 0,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFE4001D), Color(0xFFBD0014)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Text(
          switch (role) {
            'ASM' => 'Area Sales Manager',
            'HO' => 'HO',
            'BRAND_MANAGER' => 'Brand Manager',
            _ => 'Employee',
          },
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: role.isEmpty ? null : load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Log out',
            onPressed: () => context.read<AuthCubit>().logout(),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body:
          role.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : ColoredBox(
                color: const Color(0xFFC50015),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(21),
                  ),
                  child: ColoredBox(
                    color: _canvas,
                    child: RefreshIndicator(
                      onRefresh: load,
                      child: CustomScrollView(
                        key: PageStorageKey(tracker),
                        physics: const AlwaysScrollableScrollPhysics(),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: [
                          SliverToBoxAdapter(
                            child: TrackerHero(travel: travel),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                            sliver: SliverList.list(
                              children: [
                                if (!travel && data != null) ...[
                                  statusTiles(period),
                                  if (notExecuted > 0 ||
                                      status == 'Not executed')
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: FilterChip(
                                        label: Text(
                                          'Not executed ($notExecuted)',
                                        ),
                                        selected: status == 'Not executed',
                                        onSelected:
                                            (selected) => setState(
                                              () =>
                                                  status =
                                                      selected
                                                          ? 'Not executed'
                                                          : '',
                                            ),
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                ],
                                if (travel)
                                  travelControls()
                                else
                                  visibilityControls(),
                                const SizedBox(height: 10),
                                if (error != null)
                                  TrackerPanel(
                                    child: Column(
                                      children: [
                                        const Icon(
                                          Icons.cloud_off_outlined,
                                          size: 33,
                                          color: _muted,
                                        ),
                                        const SizedBox(height: 8),
                                        const Text(
                                          'Could not load activities.',
                                        ),
                                        TextButton(
                                          onPressed: load,
                                          child: const Text('Try again'),
                                        ),
                                      ],
                                    ),
                                  )
                                else if (data == null)
                                  const Padding(
                                    padding: EdgeInsets.all(22),
                                    child: Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  )
                                else ...[
                                  if (travel) ...[
                                    travelSummary(period),
                                    const SizedBox(height: 12),
                                  ],
                                  resultHeading(visible.length),
                                  const SizedBox(height: 6),
                                  if (visible.isEmpty)
                                    emptyResults()
                                  else
                                    for (final row in visible)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 6,
                                        ),
                                        child: activityCard(row),
                                      ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      bottomNavigationBar:
          role.isEmpty || !canSeeStoreAndVisitTabs
              ? null
              : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (travel && canEditTravel && data != null) ...[
                        FilledButton.icon(
                          onPressed: () => open(null),
                          icon: const Icon(Icons.add_rounded, size: 21),
                          label: const Text('Plan a Trip'),
                          style: FilledButton.styleFrom(
                            backgroundColor: loackerAccent,
                            minimumSize: const Size(0, 45),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                      ],
                      trackerNavigation(),
                    ],
                  ),
                ),
              ),
    );
  }
}

class _ActivityDialog extends StatefulWidget {
  const _ActivityDialog({
    required this.api,
    required this.tracker,
    required this.role,
    required this.data,
    required this.row,
    required this.month,
  });
  final ApiClient api;
  final String tracker, role;
  final Map<String, dynamic> data;
  final Map<String, dynamic>? row;
  final DateTime month;

  @override
  State<_ActivityDialog> createState() => _ActivityDialogState();
}

class _ActivityDialogState extends State<_ActivityDialog> {
  final form = GlobalKey<FormState>();
  late final Map<String, dynamic> draft;
  Uint8List? photo;
  bool saving = false;
  String? error;
  Future<Uint8List>? existingPhoto;
  late Map<String, dynamic> masters;

  bool get travel => widget.tracker == 'travel';
  bool get canEnterName =>
      const {'HO', 'ADMIN', 'SUPER_ADMIN'}.contains(widget.role);
  int get displayMonths {
    final from = DateTime.parse(draft['start']);
    final to = DateTime.parse(draft['end']);
    return (to.year - from.year) * 12 + to.month - from.month + 1;
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final selected =
        widget.month.year == now.year && widget.month.month == now.month
            ? now
            : widget.month;
    final today = DateFormat('yyyy-MM-dd').format(selected);
    final people = widget.data['people'] as List? ?? [];
    masters = Map<String, dynamic>.from(widget.data['masters'] as Map? ?? {});
    draft = {
      'start':
          travel
              ? today
              : DateFormat(
                'yyyy-MM-dd',
              ).format(DateTime(selected.year, selected.month)),
      'end':
          travel
              ? today
              : DateFormat(
                'yyyy-MM-dd',
              ).format(DateTime(selected.year, selected.month + 1, 0)),
      'status': 'Planned',
      if (people.length == 1) 'asmId': people.first['id'],
      if (people.length == 1) 'asmName': people.first['name'],
      ...?widget.row,
    };
    if (canEnterName && draft['asmId'] == null && draft['asmName'] != null)
      draft['asmId'] = '';
    if (widget.row?['hasPhoto'] == true) {
      existingPhoto = widget.api.trackerPhoto(
        widget.tracker,
        widget.row!['serial'] as int,
      );
    }
  }

  Widget field(String key, String title, {int? maxLength}) => TextFormField(
    initialValue: draft[key]?.toString() ?? '',
    maxLength: maxLength,
    decoration: InputDecoration(labelText: title),
    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
    onChanged: (v) => draft[key] = v.trim(),
  );

  Widget suggestedField(
    String key,
    String title,
    Iterable<String> suggestions,
    int maxLength,
  ) => Autocomplete<String>(
    initialValue: TextEditingValue(text: draft[key]?.toString() ?? ''),
    optionsBuilder:
        (value) => suggestions
            .toSet()
            .where(
              (option) =>
                  option.toLowerCase().contains(value.text.toLowerCase()),
            )
            .take(80),
    onSelected: (value) => draft[key] = value,
    fieldViewBuilder:
        (context, controller, focusNode, submit) => TextFormField(
          controller: controller,
          focusNode: focusNode,
          maxLength: maxLength,
          decoration: InputDecoration(labelText: title),
          validator:
              (value) =>
                  value == null || value.trim().isEmpty ? 'Required' : null,
          onChanged: (value) => draft[key] = value.trim(),
          onFieldSubmitted: (_) => submit(),
        ),
  );

  Widget choice(
    String key,
    String title,
    List<DropdownMenuItem<String>> items, {
    ValueChanged<String?>? changed,
  }) => DropdownButtonFormField<String>(
    key: ValueKey('$key-${draft[key]}'),
    isExpanded: true,
    initialValue:
        items.any((item) => item.value == draft[key]) ? draft[key] : null,
    decoration: InputDecoration(labelText: title),
    items: items,
    validator: (v) => v == null ? 'Required' : null,
    onChanged:
        (v) => setState(() {
          draft[key] = v;
          changed?.call(v);
        }),
  );

  Future<void> addBrand() async {
    var input = '';
    final name = await showDialog<String>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Add brand'),
            content: TextField(
              onChanged: (value) => input = value,
              autofocus: true,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Brand name'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, input.trim()),
                child: const Text('Add'),
              ),
            ],
          ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final existing =
          (masters['brands'] as List? ?? [])
              .where(
                (brand) => brand.toString().toLowerCase() == name.toLowerCase(),
              )
              .firstOrNull;
      final updated =
          existing == null ? await widget.api.addTrackerBrand(name) : masters;
      if (mounted)
        setState(() {
          masters = updated;
          draft['brand'] = existing ?? name;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Could not add the brand. Refresh and try again.',
        );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  List<DropdownMenuItem<String>> options(Iterable<dynamic> values) =>
      values
          .map(
            (v) => DropdownMenuItem(
              value: v.toString(),
              child: Text(v.toString()),
            ),
          )
          .toList();

  Future<void> date(String key) async {
    final result = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(draft[key]),
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
    );
    if (result != null && mounted) {
      setState(() {
        if (!travel) {
          setDisplayPeriod(result, displayMonths);
          return;
        }
        draft[key] = DateFormat('yyyy-MM-dd').format(result);
        if (key == 'start' && draft['end'].compareTo(draft['start']) < 0) {
          draft['end'] = draft['start'];
        }
      });
    }
  }

  void setDisplayPeriod(DateTime start, int months) {
    final first = DateTime(start.year, start.month);
    final end = DateTime(first.year, first.month + months, 0);
    final format = DateFormat('yyyy-MM-dd');
    draft['start'] = format.format(first);
    draft['end'] = format.format(
      end.year > 9999 ? DateTime(9999, 12, 31) : end,
    );
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    if ((draft['city']?.toString().trim() ?? '').isEmpty) {
      setState(() => error = 'Choose a city.');
      return;
    }
    if (draft['end'].compareTo(draft['start']) < 0) {
      setState(() => error = 'End date must be on or after start date.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.api.saveTracker(widget.tracker, {
        ...draft,
        'createOutlet': !travel,
      }, photo);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error =
              'Could not save activity. Check the details and refresh if it was edited elsewhere.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.data['people'] as List? ?? [];
    final stores = (masters['stores'] as List? ?? []);
    final locationRows = travel ? (widget.data['rows'] as List? ?? []) : stores;
    final existingCities =
        locationRows
            .map((row) => row['city']?.toString() ?? '')
            .where((city) => city.isNotEmpty)
            .toSet()
            .toList();
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        title: Text(
          widget.row == null
              ? (travel ? 'Plan a trip' : 'Add display')
              : (travel ? 'Edit trip' : 'Edit display'),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 24),
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                travel ? 'Trip details' : 'Display details',
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                travel
                    ? 'Where are you going and what is the purpose?'
                    : 'Record the brand, store and type of display.',
                style: const TextStyle(color: _muted),
              ),
              const SizedBox(height: 20),
              if (!travel) ...[
                suggestedField(
                  'store',
                  'Outlet name',
                  stores.map((store) => store['name'].toString()),
                  160,
                ),
                const SizedBox(height: 10),
              ],
              if (widget.role != 'ASM')
                choice(
                  'asmId',
                  'Name',
                  [
                    ...people.map(
                      (p) => DropdownMenuItem<String>(
                        value: p['id'],
                        child: Text(p['name']),
                      ),
                    ),
                    if (canEnterName)
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Enter name'),
                      ),
                  ],
                  changed:
                      (v) =>
                          draft['asmName'] =
                              v == ''
                                  ? ''
                                  : people.firstWhere(
                                    (p) => p['id'] == v,
                                  )['name'],
                ),
              if (canEnterName && draft['asmId'] == '')
                field('asmName', 'Name', maxLength: 160),
              if (widget.role == 'ASM')
                Text(
                  'Assigned to ${draft['asmName'] ?? 'you'}',
                  style: const TextStyle(
                    color: _muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: 12),
              IndiaLocationFields(
                value: draft['city']?.toString() ?? '',
                existing: existingCities,
                onChanged: (value) => draft['city'] = value,
              ),
              const SizedBox(height: 10),
              if (travel) ...[
                field('purpose', 'Purpose of visit', maxLength: 500),
              ] else ...[
                choice(
                  'brand',
                  'Brand',
                  options(masters['brands'] as List? ?? []),
                ),
                if (canEnterName)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: saving ? null : addBrand,
                      icon: const Icon(Icons.add),
                      label: const Text('Add brand'),
                    ),
                  ),
                const SizedBox(height: 10),
                suggestedField('displayType', 'Visibility type', [
                  'Gondola',
                  'Window',
                  'One-way',
                  'FSU',
                ], 80),
              ],
              const SizedBox(height: 24),
              const Text(
                'Schedule & status',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (travel) ...[
                ListTile(
                  title: Text(
                    'Start · ${DateFormat('d MMM yyyy').format(DateTime.parse(draft['start']))}',
                  ),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () => date('start'),
                ),
                ListTile(
                  title: Text(
                    'End · ${DateFormat('d MMM yyyy').format(DateTime.parse(draft['end']))}',
                  ),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () => date('end'),
                ),
              ] else ...[
                ListTile(
                  title: Text(
                    'Start month · ${DateFormat('MMMM yyyy').format(DateTime.parse(draft['start']))}',
                  ),
                  trailing: const Icon(Icons.calendar_month),
                  onTap: () => date('start'),
                ),
                DropdownButtonFormField<int>(
                  key: ValueKey(displayMonths),
                  initialValue: displayMonths,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Duration'),
                  items:
                      ({
                              ...List.generate(36, (index) => index + 1),
                              displayMonths,
                            }.toList()
                            ..sort())
                          .map(
                            (months) => DropdownMenuItem(
                              value: months,
                              child: Text(
                                '$months ${months == 1 ? 'month' : 'months'}',
                              ),
                            ),
                          )
                          .toList(),
                  onChanged: (months) {
                    if (months != null)
                      setState(
                        () => setDisplayPeriod(
                          DateTime.parse(draft['start']),
                          months,
                        ),
                      );
                  },
                ),
                Text(
                  'Period · ${_dateRange(draft)}',
                  style: const TextStyle(color: _muted),
                ),
              ],
              choice(
                'status',
                'Status',
                options(
                  travel
                      ? ['Planned', 'Completed', 'Cancelled']
                      : ['Planned', 'Live', 'Completed', 'Not executed'],
                ),
              ),
              if (!travel) ...[
                const SizedBox(height: 24),
                const Text(
                  'Display evidence',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Attach a photo of the display for verification.',
                  style: TextStyle(color: _muted),
                ),
                const SizedBox(height: 12),
                if (photo != null)
                  Image.memory(photo!, height: 150, fit: BoxFit.contain)
                else if (existingPhoto != null && draft['removePhoto'] != true)
                  FutureBuilder<Uint8List>(
                    future: existingPhoto,
                    builder:
                        (context, snapshot) =>
                            snapshot.hasData
                                ? Image.memory(snapshot.data!, height: 150)
                                : const Text('Display photo'),
                  ),
                if (photo != null ||
                    (existingPhoto != null && draft['removePhoto'] != true))
                  Text(
                    draft['store']?.toString() ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                TextButton.icon(
                  onPressed:
                      saving
                          ? null
                          : () async {
                            final image = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 1600,
                              imageQuality: 85,
                            );
                            if (image == null) return;
                            final bytes = await image.readAsBytes();
                            if (mounted)
                              setState(() {
                                photo = bytes;
                                draft['removePhoto'] = false;
                              });
                          },
                  icon: const Icon(Icons.photo),
                  label: const Text('Choose display photo'),
                ),
                if (existingPhoto != null && photo == null)
                  CheckboxListTile(
                    value: draft['removePhoto'] == true,
                    title: const Text('Remove saved photo'),
                    onChanged:
                        saving
                            ? null
                            : (value) => setState(
                              () => draft['removePhoto'] = value == true,
                            ),
                  ),
              ],
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
          child: FilledButton.icon(
            onPressed: saving ? null : save,
            icon: const Icon(Icons.check),
            label: Text(
              saving ? 'Saving…' : (travel ? 'Save trip' : 'Save display'),
            ),
          ),
        ),
      ),
    );
  }
}
