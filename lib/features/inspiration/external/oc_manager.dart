import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:image/image.dart' as img;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/store/app_stores.dart';
import '../../gallery/albums/album_state.dart';
import '../../gallery/widgets/history_image_picker.dart';
import 'managed_catalog.dart';
import 'oc_catalog.dart' show ocKey;
import 'oc_portrait.dart';
import 'oc_sources.dart';

class OcManagerPage extends ConsumerStatefulWidget {
  const OcManagerPage({super.key});
  @override
  ConsumerState<OcManagerPage> createState() => _ManagerState();
}

class _ManagerState extends ConsumerState<OcManagerPage> {
  late Future<ManagedCatalog> opened = open();
  String query = '', category = '', sort = '自定义', selection = '';
  bool stars = false, bulk = false, busy = false;
  final marked = <String>{};
  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        opened = open(reload: true);
        message('操作未完成 · $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<ManagedCatalog> open({bool reload = false}) async {
    final store = await ref.read(ocRepositoryProvider).openManager(reload: reload);
    if (mounted && store.record['favoritesMigrated'] != true) {
      await seedFavorites(store);
      store.record['favoritesMigrated'] = true;
      await save(store);
    }
    return store;
  }

  Future<void> seedFavorites(ManagedCatalog s) =>
      ref.read(ocFavoritesProvider.notifier).include({
        for (final i in s.items)
          if (i.form['isFavorite'] == true) favId(s, i),
      });
  Future<void> save(ManagedCatalog s) =>
      ref.read(ocRepositoryProvider).saveManager(s);
  String favId(ManagedCatalog s, OcItem item) =>
      'ext:${s.id}:${ocKey(item.character['id'])}:${ocKey(jsonEncode(['form', item.form['id']]))}';
  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('确定'),
            ),
          ],
        ),
      ) ??
      false;
  Future<String?> pick(String title, List<(String, String)> options) =>
      showDialog<String>(
        context: context,
        builder: (d) => SimpleDialog(
          title: Text(title),
          children: [
            for (final o in options)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(d, o.$1),
                child: Text(o.$2),
              ),
          ],
        ),
      );
  Future<Map<String, String>?> fields(
    String title,
    Map<String, String> values, {
    Set<String> required = const {},
    Set<String> long = const {},
  }) => showDialog<Map<String, String>>(
    context: context,
    builder: (_) => _OcFields(title, values, required, long),
  );
  Future<void> edit(ManagedCatalog s, {OcItem? current, OcRow? parent}) async {
    final c = current?.character ?? parent, f = current?.form;
    final v = await fields(
      current != null
          ? '编辑角色与形态'
          : parent == null
          ? '新建角色'
          : '添加形态',
      {
        '角色名': c?['name'] ?? '',
        '归属': c?['owner'] ?? '',
        '角色别名': (c?['aliases'] as List? ?? []).join('，'),
        '形态名': f?['name'] ?? '',
        '标签': (f?['tags'] as List? ?? []).join('，'),
        '正面角色词': f?['prompt'] ?? '',
        '负面角色词': f?['negativePrompt'] ?? '',
      },
      required: {'角色名', '正面角色词'},
      long: {'正面角色词', '负面角色词'},
    );
    if (v == null) return;
    final now = DateTime.now().toIso8601String();
    final character =
        c ?? <String, dynamic>{'id': newOcId(), 'forms': <OcRow>[]};
    character.addAll({
      'name': v['角色名'],
      'owner': v['归属'],
      'aliases': ocWords(v['角色别名']!),
      'updatedAt': now,
    });
    final form =
        f ??
        <String, dynamic>{
          'id': newOcId(),
          'createdAt': now,
          'categoryId': category.isEmpty ? rootCategory : category,
        };
    form.addAll({
      'name': v['形态名']!.isEmpty ? v['角色名'] : v['形态名'],
      'tags': ocWords(v['标签']!),
      'prompt': v['正面角色词'],
      'negativePrompt': v['负面角色词'],
      'updatedAt': now,
    });
    if (f == null) (character['forms'] as List).add(form);
    if (c == null) s.characters.add(character);
    selection = form['id'];
    await save(s);
  }

  Future<void> categories(ManagedCatalog s) async {
    final op = await pick('管理分类', [
      ('add', '新增分类'),
      ('rename', '重命名分类'),
      ('move', '移动分类'),
      ('delete', '删除分类（保留形态）'),
    ]);
    if (op == null || !mounted) return;
    Future<String?> choose(
      String title, {
      bool root = true,
      Set<String> exclude = const {},
    }) => pick(title, [
      for (final c in s.categories)
        if ((root || c['id'] != rootCategory) && !exclude.contains(c['id']))
          (c['id'] as String, s.categoryName(c['id'])),
    ]);
    final id = await choose(
      op == 'add' ? '放在哪个分类下？' : '选择分类',
      root: op == 'add',
    );
    if (id == null || !mounted) return;
    final c = s.categories.firstWhere((e) => e['id'] == id);
    if (op == 'move') {
      final skip = {id};
      for (var n = -1; n != skip.length;) {
        n = skip.length;
        skip.addAll(
          s.categories
              .where((e) => skip.contains(e['parentId']))
              .map((e) => e['id'] as String),
        );
      }
      final dest = await choose('移动到', exclude: skip);
      if (dest == null) return;
      c['parentId'] = dest;
    } else if (op == 'delete') {
      if (!await confirm('删除分类', '形态和子分类将移至上一级。')) return;
      for (final item in s.items) {
        if (item.form['categoryId'] == id) {
          item.form['categoryId'] = c['parentId'];
        }
      }
      for (final sub in s.categories) {
        if (sub['parentId'] == id) sub['parentId'] = c['parentId'];
      }
      s.categories.remove(c);
      if (category == id) category = '';
    } else {
      final v = await fields(
        op == 'add' ? '新增分类' : '重命名分类',
        {'名称': op == 'add' ? '' : c['name']},
        required: {'名称'},
      );
      if (v == null) return;
      if (op == 'add') {
        s.categories.add({'id': newOcId(), 'name': v['名称'], 'parentId': id});
      } else {
        c['name'] = v['名称'];
      }
    }
    await save(s);
  }

  Future<void> move(ManagedCatalog s, Set<String> ids) async {
    final dest = await pick('移入分类', [
      for (final c in s.categories)
        (c['id'] as String, s.categoryName(c['id'])),
    ]);
    if (dest == null) return;
    for (final item in s.items) {
      if (ids.contains(item.form['id'])) item.form['categoryId'] = dest;
    }
    await save(s);
    marked.clear();
  }

  Future<void> portrait(ManagedCatalog s, OcItem item, String action) async {
    final f = item.form;
    if (action == 'export') {
      final path = await FilePicker.platform.saveFile(
        fileName:
            '${(f['name'] as String).replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')}.png',
        dialogTitle: '导出原始立绘',
      );
      if (path == null) return;
      final data = await File(f['originalImage']).readAsBytes();
      await File(path).writeAsBytes(
        img.PngDecoder().isValidFile(data)
            ? data
            : img.encodePng(img.decodeImage(data)!),
      );
      message('已导出立绘');
      return;
    }
    if (action == 'remove') {
      if (!await confirm('移除缩略图', '保留形态和提示词，仅移除这个形态的立绘。')) return;
      await s.replaceImage(f, null);
    } else if (action == 'reset') {
      s.resetCrop(f);
    } else if (action == 'crop') {
      final result = await showDialog<(double, double, double)>(
        context: context,
        builder: (_) => _Crop(f),
      );
      if (result == null) return;
      await s.crop(f, result.$1, result.$2, result.$3);
    } else {
      Uint8List? bytes;
      if (action == 'draw') {
        bytes = await showDialog<Uint8List>(
          context: context,
          barrierDismissible: false,
          builder: (_) => OcPortraitDialog(f),
        );
      } else if (action == 'file') {
        final file = await FilePicker.platform.pickFiles(type: FileType.image);
        if (file == null) return;
        bytes = await File(file.files.single.path!).readAsBytes();
      } else {
        final ids = action == 'gallery'
            ? ref.read(libraryImagesProvider).map((r) => r.id).toSet()
            : null;
        final r = (await showHistoryImagePicker(
          context,
          allowedIds: ids,
          title: action == 'gallery' ? '从图库选立绘' : '从生图历史选立绘',
        ))?.firstOrNull;
        if (r == null) return;
        bytes =
            r.bytes ??
            await ref.read(appStoresProvider).gallery.readImage(r.id);
        if (bytes == null) throw const FormatException('找不到选中的原图');
      }
      if (bytes == null) return;
      // A failed disk write can be retried with the same generated bytes.
      while (mounted) {
        try {
          await s.replaceImage(f, bytes);
          await save(s);
          return;
        } on FileSystemException catch (e) {
          if (!mounted || !await confirm('保存未完成', '$e\n重试保存这张图？不会重新绘制。')) {
            return;
          }
        }
      }
      return;
    }
    await save(s);
  }

  Future<void> package(ManagedCatalog s, bool importing) async {
    if (importing) {
      final choice = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip', 'hive'],
      );
      if (choice == null || !mounted) return;
      if (!await confirm('合并 OC 资料包', '按角色和形态 ID 更新同一条资料，库中其他形态保留。')) return;
      final file = File(choice.files.single.path!);
      final n = file.path.toLowerCase().endsWith(".hive")
          ? await s.importHive(file)
          : await s.importPackage(file);
      await seedFavorites(s);
      await save(s);
      message('已合并 $n 个形态');
    } else {
      final target = await FilePicker.platform.saveFile(
        dialogTitle: '导出角色词与立绘',
        fileName: 'Plana-OC.zip',
      );
      if (target != null) {
        final favorites = ref.read(ocFavoritesProvider);
        for (final item in s.items) {
          item.form['isFavorite'] = favorites.contains(favId(s, item));
        }
        await s.exportPackage(File(target));
        message('已导出角色、形态和立绘');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ocSourcesProvider);
    return FutureBuilder<ManagedCatalog>(
    future: opened,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('OC 库未打开 · ${snap.error}'),
              TextButton(
                onPressed: () => setState(() {
                  opened = open(reload: true);
                }),
                child: const Text('重试'),
              ),
            ],
          ),
        );
      }
      if (!snap.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final s = snap.data!,
          fav = ref.watch(ocFavoritesProvider),
          all = s.items.toList();
      bool favorite(OcItem i) => fav.contains(favId(s, i));
      final items = all.where((i) {
        final f = i.form, c = i.character;
        return (!stars || favorite(i)) &&
            (category.isEmpty || f['categoryId'] == category) &&
            [
              c['name'],
              c['owner'],
              ...(c['aliases'] as List? ?? []),
              f['name'],
              ...(f['tags'] as List? ?? []),
              f['prompt'],
              f['negativePrompt'],
            ].join(' ').toLowerCase().contains(query.toLowerCase());
      }).toList();
      items.sort((a, b) {
        switch (sort) {
          case '名称':
            return (a.form['name'] as String).compareTo(b.form['name']);
          case '最近更新':
            return (b.form['updatedAt'] ?? '').toString().compareTo(
              (a.form['updatedAt'] ?? '').toString(),
            );
          default:
            return ((a.form['sortOrder'] ?? 0) as num).compareTo(
              b.form['sortOrder'] ?? 0,
            );
        }
      });
      final active =
          items.where((i) => i.form['id'] == selection).firstOrNull ??
          items.firstOrNull;
      final detail = active == null
          ? const Center(child: Text('没有符合条件的形态'))
          : detailCard(s, active, favorite(active));
      Widget list() => ListView.builder(
        itemCount: items.length,
        itemBuilder: (ctx, n) {
          final i = items[n], f = i.form, id = f['id'] as String;
          return ListTile(
            selected: !bulk && active?.form['id'] == id,
            leading: bulk
                ? Checkbox(
                    value: marked.contains(id),
                    onChanged: (_) => setState(
                      () => marked.contains(id)
                          ? marked.remove(id)
                          : marked.add(id),
                    ),
                  )
                : SizedBox(
                    width: 44,
                    height: 48,
                    child: art(f['image'], cache: 100),
                  ),
            title: Text(
              f['name'],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              i.character['owner'].toString().isEmpty
                  ? i.character['name']
                  : i.character['owner'],
              maxLines: 1,
            ),
            trailing: favorite(i)
                ? const Icon(Icons.star_rounded, size: 16)
                : null,
            onTap: () => setState(() {
              if (bulk) {
                if (!marked.remove(id)) marked.add(id);
              } else {
                selection = id;
              }
            }),
          );
        },
      );
      return Scaffold(
        appBar: AppBar(
          title: const Text('OC 管理'),
          actions: [
            IconButton(
              tooltip: '新建角色',
              icon: const Icon(Icons.person_add_alt),
              onPressed: busy ? null : () => run(() => edit(s)),
            ),
            PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (v) {
                if (v == 'bulk') {
                  setState(() {
                    bulk = !bulk;
                    marked.clear();
                  });
                  return;
                }
                run(
                  () => v == 'categories'
                      ? categories(s)
                      : package(s, v == 'import'),
                );
              },
              itemBuilder: (_) => [
                for (final p in [
                  ('bulk', '批量选择'),
                  ('categories', '管理分类'),
                  ('import', '导入 OC 资料包或旧词库'),
                  ('export', '导出 OC 资料包'),
                ])
                  PopupMenuItem(value: p.$1, child: Text(p.$2)),
              ],
            ),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: TextField(
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '搜索 ${s.characters.length} 个角色、${all.length} 个形态',
                  border: const OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<String>(
                    value: category,
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部分类')),
                      for (final c in s.categories)
                        DropdownMenuItem(
                          value: c['id'] as String,
                          child: Text(s.categoryName(c['id'])),
                        ),
                    ],
                    onChanged: (v) => setState(() => category = v!),
                  ),
                  FilterChip(
                    label: const Text('收藏'),
                    selected: stars,
                    onSelected: (v) => setState(() => stars = v),
                  ),
                  DropdownButton<String>(
                    value: sort,
                    items: [
                      for (final t in ['自定义', '名称', '最近更新'])
                        DropdownMenuItem(value: t, child: Text(t)),
                    ],
                    onChanged: (v) => setState(() => sort = v!),
                  ),
                  if (bulk) ...[
                    TextButton(
                      onPressed: () => setState(
                        () => marked.addAll(
                          items.map((i) => i.form['id'] as String),
                        ),
                      ),
                      child: const Text('全选'),
                    ),
                    TextButton(
                      onPressed: busy || marked.isEmpty
                          ? null
                          : () => run(() => move(s, marked)),
                      child: Text('移入分类（${marked.length}）'),
                    ),
                    TextButton(
                      onPressed: busy || marked.isEmpty
                          ? null
                          : () => run(() async {
                              if (await confirm(
                                '删除已选形态',
                                '确定删除选中的 ${marked.length} 个形态？',
                              )) {
                                for (final i in all.where(
                                  (i) => marked.contains(i.form['id']),
                                )) {
                                  s.deleteForm(i);
                                }
                                marked.clear();
                                await save(s);
                              }
                            }),
                      child: const Text('删除'),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: all.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('本地角色库为空', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: busy ? null : () => run(() => edit(s)),
                          icon: const Icon(Icons.person_add_alt, size: 18),
                          label: const Text('创建第一个角色'),
                        ),
                      ]),
                    )
                  : LayoutBuilder(
                builder: (_, box) => box.maxWidth >= 650
                    ? Row(
                        children: [
                          SizedBox(
                            width: min(320.0, box.maxWidth * .35),
                            child: list(),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(child: detail),
                        ],
                      )
                    : Column(
                        children: [
                          SizedBox(height: box.maxHeight * .35, child: list()),
                          const Divider(height: 1),
                          Expanded(child: detail),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
    },
    );
  }
  Widget art(dynamic path, {int? cache}) => path is String && path.isNotEmpty
      ? Image.file(
          File(path),
          fit: BoxFit.contain,
          cacheWidth: cache,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        )
      : const Icon(Icons.portrait_outlined, size: 32);
  Widget detailCard(ManagedCatalog s, OcItem item, bool fav) {
    final f = item.form, c = item.character;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                f['name'],
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton(
              tooltip: '切换收藏',
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final id = favId(s, item);
                      await ref.read(ocFavoritesProvider.notifier).toggle(id);
                      f['isFavorite'] = !fav;
                      await save(s);
                    }),
              icon: Icon(fav ? Icons.star_rounded : Icons.star_border_rounded),
            ),
          ],
        ),
        Text(
          [
            c['name'],
            c['owner'],
            s.categoryName(f['categoryId'] ?? rootCategory),
          ].whereType<String>().where((e) => e.isNotEmpty).join('  ·  '),
        ),
        Card(
          child: SizedBox(
            height: 210,
            child: art(f['originalImage'] ?? f['image'], cache: 480),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.tonalIcon(
              onPressed: busy
                  ? null
                  : () => run(() => portrait(s, item, 'draw')),
              icon: const Icon(Icons.auto_awesome),
              label: Text(f['image'] == null ? '绘制缩略图' : '重新绘制缩略图'),
            ),
            PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (v) => run(() => portrait(s, item, v)),
              itemBuilder: (_) => [
                for (final p in [
                  ('file', '从文件选择'),
                  ('gallery', '从图库选择'),
                  ('history', '从历史选择'),
                  if (f['image'] != null) ...[
                    ('export', '导出原始立绘 PNG'),
                    ('crop', '调整裁切'),
                    ('reset', '恢复完整立绘'),
                    ('remove', '移除缩略图'),
                  ],
                ])
                  PopupMenuItem(value: p.$1, child: Text(p.$2)),
              ],
              child: const Chip(
                avatar: Icon(Icons.image_outlined),
                label: Text('缩略图操作'),
              ),
            ),
          ],
        ),
        const Divider(),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: busy ? null : () => run(() => edit(s, current: item)),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑资料'),
            ),
            TextButton.icon(
              onPressed: busy ? null : () => run(() => edit(s, parent: c)),
              icon: const Icon(Icons.add),
              label: const Text('添加形态'),
            ),
            PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (v) => run(() async {
                if (v == 'move') {
                  await move(s, {f['id']});
                  return;
                }
                if (v == 'delete') {
                  if (await confirm('删除形态', f['name'] + ' 将从本地角色库移除。')) {
                    s.deleteForm(item);
                    await save(s);
                  }
                  return;
                }
                final ordered = s.items.toList()
                  ..sort(
                    (a, b) => ((a.form['sortOrder'] ?? 0) as num).compareTo(
                      b.form['sortOrder'] ?? 0,
                    ),
                  );
                final i = ordered.indexWhere((e) => e.form['id'] == f['id']);
                final next = (i + (v == 'up' ? -1 : 1)).clamp(
                  0,
                  ordered.length - 1,
                );
                ordered.insert(next, ordered.removeAt(i));
                for (final (n, e) in ordered.indexed) {
                  e.form['sortOrder'] = n;
                }
                await save(s);
              }),
              itemBuilder: (_) => [
                for (final p in [
                  ('move', '移入分类'),
                  ('up', '排序上移'),
                  ('down', '排序下移'),
                  ('delete', '删除形态'),
                ])
                  PopupMenuItem(value: p.$1, child: Text(p.$2)),
              ],
            ),
          ],
        ),
        if ((f['tags'] as List? ?? []).isNotEmpty)
          Wrap(
            spacing: 5,
            children: [for (final t in f['tags']) Chip(label: Text(t))],
          ),
        for (final p in [('正面角色词', 'prompt'), ('负面角色词', 'negativePrompt')]) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  p.$1,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: '复制${p.$1}',
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: f[p.$2] ?? '')),
                icon: const Icon(Icons.copy_outlined, size: 17),
              ),
            ],
          ),
          SelectableText((f[p.$2] ?? '').isEmpty ? '未设置' : f[p.$2]),
        ],
      ],
    );
  }
}

