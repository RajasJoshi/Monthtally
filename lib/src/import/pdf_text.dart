import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A small, read-only PDF text reader: enough to read the text of a one or
/// two page invoice (such as a Zoho invoice or one Monthtally made), with
/// where each piece of text sits on the page. It needs no other program, so
/// it works the same on Linux, macOS and Windows.
///
/// It understands plain and Flate-compressed objects and content streams,
/// object streams, Type0 (Identity-H) and simple fonts, ToUnicode maps, and
/// the text operators (BT/ET, Tf, Tm, Td, TD, T*, TL, Tj, TJ, ' and ").
/// Anything else is skipped. It doesn't measure text widths, so a piece of
/// text is placed where it starts.

/// One piece of text and where it starts, in points from the page's top
/// left (y grows down the page).
class PdfTextRun {
  PdfTextRun(this.page, this.x, this.y, this.text, this.size);
  final int page;
  final double x;
  final double y;
  final String text;
  final double size;

  @override
  String toString() => 'p$page (${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)}) "$text"';
}

/// A line of text: runs at about the same height, left to right.
class PdfTextLine {
  PdfTextLine(this.page, this.y, this.runs);
  final int page;
  final double y;
  final List<PdfTextRun> runs;

  String get text => runs.map((r) => r.text.trim()).where((t) => t.isNotEmpty).join('  ');

  @override
  String toString() => text;
}

class PdfReadException implements Exception {
  PdfReadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads every piece of text in [bytes].
List<PdfTextRun> readPdfText(Uint8List bytes) => _PdfReader(bytes).runs();

/// Groups runs into lines, top to bottom, each line left to right.
List<PdfTextLine> pdfLines(List<PdfTextRun> runs, {double tolerance = 2.5}) {
  final sorted = runs.where((r) => r.text.trim().isNotEmpty).toList()
    ..sort((a, b) {
      final c = a.page.compareTo(b.page);
      if (c != 0) return c;
      final d = a.y.compareTo(b.y);
      return d != 0 ? d : a.x.compareTo(b.x);
    });
  final lines = <PdfTextLine>[];
  for (final r in sorted) {
    final last = lines.isEmpty ? null : lines.last;
    if (last != null && last.page == r.page && (r.y - last.y).abs() <= tolerance) {
      last.runs.add(r);
    } else {
      lines.add(PdfTextLine(r.page, r.y, [r]));
    }
  }
  for (final l in lines) {
    l.runs.sort((a, b) => a.x.compareTo(b.x));
  }
  return lines;
}

// ---------------------------------------------------------------------------

class _Ref {
  const _Ref(this.num);
  final int num;
}

class _Name {
  const _Name(this.name);
  final String name;
  @override
  bool operator ==(Object other) => other is _Name && other.name == name;
  @override
  int get hashCode => name.hashCode;
}

class _Op {
  const _Op(this.op);
  final String op;
}

/// A PDF string: the raw bytes (fonts decide what they mean).
class _Str {
  const _Str(this.bytes);
  final List<int> bytes;
}

class _Stream {
  _Stream(this.dict, this.raw);
  final Map<String, Object?> dict;
  final Uint8List raw;
}

class _Lexer {
  _Lexer(this.b, [this.i = 0]);
  final List<int> b;
  int i;

  static bool _ws(int c) => c == 0x20 || c == 0x0a || c == 0x0d || c == 0x09 || c == 0x0c || c == 0;
  static bool _delim(int c) =>
      c == 0x28 || c == 0x29 || c == 0x3c || c == 0x3e || c == 0x5b || c == 0x5d ||
      c == 0x7b || c == 0x7d || c == 0x2f || c == 0x25;

  bool get done {
    _skip();
    return i >= b.length;
  }

  void _skip() {
    while (i < b.length) {
      final c = b[i];
      if (_ws(c)) {
        i++;
      } else if (c == 0x25) {
        // Comment to end of line.
        while (i < b.length && b[i] != 0x0a && b[i] != 0x0d) {
          i++;
        }
      } else {
        break;
      }
    }
  }

