import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:share_plus/share_plus.dart';
import 'extractor.dart';

void main() => runApp(const App());

ThemeData _theme(Brightness b) => ThemeData(colorSchemeSeed: const Color(0xFF00796B), brightness: b);

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'مستخرج الروابط',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const Home(),
      );
}

void _copy(BuildContext c, String s) {
  Clipboard.setData(ClipboardData(text: s));
  ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content: Text('تم النسخ')));
}

Widget _ltr(String s) => Text(s, textDirection: TextDirection.ltr);

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final input = TextEditingController();
  Report? report;
  String? status, error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> run() async {
    if (status != null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      status = 'جاري البدء...';
      error = null;
      report = null;
    });
    try {
      final r = await analyze(input.text, (s) {
        if (mounted) setState(() => status = s);
      });
      report = r;
    } on SocketException {
      error = 'تعذر الاتصال. تأكد من الإنترنت ومن صحة الرابط.';
    } on TimeoutException {
      error = 'انتهت مهلة الاتصال.';
    } on FormatException catch (e) {
      error = e.message;
    } catch (e) {
      error = 'حدث خطأ: $e';
    }
    if (mounted) setState(() => status = null);
  }

  Future<void> export() async {
    try {
      final path = await report!.saveZip();
      await Share.shareXFiles([XFile(path)]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل التصدير: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مستخرج الروابط'),
          actions: [
            if (r != null) IconButton(tooltip: 'تصدير ZIP', icon: const Icon(Icons.archive), onPressed: export),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    controller: input,
                    textDirection: TextDirection.ltr,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onSubmitted: (_) => run(),
                    decoration: InputDecoration(
                      labelText: 'رابط الموقع',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: status == null ? run : null),
                    ),
                  ),
                ),
                if (status != null) ...[const LinearProgressIndicator(), Text(status!)],
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                if (r != null) ...[
                  TabBar(tabs: [
                    const Tab(text: 'المعلومات'),
                    Tab(text: 'API (${r.apis.length})'),
                    Tab(text: 'الملفات (${r.assets.length})'),
                  ]),
                  Expanded(child: TabBarView(children: [_info(r), _apis(r), _files(r)])),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _info(Report r) => ListView(children: [
        for (final e in r.info.entries)
          ListTile(title: Text(e.key), subtitle: _ltr(e.value), onTap: () => _copy(context, e.value)),
        ListTile(title: const Text('التقنيات المكتشفة'), subtitle: Text(r.tech.isEmpty ? 'غير معروفة' : r.tech.join('، '))),
        if (r.failed > 0) ListTile(title: Text('ملفات تعذر تحميلها: ${r.failed}')),
        if (r.skipped > 0) ListTile(title: Text('ملفات متجاوزة لحد 150: ${r.skipped}')),
      ]);

  Widget _apis(Report r) {
    if (r.apis.isEmpty) return const Center(child: Text('لم يتم العثور على روابط API'));
    final list = r.apis.toList()..sort();
    return ListView(children: [
      TextButton.icon(
        icon: const Icon(Icons.copy_all),
        label: const Text('نسخ الكل'),
        onPressed: () => _copy(context, list.join('\n')),
      ),
      for (final a in list) ListTile(title: _ltr(a), onTap: () => _copy(context, a)),
    ]);
  }

  Widget _files(Report r) => ListView.builder(
        itemCount: r.assets.length,
        itemBuilder: (c, i) {
          final a = r.assets[i];
          return ListTile(
            leading: Icon(a.isText ? Icons.code : Icons.image),
            title: _ltr(a.path),
            subtitle: Text('${(a.bytes.length / 1024).toStringAsFixed(1)} KB'),
            onTap: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => Viewer(a))),
          );
        },
      );
}

class Viewer extends StatelessWidget {
  const Viewer(this.asset, {super.key});
  final Asset asset;
  @override
  Widget build(BuildContext context) {
    final text = asset.isText ? asset.text : '';
    return Scaffold(
      appBar: AppBar(title: _ltr(asset.path.split('/').last), actions: [
        IconButton(icon: const Icon(Icons.link), tooltip: 'نسخ الرابط', onPressed: () => _copy(context, asset.url)),
        if (asset.isText) IconButton(icon: const Icon(Icons.copy), tooltip: 'نسخ المحتوى', onPressed: () => _copy(context, text)),
      ]),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: asset.isText
            ? SelectableText(
                text.length > 30000 ? '${text.substring(0, 30000)}\n... (الملف كاملًا داخل ZIP)' : text,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              )
            : Image.memory(
                Uint8List.fromList(asset.bytes),
                errorBuilder: (_, __, ___) => const Text('لا يمكن معاينة هذا الملف'),
              ),
      ),
    );
  }
}
