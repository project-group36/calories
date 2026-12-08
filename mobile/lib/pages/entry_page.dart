import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../onboarding.dart';
import '../theme.dart';
import '../widgets.dart';
import 'recognize_page.dart';
import 'sport_page.dart';

/// ③ 攝取熱量輸入、④ 消耗熱量輸入。左右滑動切換，共用數字鍵盤。
/// 從首頁點明細進來時 [editing] 帶入原資料，按 OK 會修改而不是新增。
class EntryPage extends StatefulWidget {
  const EntryPage({super.key, required this.initialTab, this.editing, this.tour = false});
  final int initialTab; // 0 攝取、1 消耗
  final Entry? editing;
  /// 新手教學模式：介紹完就自動回首頁。
  final bool tour;
  @override
  State<EntryPage> createState() => _EntryPageState();
}

class _EntryPageState extends State<EntryPage> {
  late final PageController _pages = PageController(initialPage: widget.initialTab);
  late int _tab = widget.initialTab;
  final _name = TextEditingController();
  final _nameFocus = FocusNode(); // 打品名時收起自製數字鍵盤，只留系統鍵盤
  String _amount = '';
  Summary? _summary;
  Entry? _editing;
  bool _busy = false;
  final _kTabs = GlobalKey();
  final _kList = GlobalKey();
  final _kInput = GlobalKey();
  final _kPad = GlobalKey();

  @override
  void initState() {
    super.initState();
    _startEdit(widget.editing);
    _load();
    // 品名輸入框取得/失去焦點時，切換數字鍵盤的顯示
    _nameFocus.addListener(() => setState(() {}));
    if (widget.tour) {
      startPageTour(this, () => [
            TourPart([
            TourStep(target: _kTabs, title: '攝取／消耗', body: '切換要記錄吃的東西還是運動消耗，也可以左右滑動畫面切換。'),
            TourStep(target: _kList, title: '今天的紀錄', body: '列出今天這一類的紀錄。點一下帶進下方修改，向左滑可以刪除。'),
            TourStep(target: _kInput, title: '輸入名稱和熱量', body: '先打品名，再用鍵盤輸入大卡數，按 OK 存進明細。'),
            TourStep(target: _kPad, title: '快捷鍵', body: '鍵盤左下角在「攝取」是拍照、在「消耗」是去運動。'),
            ]),
          ]);
    }
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _pages.dispose();
    _name.dispose();
    super.dispose();
  }

  void _startEdit(Entry? e) {
    _editing = e;
    _name.text = e?.name ?? '';
    _amount = e == null ? '' : e.kcal.abs().round().toString();
  }