  /// The next object, or an operator (_Op) in a content stream.
  Object? next() {
    _skip();
    if (i >= b.length) return null;
    final c = b[i];
    if (c == 0x2f) {
      i++;
      final s = StringBuffer();
      while (i < b.length && !_ws(b[i]) && !_delim(b[i])) {
        if (b[i] == 0x23 && i + 2 < b.length) {
          s.writeCharCode(int.parse(String.fromCharCodes(b.sublist(i + 1, i + 3)), radix: 16));
          i += 3;
        } else {
          s.writeCharCode(b[i++]);
        }
      }
      return _Name(s.toString());
    }
    if (c == 0x28) return _Str(_literal());
    if (c == 0x3c) {
      if (i + 1 < b.length && b[i + 1] == 0x3c) {
        i += 2;
        return _dict();
      }
      return _Str(_hex());
    }
    if (c == 0x5b) {
      i++;
      final list = <Object?>[];
      while (true) {
        _skip();
        if (i >= b.length) break;
        if (b[i] == 0x5d) {
          i++;
          break;
        }
        list.add(next());
      }
      return list;
    }
    if (c == 0x3e || c == 0x5d || c == 0x7b || c == 0x7d || c == 0x29) {
      i++;
      return _Op(String.fromCharCode(c));
    }
    // Number, keyword or reference.
    final start = i;
    while (i < b.length && !_ws(b[i]) && !_delim(b[i])) {
      i++;
    }
    final word = latin1.decode(b.sublist(start, i));
    final n = num.tryParse(word);
    if (n != null) {
      // "12 0 R" is a reference.
      final save = i;
      _skip();
      final s2 = i;
      while (i < b.length && b[i] >= 0x30 && b[i] <= 0x39) {
        i++;
      }
      if (i > s2 && n is int) {
        _skip();
        if (i < b.length && b[i] == 0x52 && (i + 1 >= b.length || _ws(b[i + 1]) || _delim(b[i + 1]))) {
          i++;
          return _Ref(n);
        }
      }
      i = save;
      return n;
    }
    if (word == 'true') return true;
    if (word == 'false') return false;
    if (word == 'null') return null;
    return _Op(word);
  }

  Map<String, Object?> _dict() {
    final m = <String, Object?>{};
    while (true) {
      _skip();
      if (i >= b.length) break;
      if (b[i] == 0x3e && i + 1 < b.length && b[i + 1] == 0x3e) {
        i += 2;
        break;
      }
      final k = next();
      if (k is! _Name) continue;
      m[k.name] = next();
    }
    return m;
  }

  List<int> _literal() {
    i++; // (
    final out = <int>[];
    var depth = 1;
    while (i < b.length) {
      final c = b[i++];
      if (c == 0x5c && i < b.length) {
        final e = b[i++];
        switch (e) {
          case 0x6e:
            out.add(0x0a);
          case 0x72:
            out.add(0x0d);
          case 0x74:
            out.add(0x09);
          case 0x62:
            out.add(0x08);
          case 0x66:
            out.add(0x0c);
          case 0x0d:
            if (i < b.length && b[i] == 0x0a) i++;
          case 0x0a:
            break;
          default:
            if (e >= 0x30 && e <= 0x37) {
              var v = e - 0x30;
              for (var k = 0; k < 2 && i < b.length && b[i] >= 0x30 && b[i] <= 0x37; k++) {
                v = v * 8 + (b[i++] - 0x30);
              }
              out.add(v & 0xff);
            } else {
              out.add(e);
            }
        }
      } else if (c == 0x28) {
        depth++;
        out.add(c);
      } else if (c == 0x29) {
        depth--;
        if (depth == 0) break;
        out.add(c);
      } else {
        out.add(c);
      }
    }
    return out;
  }

  List<int> _hex() {
    i++; // <
    final digits = StringBuffer();
    while (i < b.length && b[i] != 0x3e) {
      final c = b[i++];
      if (!_ws(c)) digits.writeCharCode(c);
    }
    i++; // >
    var h = digits.toString();
    if (h.length.isOdd) h += '0';
    return [for (var k = 0; k < h.length; k += 2) int.parse(h.substring(k, k + 2), radix: 16)];
  }
}

/// Maps a font's codes to text.
class _Font {
  _Font({required this.twoByte, required this.map});
  final bool twoByte;
  final Map<int, String> map;

