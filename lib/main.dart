import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

void main() => runApp(const VidoraApp());

const bg = Color(0xFF101827);
const panel = Color(0xFF202D40);
const teal = Color(0xFF18B6A4);

class VidoraApp extends StatelessWidget {
  const VidoraApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'VIDORA',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(seedColor: teal, brightness: Brightness.dark),
      appBarTheme: const AppBarTheme(backgroundColor: bg, centerTitle: false),
    ),
    home: const MainShell(),
  );
}

class DownloadItem {
  final String name;
  final String path;
  final int bytes;
  DownloadItem(this.name, this.path, this.bytes);
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int tab = 0;
  final linkController = TextEditingController();
  final dio = Dio();
  String notice = 'الصق رابط ملف فيديو مباشر أو رابط منصة للتعرّف عليه.';
  String detected = '';
  bool busy = false;
  double progress = 0;
  List<DownloadItem> downloads = [];
  List<String> history = [];

  @override
  void initState() {
    super.initState();
    loadSaved();
  }

  Future<void> loadSaved() async {
    final p = await SharedPreferences.getInstance();
    setState(() => history = p.getStringList('history') ?? []);
    await refreshFiles();
  }

  Future<void> saveHistory(String value) async {
    if (value.isEmpty) return;
    history.remove(value);
    history.insert(0, value);
    if (history.length > 30) history = history.take(30).toList();
    final p = await SharedPreferences.getInstance();
    await p.setStringList('history', history);
    if (mounted) setState(() {});
  }

  String detectPlatform(String value) {
    final host = Uri.tryParse(value)?.host.toLowerCase() ?? '';
    if (host.contains('youtu.be') || host.contains('youtube.com')) return 'YouTube';
    if (host.contains('tiktok.com')) return 'TikTok';
    if (host.contains('instagram.com')) return 'Instagram';
    if (host.contains('facebook.com') || host.contains('fb.watch')) return 'Facebook';
    if (host.contains('x.com') || host.contains('twitter.com')) return 'X';
    if (host.contains('snapchat.com')) return 'Snapchat';
    if (host.contains('pinterest.com')) return 'Pinterest';
    return 'رابط ويب';
  }

  bool isDirectMedia(Uri uri) {
    final path = uri.path.toLowerCase();
    return ['.mp4', '.m4v', '.mov', '.webm', '.mp3', '.m4a', '.aac', '.wav']
        .any(path.endsWith);
  }