  Future<void> _load() async {
    try {
      final s = await Api.instance.today();
      if (mounted) setState(() => _summary = s);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _onKey(String k) => setState(() {
        if (k == 'ac') {
          _amount = '';
        } else if (k == 'del') {
          if (_amount.isNotEmpty) _amount = _amount.substring(0, _amount.length - 1);
        } else if (k == '.') {
          if (!_amount.contains('.')) _amount = _amount.isEmpty ? '0.' : '$_amount.';
        } else if (_amount.length < 6) {
          _amount = _amount == '0' ? k : '$_amount$k';
        }
      });

  Future<void> _ok() async {
    final kcal = double.tryParse(_amount);
    final name = _name.text.trim();
    if (name.isEmpty || kcal == null) {
      showError(context, '請填寫品名和大卡數');
      return;
    }
    setState(() => _busy = true);
    try {
      final e = _editing;
      if (_tab == 0) {
        e == null ? await Api.instance.addFood({'name': name, 'kcal': kcal}) : await Api.instance.updateFood(e.id, name, kcal);
      } else {
        e == null ? await Api.instance.addBurn(name, kcal) : await Api.instance.updateBurn(e.id, name, kcal);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switchTab(int i) {
    _pages.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: SizedBox(
          key: _kTabs,
          width: 190,
          child: Segmented(labels: const ['攝取', '消耗'], index: _tab, onChanged: _editing == null ? _switchTab : (_) {}),
        ),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            key: _kList,
            child: PageView(
              controller: _pages,
              physics: _editing == null ? null : const NeverScrollableScrollPhysics(),
              onPageChanged: (i) => setState(() => _tab = i),
              children: [_list(food: true), _list(food: false)],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(children: [
              _inputRow(),
              const SizedBox(height: 10),
              // 打品名時收起自製數字鍵盤（只留系統鍵盤），打完按「輸入數字」或系統鍵盤的完成切回來
              if (_nameFocus.hasFocus)
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    onPressed: () => _nameFocus.unfocus(),
                    icon: const Icon(Icons.keyboard_hide_outlined),
                    label: const Text('完成品名，輸入數字'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.ink,
                      minimumSize: const Size.fromHeight(56),
                      side: const BorderSide(color: AppColors.line),
                    ),
                  ),
                )
              else
                NumberPad(key: _kPad, onKey: _onKey, onOk: _busy ? () {} : _ok, leftKey: _leftKey()),
              const SizedBox(height: 10),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < 2; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _tab ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _tab ? AppColors.ink : const Color(0xFFCFD5C6),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _leftKey() {
    if (_tab == 0) {
      return _roundKey(AppColors.ink, const Icon(Icons.photo_camera_outlined, color: Colors.white), () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RecognizePage()));
        _load();
      });
    }
    return _roundKey(AppColors.redSoft, const Icon(Icons.directions_run, color: AppColors.red, semanticLabel: '去運動'),
        () async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SportPage()));
      _load();
    });
  }

  Widget _roundKey(Color bg, Widget child, VoidCallback onTap) => Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(borderRadius: BorderRadius.circular(14), onTap: _editing == null ? onTap : null, child: Center(child: child)),
      );

  Widget _inputRow() {
    final sign = _tab == 0 ? '+' : '−';
    final color = _tab == 0 ? AppColors.limeInk : AppColors.red;
    return Container(
      key: _kInput,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _editing == null ? const Color(0xFFCBD3BE) : AppColors.lime, width: 1.5),
      ),
      child: Row(children: [
        Icon(_editing == null ? Icons.add : Icons.edit, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _name,
            focusNode: _nameFocus,
            textInputAction: TextInputAction.done, // 系統鍵盤的「完成」→ 收起、切回數字鍵盤
            onSubmitted: (_) => _nameFocus.unfocus(),
            decoration: InputDecoration(
              hintText: _tab == 0 ? '品名（例：珍珠奶茶）' : '項目（例：羽球）',
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
        // 點數字區：收起系統鍵盤，切回自製數字鍵盤
        GestureDetector(
          onTap: () => _nameFocus.unfocus(),
          behavior: HitTestBehavior.opaque,
          child: Row(children: [
            Text('$sign${_amount.isEmpty ? '??' : _amount}',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
            Text(' kcal', style: TextStyle(fontSize: 11, color: color)),
          ]),
        ),
      ]),
    );
  }

  Widget _list({required bool food}) {
    final s = _summary;
    if (s == null) return const Center(child: CircularProgressIndicator());
    final entries = s.entries.where((e) => food ? e.kind == 'food' : e.kind != 'food').toList();
    return ListView(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [
      if (!food) ...[
        _autoRow(Icons.favorite_border, '基礎代謝', '自動累計', -s.bmr),
        _autoRow(Icons.directions_walk, '步行 ${s.steps} 步', '自動計算', -s.stepsKcal),
      ],
      for (final e in entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: EntryTile(
            entry: e,
            onTap: e.editable ? () => setState(() => _startEdit(e)) : null,
            onDelete: () async {
              await Api.instance.deleteEntry(e);
              if (_editing?.id == e.id) setState(() => _startEdit(null));
              await _load();
            },
          ),
        ),
      if (food && entries.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 24),
          child: Text('今天還沒有攝取紀錄', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
        ),
    ]);
  }

  Widget _autoRow(IconData icon, String name, String sub, double kcal) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            IconTile(icon, positive: false),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(sub, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
              ]),
            ),
            KcalText(kcal),
          ]),
        ),
      );
}
