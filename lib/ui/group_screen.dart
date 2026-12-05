import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:math';

import 'package:provider/provider.dart';

import '../core/hash_chain.dart';
import '../core/models.dart';
import '../state/vault_controller.dart';
import 'master_unlock_screen.dart';

/// 已打开的账密组：查看/新增/编辑账密，以及本组痕迹
class GroupScreen extends StatelessWidget {
  const GroupScreen({super.key, required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final opened = controller.openedOf(groupId);
    if (opened == null) {
      return const Scaffold(body: Center(child: Text('该账密组已锁定')));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(opened.group.name),
        actions: [
          IconButton(
            tooltip: '重新锁定此组',
            icon: const Icon(Icons.lock_reset),
            onPressed: () {
              controller.closeGroup(groupId);
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('添加账密'),
        onPressed: () => _editItem(context, controller, opened, null),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _TraceCard(record: opened.record),
          const SizedBox(height: 12),
          if (opened.items.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Text('暂无账密，点右下角添加。', textAlign: TextAlign.center),
            ),
          for (final item in opened.items) _ItemTile(item: item, onEdit: () => _editItem(context, controller, opened, item)),
        ],
      ),
    );
  }

  Future<void> _editItem(
      BuildContext context, VaultController controller, OpenedGroup opened, CredentialItem? item) async {
    final saved = await Navigator.of(context).push<CredentialItem>(MaterialPageRoute(
        builder: (_) => _ItemEditor(item: item)));
    if (saved == null) return;
    final items = List<CredentialItem>.of(opened.items);
    final idx = items.indexWhere((i) => i.id == saved.id);
    if (idx >= 0) {
      items[idx] = saved;
    } else {
      items.add(saved);
    }
    await controller.saveItems(opened, items);
  }
}

class _TraceCard extends StatelessWidget {
  const _TraceCard({required this.record});
  final ChainRecord record;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final l = record.time.toLocal();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.fact_check, size: 18, color: VaultChainSeed.color),
          const SizedBox(width: 8),
          Text('本次打开痕迹  ${l.year}-${_two(l.month)}-${_two(l.day)} ${_two(l.hour)}:${_two(l.minute)}',
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(height: 6),
        SelectableText('哈希  ${record.hash}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
        SelectableText('嵌入上次哈希片段  ${record.prevSegment}',
            style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: c.onSurfaceVariant)),
        Text('通过因子  ${record.factorCodes.join(' · ')}',
            style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}

class _ItemTile extends StatefulWidget {
  const _ItemTile({required this.item, required this.onEdit});
  final CredentialItem item;
  final VoidCallback onEdit;

  @override
  State<_ItemTile> createState() => _ItemTileState();
}

class _ItemTileState extends State<_ItemTile> {
  bool _show = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(item.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
            IconButton(
              tooltip: '显示/隐藏密码',
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility, size: 20),
              onPressed: () => setState(() => _show = !_show),
            ),
            IconButton(tooltip: '编辑', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: widget.onEdit),
          ]),
          if (item.uri.isNotEmpty) Text(item.uri, style: Theme.of(context).textTheme.bodySmall),
          if (item.username.isNotEmpty) _copyRow(context, '账号', item.username, item.username),
          if (item.password.isNotEmpty)
            _copyRow(context, '密码', _show ? item.password : '••••••••', item.password),
          if (item.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(item.note)),
        ]),
      ),
    );
  }

  Widget _copyRow(BuildContext context, String label, String shown, String copyValue) {
    return Row(children: [
      SizedBox(width: 44, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      Expanded(child: SelectableText(shown, style: const TextStyle(fontFamily: 'monospace'))),
      IconButton(
        tooltip: '复制',
        icon: const Icon(Icons.copy, size: 18),
        onPressed: () {
          Clipboard.setData(ClipboardData(text: copyValue));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
        },
      ),
    ]);
  }
}

class _ItemEditor extends StatefulWidget {
  const _ItemEditor({this.item});
  final CredentialItem? item;

  @override
  State<_ItemEditor> createState() => _ItemEditorState();
}

class _ItemEditorState extends State<_ItemEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _uri;
  late final TextEditingController _note;

  @override
  void initState() {
    super.initState();
    final i = widget.item;
    _title = TextEditingController(text: i?.title ?? '');
    _username = TextEditingController(text: i?.username ?? '');
    _password = TextEditingController(text: i?.password ?? '');
    _uri = TextEditingController(text: i?.uri ?? '');
    _note = TextEditingController(text: i?.note ?? '');
  }

  @override
  void dispose() {
    for (final c in [_title, _username, _password, _uri, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.item != null;
    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? '编辑账密' : '添加账密')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(labelText: '名称 *', border: OutlineInputBorder()),
              validator: (v) => (v == null || v.trim().isEmpty) ? '必填' : null,
            ),
            _gap,
            TextFormField(
              controller: _username,
              decoration: const InputDecoration(labelText: '账号', border: OutlineInputBorder()),
            ),
            _gap,
            TextFormField(
              controller: _password,
              decoration: InputDecoration(
                labelText: '密码',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.auto_awesome),
                  tooltip: '生成随机强密码',
                  onPressed: () => _password.text = _genPassword(),
                ),
              ),
            ),
            _gap,
            TextFormField(
              controller: _uri,
              decoration: const InputDecoration(labelText: '网址 / 应用', border: OutlineInputBorder()),
            ),
            _gap,
            TextFormField(
              controller: _note,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '备注', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                final base = widget.item ?? CredentialItem(
                    id: DateTime.now().microsecondsSinceEpoch.toRadixString(16), title: '');
                Navigator.pop(
                    context,
                    base.copyWith(
                      title: _title.text.trim(),
                      username: _username.text.trim(),
                      password: _password.text,
                      uri: _uri.text.trim(),
                      note: _note.text.trim(),
                    ));
              },
              child: const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Text('保存')),
            ),
          ],
        ),
      ),
    );
  }

  static const _gap = SizedBox(height: 12);

  static String _genPassword() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#\$%&*';
    final r = Random.secure();
    return List.generate(20, (_) => chars[r.nextInt(chars.length)]).join();
  }
}