  String decode(List<int> bytes) {
    final s = StringBuffer();
    if (twoByte) {
      for (var k = 0; k + 1 < bytes.length; k += 2) {
        final code = (bytes[k] << 8) | bytes[k + 1];
        s.write(map[code] ?? '');
      }
    } else {
      for (final c in bytes) {
        s.write(map[c] ?? String.fromCharCode(c));
      }
    }
    return s.toString();
  }
}

class _PdfReader {
  _PdfReader(this.bytes) {
    _indexObjects();
  }

  final Uint8List bytes;
  final _objects = <int, Object?>{};

  static final _objRe = RegExp(r'(\d+)\s+(\d+)\s+obj\b');

  void _indexObjects() {
    final text = latin1.decode(bytes, allowInvalid: true);
    if (!text.startsWith('%PDF')) throw PdfReadException('This is not a PDF file.');
    for (final m in _objRe.allMatches(text)) {
      final num = int.parse(m.group(1)!);
      try {
        final lx = _Lexer(bytes, m.end);
        var obj = lx.next();
        // A stream follows its dictionary.
        if (obj is Map<String, Object?>) {
          final save = lx.i;
          lx._skip();
          if (_startsWith(lx.i, 'stream')) {
            var s = lx.i + 6;
            if (s < bytes.length && bytes[s] == 0x0d) s++;
            if (s < bytes.length && bytes[s] == 0x0a) s++;
            final len = obj['Length'];
            int end;
            if (len is int && s + len <= bytes.length && _endstreamNear(s + len)) {
              end = s + len;
            } else {
              end = _find('endstream', s);
              if (end < 0) end = bytes.length;
              while (end > s && (bytes[end - 1] == 0x0a || bytes[end - 1] == 0x0d)) {
                end--;
              }
            }
            obj = _Stream(obj, Uint8List.sublistView(bytes, s, end));
          } else {
            lx.i = save;
          }
        }
        _objects.putIfAbsent(num, () => obj);
      } catch (_) {
        // Skip an object that can't be read.
      }
    }
    // Objects packed in object streams.
    for (final o in _objects.values.whereType<_Stream>().toList()) {
      if (_name(o.dict['Type']) != 'ObjStm') continue;
      try {
        final data = _decode(o);
        final n = _resolve(o.dict['N']) as int;
        final first = _resolve(o.dict['First']) as int;
        final lx = _Lexer(data);
        final pairs = <(int, int)>[];
        for (var k = 0; k < n; k++) {
          pairs.add(((lx.next() as num).toInt(), (lx.next() as num).toInt()));
        }
        for (final (num, off) in pairs) {
          _objects.putIfAbsent(num, () => _Lexer(data, first + off).next());
        }
      } catch (_) {}
    }
  }

  bool _startsWith(int at, String word) {
    if (at + word.length > bytes.length) return false;
    for (var k = 0; k < word.length; k++) {
      if (bytes[at + k] != word.codeUnitAt(k)) return false;
    }
    return true;
  }

  bool _endstreamNear(int at) {
    var k = at;
    while (k < bytes.length && (bytes[k] == 0x0a || bytes[k] == 0x0d || bytes[k] == 0x20)) {
      k++;
    }
    return _startsWith(k, 'endstream');
  }

  int _find(String word, int from) {
    for (var k = from; k + word.length <= bytes.length; k++) {
      if (_startsWith(k, word)) return k;
    }
    return -1;
  }

  Object? _resolve(Object? o, [int depth = 0]) {
    while (o is _Ref && depth < 32) {
      o = _objects[o.num];
      depth++;
    }
    return o;
  }

  static String? _name(Object? o) => o is _Name ? o.name : null;

  Uint8List _decode(_Stream s) {
    final f = _resolve(s.dict['Filter']);
    final filters = f is List ? f.map(_resolve).toList() : [?f];
    var data = s.raw;
    for (final x in filters) {
      final n = _name(x);
      if (n == 'FlateDecode') {
        data = Uint8List.fromList(ZLibDecoder().convert(data));
      } else {
        throw PdfReadException('Unsupported PDF compression: $n');
      }
    }
    return data;
  }

