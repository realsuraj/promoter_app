class CsvCodec {
  static String encode(List<List<Object?>> rows) =>
      rows.map((row) => row.map(_encodeField).join(',')).join('\r\n');

  static String _encodeField(Object? value) {
    final text = value?.toString() ?? '';
    return '"${text.replaceAll('"', '""')}"';
  }

  static List<List<String>> decode(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    final text = input.startsWith('\uFEFF') ? input.substring(1) : input;
    for (var index = 0; index < text.length; index++) {
      final char = text[index];
      if (quoted) {
        if (char == '"') {
          if (index + 1 < text.length && text[index + 1] == '"') {
            field.write('"');
            index++;
          } else {
            quoted = false;
            closedQuote = true;
          }
        } else {
          field.write(char);
        }
      } else if (closedQuote && char != ',' && char != '\r' && char != '\n') {
        throw const FormatException('Invalid CSV quoting.');
      } else if (char == '"') {
        if (field.isNotEmpty || closedQuote) {
          throw const FormatException('Invalid CSV quoting.');
        }
        quoted = true;
      } else if (char == ',') {
        row.add(field.toString());
        field.clear();
        closedQuote = false;
      } else if (char == '\r' || char == '\n') {
        if (char == '\r' &&
            index + 1 < text.length &&
            text[index + 1] == '\n') {
          index++;
        }
        row.add(field.toString());
        field.clear();
        rows.add(row);
        row = <String>[];
        closedQuote = false;
      } else {
        field.write(char);
      }
    }
    if (quoted) throw const FormatException('Unclosed quoted field in CSV.');
    if (field.isNotEmpty || row.isNotEmpty || closedQuote) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }
}
