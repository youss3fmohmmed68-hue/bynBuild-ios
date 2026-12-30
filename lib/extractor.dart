import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

class Asset {
  Asset(this.path, this.url, this.bytes, this.isText);
  final String path, url;
  final List<int> bytes;
  final bool isText;
  String get text => utf8.decode(bytes, allowMalformed: true);
}

class Report {
  final info = <String, String>{};
  final tech = <String>{};
  final apis = <String>{};
  final assets = <Asset>[];
  int failed = 0, skipped = 0;

  String get summary => [
        ...info.entries.map((e) => '${e.key}: ${e.value}'),
        'التقنيات: ${tech.isEmpty ? 'غير معروفة' : tech.join(', ')}',
        '',
        'API:',
        ...apis,
      ].join('\n');

  Future<String> saveZip() async {
    final zip = Archive();
    for (final a in assets) {
      zip.addFile(ArchiveFile(a.path, a.bytes.length, a.bytes));
    }
    final r = utf8.encode(summary);
    zip.addFile(ArchiveFile('report.txt', r.length, r));
    final file = File('${Directory.systemTemp.path}/site_${DateTime.now().millisecondsSinceEpoch}.zip');
    await file.writeAsBytes(ZipEncoder().encode(zip)!);
    return file.path;
  }
}

typedef _Res = ({Uri url, int status, Map<String, String> headers, List<int> bytes});

const _maxFiles = 150, _maxBytes = 5 * 1024 * 1024;

Future<_Res> _get(http.Client c, Uri url) async {
  for (var i = 0; i < 6; i++) {
    final req = http.Request('GET', url)
      ..followRedirects = false
      ..headers['user-agent'] = 'Mozilla/5.0 (Linux; Android 13) Mobile';
    final res = await c.send(req).timeout(const Duration(seconds: 20));
    final next = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && next != null) {
      await res.stream.drain<void>();
      url = url.resolve(next);
      continue;
    }
    final bytes = <int>[];
    await for (final chunk in res.stream.timeout(const Duration(seconds: 20))) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) throw const FormatException('الملف أكبر من 5MB');
    }
    return (url: url, status: res.statusCode, headers: res.headers, bytes: bytes);
  }
  throw const FormatException('إعادة توجيه متكررة');
}

final _tag = RegExp(r'<(script|img|link|source)\b[^>]*>', caseSensitive: false);
final _attr = RegExp(r'''\s(?:src|href)\s*=\s*["']([^"']+)["']''', caseSensitive: false);
final _rel = RegExp(r'''rel\s*=\s*["']?[^"'>]*(stylesheet|icon|preload|manifest)''', caseSensitive: false);
final _quoted = RegExp(r'''["'`]((?:https?:|wss?:)?//[^"'`\s<>\\]+|/[^"'`\s<>\\]*)["'`]''');
final _call = RegExp(r'''(?:\bfetch|\baxios|\.(?:get|post|put|patch|delete))\s*\(\s*["'`]((?:https?://|/)[^"'`\s]+)["'`]''');
final _form = RegExp(r'''<form\b[^>]*\saction\s*=\s*["']([^"']+)["']''', caseSensitive: false);
final _apiLike = RegExp(r'(/(api|graphql|rest|ajax|auth|wp-json|v\d+)([/?]|$))|(//(api|ws)\.)|(^wss?:)', caseSensitive: false);

void _findApis(String s, Report r) {
  for (final m in _quoted.allMatches(s)) {
    if (_apiLike.hasMatch(m[1]!)) r.apis.add(m[1]!);
  }
  for (final re in [_call, _form]) {
    for (final m in re.allMatches(s)) {
      r.apis.add(m[1]!);
    }
  }
}

String _path(Uri u, Set<String> used) {
  var p = u.pathSegments.where((s) => s.isNotEmpty && s != '.' && s != '..').join('/');
  if (p.isEmpty || u.path.endsWith('/')) p = p.isEmpty ? 'index' : '$p/index';
  p = '${u.host}/${p.replaceAll(RegExp(r'[\\:*?"<>|]'), '_')}';
  var out = p;
  for (var i = 2; !used.add(out); i++) {
    final dot = p.lastIndexOf('.');
    out = dot > p.lastIndexOf('/') ? '${p.substring(0, dot)}_$i${p.substring(dot)}' : '${p}_$i';
  }
  return out;
}

void _detect(String all, Map<String, String> h, Report r) {
  const marks = {
    'Next.js': '/_next/', 'Nuxt': '/_nuxt/', 'React': 'react', 'Vue': '__vue',
    'Angular': 'ng-version', 'jQuery': 'jquery', 'Bootstrap': 'bootstrap',
    'WordPress': 'wp-content', 'Firebase': 'firebaseio', 'Supabase': 'supabase.co',
    'Cloudflare': 'cdn-cgi', 'Laravel': 'laravel', 'Tailwind': '--tw-',
  };
  final low = all.toLowerCase();
  marks.forEach((name, mark) {
    if (low.contains(mark)) r.tech.add(name);
  });
  if (h.containsKey('cf-ray')) r.tech.add('Cloudflare');
  if (h.containsKey('x-vercel-id')) r.tech.add('Vercel');
}

Future<Report> analyze(String input, void Function(String) progress) async {
  var text = input.trim();
  if (!text.contains('://')) text = 'https://$text';
  final start = Uri.tryParse(text);
  if (start == null || !start.scheme.startsWith('http') || !start.host.contains('.')) {
    throw const FormatException('رابط غير صالح');
  }
  final client = http.Client();
  try {
    progress('جاري تحميل الصفحة...');
    final page = await _get(client, start);
    final r = Report();
    final html = utf8.decode(page.bytes, allowMalformed: true);
    r.info['الرابط'] = '${page.url}';
    r.info['الحالة'] = '${page.status}';
    for (final k in ['server', 'x-powered-by', 'content-type', 'access-control-allow-origin', 'content-security-policy']) {
      if (page.headers[k] != null) r.info[k] = page.headers[k]!;
    }
    final used = <String>{'${page.url.host}/index.html'};
    r.assets.add(Asset('${page.url.host}/index.html', '${page.url}', page.bytes, true));
    _findApis(html, r);

    final links = <Uri>{};
    for (final t in _tag.allMatches(html)) {
      final tag = t[0]!;
      if (t[1]!.toLowerCase() == 'link' && !_rel.hasMatch(tag)) continue;
      for (final m in _attr.allMatches(tag)) {
        try {
          final u = page.url.resolve(m[1]!.replaceAll('&amp;', '&')).removeFragment();
          if (u.scheme.startsWith('http')) links.add(u);
        } on FormatException {
          r.failed++;
        }
      }
    }
    final list = links.take(_maxFiles).toList();
    r.skipped = links.length - list.length;
    final code = StringBuffer(html);
    for (var i = 0; i < list.length; i += 6) {
      progress('تحميل الملفات ${i + 1} من ${list.length}');
      await Future.wait(list.skip(i).take(6).map((u) async {
        try {
          final res = await _get(client, u);
          if (res.status != 200) {
            r.failed++;
            return;
          }
          final type = res.headers['content-type'] ?? '';
          final isText = RegExp(r'text|javascript|json|xml').hasMatch(type);
          final a = Asset(_path(u, used), '$u', res.bytes, isText);
          r.assets.add(a);
          if (isText) {
            final body = a.text;
            code.write(body);
            _findApis(body, r);
          }
        } catch (_) {
          r.failed++;
        }
      }));
    }
    _detect(code.toString(), page.headers, r);
    return r;
  } finally {
    client.close();
  }
}