  List<Map<String, Object?>> _pages() {
    final out = <Map<String, Object?>>[];
    void walk(Object? node, Map<String, Object?> inherited, int depth) {
      final n = _resolve(node);
      if (n is! Map<String, Object?> || depth > 32) return;
      final res = n['Resources'] ?? inherited['Resources'];
      final type = _name(n['Type']);
      if (type == 'Pages' || n.containsKey('Kids')) {
        final kids = _resolve(n['Kids']);
        if (kids is List) {
          for (final k in kids) {
            walk(k, {'Resources': res}, depth + 1);
          }
        }
      } else if (type == 'Page' || n.containsKey('Contents')) {
        out.add({...n, 'Resources': res});
      }
    }

    Map<String, Object?>? catalog;
    for (final o in _objects.values) {
      if (o is Map<String, Object?> && _name(o['Type']) == 'Catalog') catalog = o;
    }
    if (catalog != null) walk(catalog['Pages'], const {}, 0);
    if (out.isEmpty) {
      // No usable page tree: take every page object in file order.
      final nums = _objects.keys.toList()..sort();
      for (final k in nums) {
        final o = _objects[k];
        if (o is Map<String, Object?> && _name(o['Type']) == 'Page') out.add(o);
      }
    }
    return out;
  }

  _Font _font(Object? ref) {
    final f = _resolve(ref);
    if (f is! Map<String, Object?>) return _Font(twoByte: false, map: {});
    final subtype = _name(f['Subtype']);
    final twoByte = subtype == 'Type0';
    final map = <int, String>{};
    final tu = _resolve(f['ToUnicode']);
    if (tu is _Stream) {
      try {
        _parseCMap(latin1.decode(_decode(tu)), map);
      } catch (_) {}
    }
    if (map.isEmpty && !twoByte) {
      for (var c = 0; c < 256; c++) {
        map[c] = String.fromCharCode(c);
      }
    }
    return _Font(twoByte: twoByte, map: map);
  }

  static int _hexInt(String h) => int.parse(h, radix: 16);

  static String _utf16(String h) {
    final units = <int>[for (var k = 0; k + 3 < h.length + 0; k += 4) _hexInt(h.substring(k, k + 4))];
    if (h.length == 2) return String.fromCharCode(_hexInt(h));
    return String.fromCharCodes(units);
  }

  static void _parseCMap(String text, Map<int, String> map) {
    final hex = RegExp(r'<([0-9A-Fa-f]+)>');
    for (final block in RegExp(r'beginbfchar(.*?)endbfchar', dotAll: true).allMatches(text)) {
      final codes = hex.allMatches(block.group(1)!).map((m) => m.group(1)!).toList();
      for (var k = 0; k + 1 < codes.length; k += 2) {
        map[_hexInt(codes[k])] = _utf16(codes[k + 1]);
      }
    }
    for (final block in RegExp(r'beginbfrange(.*?)endbfrange', dotAll: true).allMatches(text)) {
      final body = block.group(1)!;
      final entry = RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(<[0-9A-Fa-f]+>|\[[^\]]*\])');
      for (final m in entry.allMatches(body)) {
        final lo = _hexInt(m.group(1)!);
        final hi = _hexInt(m.group(2)!);
        final dst = m.group(3)!;
        if (dst.startsWith('[')) {
          final items = hex.allMatches(dst).map((x) => x.group(1)!).toList();
          for (var c = lo; c <= hi && c - lo < items.length; c++) {
            map[c] = _utf16(items[c - lo]);
          }
        } else {
          final base = dst.substring(1, dst.length - 1);
          final start = _hexInt(base);
          for (var c = lo; c <= hi && c - lo < 65536; c++) {
            map[c] = base.length <= 4
                ? String.fromCharCode(start + (c - lo))
                : _utf16(base.substring(0, base.length - 4)) +
                    String.fromCharCode(_hexInt(base.substring(base.length - 4)) + (c - lo));
          }
        }
      }
    }
  }

  List<PdfTextRun> runs() {
    final out = <PdfTextRun>[];
    var pageNo = 0;
    for (final page in _pages()) {
      pageNo++;
      final box = _resolve(page['MediaBox']);
      final height = box is List && box.length == 4 ? (_resolve(box[3]) as num).toDouble() : 842.0;
      final res = _resolve(page['Resources']);
      final fonts = <String, _Font>{};
      final fontDict = res is Map<String, Object?> ? _resolve(res['Font']) : null;
      if (fontDict is Map<String, Object?>) {
        fontDict.forEach((k, v) => fonts[k] = _font(v));
      }
      final contents = _resolve(page['Contents']);
      final streams = contents is List ? contents.map(_resolve).toList() : [contents];
      final data = BytesBuilder();
      for (final s in streams) {
        if (s is _Stream) {
          try {
            data
              ..add(_decode(s))
              ..addByte(0x0a);
          } catch (_) {}
        }
      }
      _runContent(data.takeBytes(), fonts, height, pageNo, out);
    }
    return out;
  }