  Future<void> pasteLink() async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null) {
      linkController.text = data!.text!.trim();
      analyze();
    }
  }

  Future<void> analyze() async {
    final value = linkController.text.trim();
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      setState(() { detected = ''; notice = 'الرابط غير صحيح. أدخل رابطاً يبدأ بـ https://'; });
      return;
    }
    final platform = detectPlatform(value);
    await saveHistory(value);
    setState(() {
      detected = platform;
      notice = isDirectMedia(uri)
        ? 'هذا رابط ملف وسائط مباشر. يمكنك تنزيله إذا كنت تملك حق حفظه.'
        : 'تم التعرف على $platform. لا يمكن استخراج ملفات الفيديو من صفحات المنصات أو تجاوز قيودها. استخدم خيار التنزيل الرسمي أو رابط ملف مباشر مصرح به.';
    });
  }

  Future<void> openCurrent() async {
    final uri = Uri.tryParse(linkController.text.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String safeName(String input) {
    final raw = input.split('/').last.split('?').first;
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty || !cleaned.contains('.') ? 'vidora_${DateTime.now().millisecondsSinceEpoch}.mp4' : cleaned;
  }

  Future<void> downloadDirect() async {
    final uri = Uri.tryParse(linkController.text.trim());
    if (uri == null || !isDirectMedia(uri)) {
      setState(() => notice = 'التنزيل داخل التطبيق متاح حالياً لروابط ملفات الوسائط المباشرة فقط، وليس لروابط صفحات المنصات.');
      return;
    }
    setState(() { busy = true; progress = 0; notice = 'جارٍ التنزيل...'; });
    try {
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/VIDORA');
      if (!await folder.exists()) await folder.create(recursive: true);
      final name = safeName(uri.path);
      var finalName = name;
      var path = '${folder.path}/$finalName';
      var suffix = 1;
      while (await File(path).exists()) {
        final dot = name.lastIndexOf('.');
        final stem = dot > 0 ? name.substring(0, dot) : name;
        final ext = dot > 0 ? name.substring(dot) : '.mp4';
        finalName = '${stem}_$suffix$ext';
        path = '${folder.path}/$finalName';
        suffix++;
      }
      await dio.download(uri.toString(), path,
        onReceiveProgress: (received, total) {
          if (mounted && total > 0) setState(() => progress = received / total);
        },
        options: Options(followRedirects: true, receiveTimeout: const Duration(minutes: 5)));
      final file = File(path);
      final size = await file.length();
      if (!mounted) return;
      setState(() { notice = 'اكتمل التنزيل: $finalName'; busy = false; });
      await refreshFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ الملف داخل VIDORA.')));
      }
    } catch (e) {
      if (mounted) setState(() { busy = false; notice = 'تعذر التنزيل. تحقق من الرابط والاتصال وإمكانية الوصول إلى الملف.'; });
    }
  }

  Future<void> refreshFiles() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/VIDORA');
      if (!await folder.exists()) { if (mounted) setState(() => downloads = []); return; }
      final list = folder.listSync().whereType<File>().toList()
        ..sort((a,b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      final items = <DownloadItem>[];
      for (final f in list) {
        items.add(DownloadItem(f.uri.pathSegments.last, f.path, await f.length()));
      }
      if (mounted) setState(() => downloads = items);
    } catch (_) {}
  }

  String sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  void dispose() { linkController.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final pages = [
      homePage(),
      downloadsPage(),
      filesPage(),
      settingsPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.download_for_offline_rounded, color: teal),
          SizedBox(width: 8),
          Text('VIDORA', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2)),
        ]),
        actions: [IconButton(onPressed: refreshFiles, icon: const Icon(Icons.refresh))],
      ),
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.downloading_outlined), selectedIcon: Icon(Icons.downloading), label: 'التنزيلات'),
          NavigationDestination(icon: Icon(Icons.folder_outlined), selectedIcon: Icon(Icons.folder), label: 'ملفاتي'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'الإعدادات'),
        ],
      ),
    );
  }

  Widget homePage() => ListView(padding: const EdgeInsets.all(18), children: [
    const SizedBox(height: 12),
    const Text('حمّل ما تحب', style: TextStyle(fontSize: 29, fontWeight: FontWeight.bold)),
    const SizedBox(height: 6),
    const Text('إدارة الروابط وحفظ ملفات الوسائط المباشرة', style: TextStyle(color: Colors.white70)),
    const SizedBox(height: 24),
    Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18)),
      child: Column(children: [
        TextField(
          controller: linkController,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            hintText: 'الصق رابط الفيديو هنا...',
            prefixIcon: const Icon(Icons.link),
            suffixIcon: IconButton(onPressed: pasteLink, icon: const Icon(Icons.content_paste)),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onSubmitted: (_) => analyze(),
        ),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: busy ? null : analyze,
          icon: const Icon(Icons.travel_explore),
          label: const Text('تحليل الرابط'),
          style: FilledButton.styleFrom(backgroundColor: teal, foregroundColor: Colors.black, padding: const EdgeInsets.all(15)),
        )),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: busy ? null : downloadDirect,
          icon: const Icon(Icons.download),
          label: const Text('تنزيل ملف مباشر'),
        )),
        if (busy) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(value: progress == 0 ? null : progress, color: teal),
          const SizedBox(height: 5),
          Text('${(progress * 100).toStringAsFixed(0)}%'),
        ],
      ]),
    ),
    const SizedBox(height: 14),
    Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const Icon(Icons.info_outline, color: teal), const SizedBox(width: 8), Text(detected.isEmpty ? 'حالة الرابط' : detected, style: const TextStyle(fontWeight: FontWeight.bold))]),
        const SizedBox(height: 8),
        Text(notice),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: openCurrent, icon: const Icon(Icons.open_in_new), label: const Text('فتح الرابط')),
      ]),
    ),
    const SizedBox(height: 22),
    if (history.isNotEmpty) ...[
      const Text('آخر الروابط', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      ...history.take(5).map((item) => Card(color: panel, child: ListTile(
        dense: true, leading: const Icon(Icons.history, color: teal),
        title: Text(item, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () { linkController.text = item; analyze(); },
      ))),
      const SizedBox(height: 12),
    ],
    const SizedBox(height: 8),
    const Text('المنصات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
    const SizedBox(height: 12),
    const Wrap(spacing: 8, runSpacing: 8, children: [
      PlatformChip('YouTube', Icons.smart_display),
      PlatformChip('TikTok', Icons.music_note),
      PlatformChip('Instagram', Icons.camera_alt),
      PlatformChip('Facebook', Icons.facebook),
      PlatformChip('X', Icons.close),
      PlatformChip('Snapchat', Icons.chat_bubble),
      PlatformChip('Pinterest', Icons.push_pin),
    ]),
    const SizedBox(height: 18),
    const Text('تنبيه: روابط صفحات التواصل ليست روابط ملفات مباشرة. احفظ فقط المحتوى الذي تملكه أو لديك إذن بتنزيله، واستخدم أدوات المنصة الرسمية عند الحاجة.'),
  ]);

  Widget downloadsPage() => RefreshIndicator(
    onRefresh: refreshFiles,
    child: ListView(padding: const EdgeInsets.all(18), children: [
      const Text('التنزيلات', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('حالة التنزيلات الحالية والملفات المحفوظة.'),
      const SizedBox(height: 18),
      if (busy) ListTile(leading: const CircularProgressIndicator(), title: const Text('جارٍ تنزيل ملف'), subtitle: LinearProgressIndicator(value: progress == 0 ? null : progress)),
      if (downloads.isEmpty) const EmptyState(icon: Icons.download_done, title: 'لا توجد تنزيلات بعد', subtitle: 'استخدم رابط ملف وسائط مباشر من الصفحة الرئيسية.'),
      ...downloads.map((f) => Card(color: panel, child: ListTile(
        leading: const Icon(Icons.video_file, color: teal),
        title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(sizeLabel(f.bytes)),
        trailing: IconButton(icon: const Icon(Icons.open_in_new), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LocalPlayerPage(path: f.path, title: f.name)))),
      ))),
    ]),
  );

  Widget filesPage() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('ملفاتي', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
    const SizedBox(height: 8),
    const Text('الملفات التي حفظها VIDORA داخل مساحة التطبيق.'),
    const SizedBox(height: 16),
    if (downloads.isEmpty) const EmptyState(icon: Icons.folder_open, title: 'المجلد فارغ', subtitle: 'ستظهر الملفات هنا بعد تنزيلها.'),
    ...downloads.map((f) => Card(color: panel, child: ListTile(
      leading: const Icon(Icons.insert_drive_file, color: teal),
      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(sizeLabel(f.bytes)),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LocalPlayerPage(path: f.path, title: f.name))),
      trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async {
        await File(f.path).delete();
        await refreshFiles();
      }),
    ))),
  ]);

  Widget settingsPage() => ListView(padding: const EdgeInsets.all(18), children: [
    const Text('الإعدادات', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
    const SizedBox(height: 16),
    const Card(color: panel, child: ListTile(leading: Icon(Icons.language, color: teal), title: Text('لغة التطبيق'), subtitle: Text('العربية'))),
    const Card(color: panel, child: ListTile(leading: Icon(Icons.palette, color: teal), title: Text('المظهر'), subtitle: Text('داكن'))),
    Card(color: panel, child: ListTile(leading: const Icon(Icons.cleaning_services, color: teal), title: const Text('مسح سجل الروابط'), subtitle: const Text('يحذف سجل الروابط المحفوظة'), onTap: () async {
      final p = await SharedPreferences.getInstance();
      await p.remove('history');
      setState(() => history = []);
    })),
    const Card(color: panel, child: ListTile(leading: Icon(Icons.privacy_tip_outlined, color: teal), title: Text('الخصوصية'), subtitle: Text('لا يتم رفع الروابط إلى خادم VIDORA في هذه النسخة.'))),
    const Card(color: panel, child: ListTile(leading: Icon(Icons.info_outline, color: teal), title: Text('حول VIDORA'), subtitle: Text('الإصدار 1.0.1 — مدير روابط وتنزيل ملفات مباشرة.'))),
  ]);
}