class _OcFields extends StatefulWidget {
  const _OcFields(this.title, this.values, this.must, this.long);
  final String title;
  final Map<String, String> values;
  final Set<String> must, long;
  @override
  State<_OcFields> createState() => _FieldsState();
}

class _FieldsState extends State<_OcFields> {
  final key = GlobalKey<FormState>();
  late final editors = widget.values.map(
    (k, v) => MapEntry(k, TextEditingController(text: v)),
  );
  @override
  void dispose() {
    for (final c in editors.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 540,
      child: Form(
        key: key,
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final e in editors.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: TextFormField(
                    controller: e.value,
                    minLines: widget.long.contains(e.key) ? 2 : 1,
                    maxLines: widget.long.contains(e.key) ? 6 : 1,
                    decoration: InputDecoration(
                      labelText: e.key,
                      border: const OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        widget.must.contains(e.key) && v!.trim().isEmpty
                        ? '请填写${e.key}'
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (key.currentState!.validate()) {
            Navigator.pop(
              context,
              editors.map((k, c) => MapEntry(k, c.text.trim())),
            );
          }
        },
        child: const Text('保存'),
      ),
    ],
  );
}

class _Crop extends StatefulWidget {
  const _Crop(this.f);
  final OcRow f;
  @override
  State<_Crop> createState() => _CropState();
}

class _CropState extends State<_Crop> {
  late double x = (widget.f['thumbnailOffsetX'] ?? 0).toDouble(),
      y = (widget.f['thumbnailOffsetY'] ?? 0).toDouble(),
      zoom = (widget.f['thumbnailScale'] ?? 1).toDouble();
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('调整缩略图裁切'),
    content: SizedBox(
      width: 450,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 2.5,
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (_, box) => OverflowBox(
                    minWidth: box.maxWidth * zoom,
                    maxWidth: box.maxWidth * zoom,
                    minHeight: box.maxHeight * zoom,
                    maxHeight: box.maxHeight * zoom,
                    alignment: Alignment(x, y),
                    child: Image.file(
                      File(widget.f['originalImage']),
                      width: box.maxWidth * zoom,
                      height: box.maxHeight * zoom,
                      fit: BoxFit.cover,
                      alignment: Alignment(x, y),
                    ),
                  ),
                ),
              ),
            ),
            for (final t in ['横向', '纵向', '缩放'])
              Row(
                children: [
                  Text(t),
                  Expanded(
                    child: Slider(
                      min: t == '缩放' ? 1 : -1,
                      max: t == '缩放' ? 3 : 1,
                      value: t == '横向'
                          ? x
                          : t == '纵向'
                          ? y
                          : zoom,
                      onChanged: (v) => setState(() {
                        if (t == '横向') {
                          x = v;
                        } else if (t == '纵向') {
                          y = v;
                        } else {
                          zoom = v;
                        }
                      }),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (x, y, zoom)),
        child: const Text('应用裁切'),
      ),
    ],
  );
}