  static List<double> _mul(List<double> a, List<double> b) => [
        a[0] * b[0] + a[1] * b[2],
        a[0] * b[1] + a[1] * b[3],
        a[2] * b[0] + a[3] * b[2],
        a[2] * b[1] + a[3] * b[3],
        a[4] * b[0] + a[5] * b[2] + b[4],
        a[4] * b[1] + a[5] * b[3] + b[5],
      ];

  void _runContent(Uint8List data, Map<String, _Font> fonts, double pageHeight, int page,
      List<PdfTextRun> out) {
    const identity = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
    var ctm = identity;
    final stack = <List<double>>[];
    var tm = identity, tlm = identity;
    var leading = 0.0;
    var fontSize = 0.0;
    _Font? font;
    final operands = <Object?>[];
    final lx = _Lexer(data);

    double n(int k) {
      final v = operands.length > k ? operands[k] : 0;
      return v is num ? v.toDouble() : 0;
    }

    void show(String text) {
      if (text.isEmpty) return;
      final m = _mul(tm, ctm);
      final size = fontSize * (m[3].abs() > 0 ? m[3].abs() : 1);
      out.add(PdfTextRun(page, m[4], pageHeight - m[5], text, size));
    }

    void nextLine(double tx, double ty) {
      tlm = _mul([1, 0, 0, 1, tx, ty], tlm);
      tm = tlm;
    }

    while (!lx.done) {
      Object? t;
      try {
        t = lx.next();
      } catch (_) {
        break;
      }
      if (t is! _Op) {
        operands.add(t);
        continue;
      }
      switch (t.op) {
        case 'q':
          stack.add(ctm);
        case 'Q':
          if (stack.isNotEmpty) ctm = stack.removeLast();
        case 'cm':
          if (operands.length >= 6) ctm = _mul([n(0), n(1), n(2), n(3), n(4), n(5)], ctm);
        case 'BT':
          tm = identity;
          tlm = identity;
        case 'Tf':
          final name = operands.isNotEmpty ? operands[0] : null;
          font = name is _Name ? fonts[name.name] : null;
          fontSize = n(1);
        case 'TL':
          leading = n(0);
        case 'Tm':
          tm = [n(0), n(1), n(2), n(3), n(4), n(5)];
          tlm = tm;
        case 'Td':
          nextLine(n(0), n(1));
        case 'TD':
          leading = -n(1);
          nextLine(n(0), n(1));
        case 'T*':
          nextLine(0, -leading);
        case 'Tj':
          final s = operands.isNotEmpty ? operands.last : null;
          if (s is _Str && font != null) show(font.decode(s.bytes));
        case "'":
          nextLine(0, -leading);
          final s = operands.isNotEmpty ? operands.last : null;
          if (s is _Str && font != null) show(font.decode(s.bytes));
        case '"':
          nextLine(0, -leading);
          final s = operands.isNotEmpty ? operands.last : null;
          if (s is _Str && font != null) show(font.decode(s.bytes));
        case 'TJ':
          final arr = operands.isNotEmpty ? operands.last : null;
          if (arr is List && font != null) {
            final buf = StringBuffer();
            for (final part in arr) {
              if (part is _Str) {
                buf.write(font.decode(part.bytes));
              } else if (part is num && part < -200) {
                buf.write(' ');
              }
            }
            show(buf.toString());
          }
        case 'BI':
          // Skip inline image data.
          final end = _findIn(data, 'EI', lx.i);
          lx.i = end < 0 ? data.length : end + 2;
      }
      operands.clear();
    }
  }

  static int _findIn(Uint8List d, String word, int from) {
    outer:
    for (var k = from; k + word.length <= d.length; k++) {
      for (var j = 0; j < word.length; j++) {
        if (d[k + j] != word.codeUnitAt(j)) continue outer;
      }
      return k;
    }
    return -1;
  }
}