class LocalPlayerPage extends StatefulWidget {
  final String path;
  final String title;
  const LocalPlayerPage({super.key, required this.path, required this.title});
  @override
  State<LocalPlayerPage> createState() => _LocalPlayerPageState();
}

class _LocalPlayerPageState extends State<LocalPlayerPage> {
  late final VideoPlayerController controller;
  bool ready = false;
  String? error;

  @override
  void initState() {
    super.initState();
    controller = VideoPlayerController.file(File(widget.path));
    controller.initialize().then((_) {
      if (mounted) setState(() => ready = true);
    }).catchError((e) {
      if (mounted) setState(() => error = 'تعذر تشغيل هذا الملف. قد يكون الترميز غير مدعوم.');
    });
  }

  String time(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '${d.inHours > 0 ? '${d.inHours}:' : ''}$mm:$ss';
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
    body: Center(
      child: error != null
        ? Padding(padding: const EdgeInsets.all(24), child: Text(error!, textAlign: TextAlign.center))
        : !ready
          ? const CircularProgressIndicator(color: teal)
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AspectRatio(
                  aspectRatio: controller.value.aspectRatio > 0 ? controller.value.aspectRatio : 16 / 9,
                  child: VideoPlayer(controller),
                ),
                const SizedBox(height: 18),
                IconButton.filled(
                  iconSize: 38,
                  onPressed: () => setState(() {
                    controller.value.isPlaying ? controller.pause() : controller.play();
                  }),
                  icon: Icon(controller.value.isPlaying ? Icons.pause : Icons.play_arrow),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: controller,
                    builder: (context, value, _) => Column(children: [
                      Slider(
                        value: value.duration.inMilliseconds == 0 ? 0 :
                          value.position.inMilliseconds.clamp(0, value.duration.inMilliseconds).toDouble(),
                        min: 0,
                        max: value.duration.inMilliseconds > 0 ? value.duration.inMilliseconds.toDouble() : 1,
                        onChanged: (v) => controller.seekTo(Duration(milliseconds: v.round())),
                      ),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Text(time(value.position)),
                        Text(time(value.duration)),
                      ]),
                    ]),
                  ),
                ),
              ],
            ),
    ),
  );
}

class PlatformChip extends StatelessWidget {
  final String label;
  final IconData icon;
  const PlatformChip(this.label, this.icon, {super.key});
  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(icon, size: 17),
    label: Text(label),
    backgroundColor: panel,
    side: BorderSide.none,
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  const EmptyState({super.key, required this.icon, required this.title, required this.subtitle});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 55),
    child: Column(children: [
      Icon(icon, size: 54, color: teal),
      const SizedBox(height: 12),
      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
    ]),
  );
}
