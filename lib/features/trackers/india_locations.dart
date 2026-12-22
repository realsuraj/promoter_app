import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// Same data version and CDN paths as the Super Admin location selector.
class IndiaLocations {
  static final _client = Dio(
    BaseOptions(
      baseUrl:
          'https://cdn.jsdelivr.net/npm/@countrystatecity/countries-browser@3.0.2/dist/data/',
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  static final _fallback = rootBundle
      .loadString('assets/india_locations/india.json')
      .then((value) => jsonDecode(value) as Map<String, dynamic>);
  static Future<List<Map<String, dynamic>>>? _states;
  static List<Map<String, dynamic>>? _stateValues;
  static final _cities = <String, Future<List<String>>>{};

  static Future<List<Map<String, dynamic>>> states() =>
      _stateValues != null
          ? Future.value(_stateValues!)
          : (_states ??= _loadStates());

  static Future<List<Map<String, dynamic>>> _loadStates() async {
    List<dynamic> values;
    try {
      values = (await _client.get<List<dynamic>>('states/IN.json')).data ?? [];
    } catch (_) {
      values = [];
    }
    if (values.isEmpty) values = (await _fallback)['states'] as List;
    _stateValues =
        values.cast<Map<String, dynamic>>()..sort(
          (a, b) => (a['name'] as String).compareTo(b['name'] as String),
        );
    return _stateValues!;
  }

  static Future<List<String>> cities(
    String code,
  ) => _cities.putIfAbsent(code, () async {
    List<String> names;
    try {
      final values =
          (await _client.get<List<dynamic>>('cities/IN-$code.json')).data ?? [];
      names = values.map((value) => value['name'] as String).toList();
    } catch (_) {
      names = [];
    }
    if (names.isEmpty)
      names = ((await _fallback)['cities'][code] as List? ?? []).cast<String>();
    return names.toSet().toList()..sort();
  });
}

class IndiaLocationFields extends StatefulWidget {
  const IndiaLocationFields({
    super.key,
    required this.value,
    required this.existing,
    required this.onChanged,
  });
  final String value;
  final List<String> existing;
  final ValueChanged<String> onChanged;

  @override
  State<IndiaLocationFields> createState() => _IndiaLocationFieldsState();
}

class _IndiaLocationFieldsState extends State<IndiaLocationFields> {
  List<Map<String, dynamic>>? states;
  List<String> cities = [];
  String? stateCode;
  String city = '';
  late final String originalCity;
  bool loadingCities = false;
  int version = 0;

  @override
  void initState() {
    super.initState();
    city = widget.value;
    originalCity = city;
    loadStates();
  }

  Future<void> loadStates() async {
    final values = await IndiaLocations.states();
    if (!mounted) return;
    final selected =
        values
            .where((state) => city.endsWith(', ${state['name']}'))
            .firstOrNull;
    setState(() {
      states = values;
      stateCode = selected?['iso2'] as String?;
      if (selected != null)
        city = city.substring(
          0,
          city.length - (selected['name'] as String).length - 2,
        );
    });
    if (stateCode != null) await loadCities(stateCode!);
  }

  Future<void> loadCities(String code) async {
    final request = ++version;
    setState(() {
      cities = [];
      loadingCities = true;
    });
    final values = await IndiaLocations.cities(code);
    if (!mounted || request != version) return;
    setState(() {
      cities = values;
      loadingCities = false;
    });
  }

  String? get stateName =>
      states?.where((item) => item['iso2'] == stateCode).firstOrNull?['name']
          as String?;

  void selectCity(String value) {
    city = value.trim();
    widget.onChanged(
      city.isEmpty || stateName == null ? city : '$city, $stateName',
    );
  }

  @override
  Widget build(BuildContext context) {
    if (states == null) return const LinearProgressIndicator();
    final candidates =
        {
            ...cities,
            ...widget.existing
                .where(
                  (value) =>
                      stateName == null || value.endsWith(', $stateName'),
                )
                .map(
                  (value) =>
                      stateName == null
                          ? value
                          : value.substring(
                            0,
                            value.length - stateName!.length - 2,
                          ),
                ),
            if (city.isNotEmpty) city,
          }.toList()
          ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(stateCode),
          initialValue: stateCode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'State / UT'),
          items:
              states!
                  .map(
                    (state) => DropdownMenuItem(
                      value: state['iso2'] as String,
                      child: Text(state['name'] as String),
                    ),
                  )
                  .toList(),
          validator: (value) => value == null &&
                  !(originalCity.isNotEmpty && city == originalCity &&
                      !originalCity.contains(', '))
              ? 'Required'
              : null,
          onChanged: (code) {
            if (code == null || code == stateCode) return;
            setState(() {
              stateCode = code;
              city = '';
            });
            widget.onChanged('');
            loadCities(code);
          },
        ),
        const SizedBox(height: 10),
        Autocomplete<String>(
          key: ValueKey('city-$stateCode'),
          initialValue: TextEditingValue(text: city),
          optionsBuilder:
              (value) => candidates
                  .where(
                    (name) =>
                        name.toLowerCase().contains(value.text.toLowerCase()),
                  )
                  .take(80),
          onSelected: selectCity,
          fieldViewBuilder:
              (context, controller, focusNode, onSubmitted) => TextFormField(
                controller: controller,
                focusNode: focusNode,
                decoration: InputDecoration(
                  labelText: 'City',
                  hintText: loadingCities ? 'Loading cities…' : 'Search city',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return 'Required';
                  final fullCity = stateName == null ? text : '$text, $stateName';
                  if (fullCity == originalCity || widget.existing.contains(fullCity)) return null;
                  return stateName != null && cities.contains(text)
                      ? null
                      : 'Select a city from the list';
                },
                onChanged: selectCity,
                onFieldSubmitted: (_) => onSubmitted(),
              ),
        ),
      ],
    );
  }
}
