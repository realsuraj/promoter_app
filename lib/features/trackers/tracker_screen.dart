// ignore_for_file: deprecated_member_use

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../core/network/api_client.dart';
import '../../core/security/token_store.dart';
import '../authentication/presentation/bloc/auth_cubit.dart';
import 'india_locations.dart';

const _ink = Color(0xFF192134);
const _muted = Color(0xFF64748B);
const _canvas = Color(0xFFF5F6F8);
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
  String tracker = 'visibility';
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String role = '';
  String brand = '', city = '', asm = '', status = '';
  bool allYear = false;
  Map<String, dynamic>? data;
  Object? error;
  int request = 0;

  bool get travel => tracker == 'travel';
  bool get isAsm => role == 'ASM';
  bool get canUseTravel =>
      isAsm || const {'HO', 'ADMIN', 'SUPER_ADMIN'}.contains(role);
  String get activity => travel ? 'trip' : 'display';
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

  Future<void> initialize() async {
    final current = await context.read<TokenStore>().role();
    if (!mounted) return;
    setState(() {
      role = current;
      if (canUseTravel) tracker = 'travel';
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
    setState(() {
      tracker = value;
      brand = city = asm = status = '';
    });
    load();
  }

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
    return rows
        .where(
          (row) =>
              (allYear ||
                  (!DateTime.parse(row['start']).isAfter(end) &&
                      !DateTime.parse(row['end']).isBefore(month))) &&
              (brand.isEmpty || row['brand'] == brand) &&
              (city.isEmpty || row['city'] == city) &&
              (asm.isEmpty || row['asmName'] == asm),
        )
        .toList();
  }

  int get filterCount =>
      [brand, city, asm].where((value) => value.isNotEmpty).length;

  Future<void> showFilters() async {
    var nextBrand = brand, nextCity = city, nextAsm = asm;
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
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, true),
                          child: const Text('Apply filters'),
                        ),
                        TextButton(
                          onPressed:
                              () => update(() {
                                nextBrand = nextCity = nextAsm = '';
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
      });
    }
  }

  Future<void> open(Map<String, dynamic>? row) async {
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

  Widget periodControl() => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _line),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Row(
      children: [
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
          child: TextButton.icon(
            onPressed: pickMonth,
            icon: const Icon(Icons.calendar_month_outlined, size: 19),
            label: Text(
              allYear ? '${month.year}' : DateFormat('MMMM yyyy').format(month),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 17,
                color: _ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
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

  Widget metric(String label, int count, Color color, String value) {
    final selected = status == value;
    return Expanded(
      child: Material(
        color: selected ? color.withValues(alpha: .09) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? color : _line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => status = selected ? '' : value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ),
      ),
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

  @override
  Widget build(BuildContext context) {
    final period = periodRows;
    final visible =
        period
            .where((row) => status.isEmpty || row['status'] == status)
            .toList();
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        title: Text(
          isAsm
              ? 'Area Sales Manager'
              : role == 'HO'
              ? 'HO'
              : role == 'BRAND_MANAGER'
              ? 'Brand Manager'
              : 'Employee',
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: role.isEmpty ? null : load,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Log out',
            onPressed: () => context.read<AuthCubit>().logout(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body:
          role.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                onRefresh: load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  children: [
                    Text(
                      travel ? 'Travel plan' : 'Store visibility',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    periodControl(),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ChoiceChip(
                          label: const Text('Month'),
                          selected: !allYear,
                          onSelected: (_) => setState(() => allYear = false),
                        ),
                        ChoiceChip(
                          label: const Text('Full year'),
                          selected: allYear,
                          onSelected: (_) => setState(() => allYear = true),
                        ),
                        if (data != null)
                          TextButton.icon(
                            onPressed: showFilters,
                            icon: const Icon(Icons.tune, size: 18),
                            label: Text(
                              filterCount == 0
                                  ? 'Filters'
                                  : 'Filters ($filterCount)',
                            ),
                          ),
                      ],
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 32),
                      const Icon(
                        Icons.cloud_off_outlined,
                        size: 42,
                        color: _muted,
                      ),
                      const SizedBox(height: 8),
                      const Center(child: Text('Could not load activities.')),
                      TextButton(
                        onPressed: load,
                        child: const Text('Try again'),
                      ),
                    ] else if (data == null) ...[
                      const SizedBox(height: 48),
                      const Center(child: CircularProgressIndicator()),
                    ] else ...[
                      const SizedBox(height: 12),
                      Text(
                        '${period.length} ${travel ? 'trips' : 'displays'} in ${allYear ? month.year : DateFormat.MMMM().format(month)}',
                        style: const TextStyle(
                          color: _muted,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final state in statuses) ...[
                            if (state != statuses.first)
                              const SizedBox(width: 7),
                            metric(
                              state,
                              period
                                  .where((row) => row['status'] == state)
                                  .length,
                              _statusColor(state),
                              state,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Schedule',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: _ink,
                              ),
                            ),
                          ),
                          if (status.isNotEmpty)
                            TextButton(
                              onPressed: () => setState(() => status = ''),
                              child: const Text('Show all'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (visible.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: _line),
                          ),
                          child: Column(
                            children: [
                              Text(
                                'No ${travel ? 'trips' : 'displays'} found',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                status.isNotEmpty || filterCount > 0
                                    ? 'Try changing the filters.'
                                    : 'Add a $activity to start your schedule.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 13,
                                ),
                              ),
                              if (!allYear && rows.isNotEmpty)
                                TextButton(
                                  onPressed:
                                      () => setState(() => allYear = true),
                                  child: Text(
                                    'View all ${rows.length} this year',
                                  ),
                                ),
                            ],
                          ),
                        )
                      else
                        for (final row in visible)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: activityCard(row),
                          ),
                    ],
                  ],
                ),
              ),
      bottomNavigationBar:
          role.isEmpty
              ? null
              : Material(
                color: Colors.white,
                elevation: 5,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (data != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: () => open(null),
                              icon: const Icon(Icons.add),
                              label: Text(
                                travel ? 'Plan a trip' : 'Add display',
                              ),
                            ),
                          ),
                        ),
                      if (canUseTravel)
                        NavigationBar(
                          height: 66,
                          selectedIndex: travel ? 0 : 1,
                          onDestinationSelected:
                              (index) => changeTracker(
                                index == 0 ? 'travel' : 'visibility',
                              ),
                          destinations: const [
                            NavigationDestination(
                              icon: Icon(Icons.route_outlined),
                              selectedIcon: Icon(Icons.route),
                              label: 'Travel',
                            ),
                            NavigationDestination(
                              icon: Icon(Icons.storefront_outlined),
                              selectedIcon: Icon(Icons.storefront),
                              label: 'Visibility',
                            ),
                          ],
                        ),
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
