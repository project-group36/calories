import 'package:calorie_app/language.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// ⑥ 拍照（系統相機）→ ⑦ AI 辨識確認。
/// 品名、熱量、補充欄位都可以改；「更新評估」會帶著補充資訊重新請 AI 估算；「完成」才存檔。
/// 照片只送到後端辨識，不儲存。
class RecognizePage extends StatefulWidget {
  const RecognizePage({super.key});
  @override
  State<RecognizePage> createState() => _RecognizePageState();
}

class _EditableItem {
  _EditableItem(RecognizedItem i)
      : source = i.source,
        isDrink = i.isDrink,
        name = TextEditingController(text: i.name),
        kcal = TextEditingController(text: i.kcal.round().toString()),
        store = TextEditingController(text: i.store ?? ''),
        portion = TextEditingController(text: i.portion),
        sweetness = i.sweetness,
        ice = i.ice;
  final String source;
  final bool isDrink;
  final TextEditingController name, kcal, store, portion;
  String? sweetness, ice;
}

class _RecognizePageState extends State<RecognizePage> {
  static const sweetnessOptions = ['無糖', '微糖', '半糖', '少糖', '全糖'];
  static const iceOptions = ['去冰', '微冰', '少冰', '正常冰', '熱'];

  Uint8List? _image;
  bool _busy = false;
  String? _message;
  List<_EditableItem> _items = [];
  final _note = TextEditingController();
  final _kItem = GlobalKey();
  final _kActions = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _takePhoto());
  }

  Future<void> _takePhoto() async {
    // 768px：Gemini 以 768×768 為一格計 token，縮到一格內可省約 7 成圖片 token，辨識食物畫質也夠
    final file = await ImagePicker().pickImage(
        source: ImageSource.camera, maxWidth: 768, maxHeight: 768, imageQuality: 80);
    if (file == null) {
      if (mounted && _image == null) Navigator.of(context).pop(); // 沒拍就返回 ③，不存資料
      return;
    }
    final bytes = await file.readAsBytes();
    setState(() {
      _image = bytes;
      _items = [];
      _message = null;
    });
    await _run(refine: false);
  }

  Map<String, String> _hints() {
    if (_items.length != 1) return {'note': _note.text};
    final i = _items.first;
    return {
      'name': i.name.text,
      'store': i.store.text,
      'portion': i.portion.text,
      if (i.sweetness != null) 'sweetness': i.sweetness!,
      if (i.ice != null) 'ice': i.ice!,
      'note': _note.text,
    };
  }

  Future<void> _run({required bool refine}) async {
    setState(() => _busy = true);
    try {
      final r = await Api.instance.recognize(_image!, hints: refine ? _hints() : const {}, refine: refine);
      if (!mounted) return;
      setState(() {
        _message = r.isFood ? null : r.message;
        _items = r.items.map(_EditableItem.new).toList();
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _done() async {
    setState(() => _busy = true);
    try {
      for (final i in _items) {
        final kcal = double.tryParse(i.kcal.text);
        if (i.name.text.trim().isEmpty || kcal == null) throw ApiError(tr.msgCheckTheNameAnd);
        await Api.instance.addFood({
          'name': i.name.text.trim(),
          'kcal': kcal,
          'store': i.store.text.trim().isEmpty ? null : i.store.text.trim(),
          'portion': i.portion.text.trim().isEmpty ? null : i.portion.text.trim(),
          'sweetness': i.sweetness,
          'ice': i.ice,
          'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
          'source': i.source,
        });
      }
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst); // 完成後回首頁 ①
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return Scaffold(
      appBar: AppBar(title: Text(tr.msgScanResults)),
      body: img == null
          ? Center(child: Text(tr.msgOpeningCamera, style: TextStyle(color: context.appColors.muted)))
          : ListView(padding: const EdgeInsets.all(16), children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: AspectRatio(
                  aspectRatio: 4 / 3,
                  child: Image.memory(img, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(height: 14),
              if (_busy && _items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Text(tr.msgAiIsUpdatingEstimates, style: TextStyle(color: context.appColors.muted)),
                  ]),
                ),
              if (_busy && _items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(tr.msgScanningWithAi, style: TextStyle(color: context.appColors.muted)),
                  ]),
                ),
              if (_message != null)
                AppCard(color: context.appColors.redSoft, child: Text(_message!, style: TextStyle(color: context.appColors.red))),
              for (final i in _items) ..._itemCard(i),
              if (_items.isNotEmpty) ...[
                _field(tr.msgNotes, _note, hint: tr.msgEGSkinRemoved),
                const SizedBox(height: 16),
                Row(key: _kActions, children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run(refine: true),
                      icon: const Icon(Icons.refresh),
                      label: Text(tr.msgRecalculate),
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: const StadiumBorder()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: FilledButton(onPressed: _busy ? null : _done, child: Text(tr.msgFinish))),
                ]),
              ],
              const SizedBox(height: 8),
              TextButton.icon(onPressed: _busy ? null : _takePhoto, icon: const Icon(Icons.photo_camera), label: Text(tr.msgRetake)),
            ]),
    );
  }

  List<Widget> _itemCard(_EditableItem i) => [
        AppCard(
          key: identical(i, _items.first) ? _kItem : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Chip(label: Text(i.isDrink ? tr.msgDrink : tr.msgMeal), visualDensity: VisualDensity.compact),
              const SizedBox(width: 6),
              Chip(label: Text(i.source == 'campus_db' ? tr.msgCampusDatabase : i.source == 'label' ? tr.msgNutritionLabel : tr.msgAiEstimate),
                  visualDensity: VisualDensity.compact),
            ]),
            TextField(
              controller: i.name,
              enabled: !_busy,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none,
                  suffixIcon: Icon(Icons.edit, size: 16)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: context.appColors.limeSoft, borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Text(tr.msgTotalCalories, style: TextStyle(fontWeight: FontWeight.w700)),
                Expanded(
                  child: TextField(
                    controller: i.kcal,
                    enabled: !_busy,
                    textAlign: TextAlign.right,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    decoration: const InputDecoration(filled: false, border: InputBorder.none, enabledBorder: InputBorder.none),
                  ),
                ),
                const Text(' kcal'),
              ]),
            ),
            const SizedBox(height: 10),
            _field(tr.msgStore, i.store),
            _field(tr.msgPortion, i.portion),
            if (i.isDrink) ...[
              _chips(tr.msgSugar, sweetnessOptions, i.sweetness, (v) => setState(() => i.sweetness = v)),
              _chips(tr.msgIce, iceOptions, i.ice, (v) => setState(() => i.ice = v)),
            ],
          ]),
        ),
        const SizedBox(height: 10),
      ];

  Widget _field(String label, TextEditingController c, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: TextField(controller: c, enabled: !_busy, decoration: InputDecoration(labelText: label, hintText: hint, isDense: true)),
      );

  Widget _chips(String label, List<String> options, String? value, ValueChanged<String?> onChanged) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [
          SizedBox(width: 40, child: Text(label, style: TextStyle(color: context.appColors.muted))),
          Expanded(
            // AI 評估中：整排變灰、完全不接受點擊
            child: IgnorePointer(
              ignoring: _busy,
              child: Wrap(spacing: 4, children: [
                for (final o in options)
                  ChoiceChip(
                    label: Text(switch (o) {
                      '無糖' => tr.msgNoSugar,
                      '微糖' => tr.msgExtraLight,
                      '半糖' => tr.msgHalf,
                      '少糖' => tr.msgLess,
                      '全糖' => tr.msgRegular,
                      '去冰' => tr.msgNoIce,
                      '微冰' => tr.msgExtraLightIce,
                      '少冰' => tr.msgLessIce,
                      '正常冰' => tr.msgRegularIce,
                      '熱' => tr.msgHot,
                      _ => o,
                    }),
                    selected: value == o,
                    visualDensity: VisualDensity.compact,
                    showCheckmark: !_busy,
                    labelStyle: _busy ? TextStyle(color: context.appColors.muted) : null,
                    disabledColor: context.appColors.soft,
                    selectedColor: _busy ? context.appColors.soft : null,
                    side: _busy ? BorderSide(color: context.appColors.line) : null,
                    onSelected: _busy ? null : (sel) => onChanged(sel ? o : null),
                  ),
              ]),
            ),
          ),
        ]),
      );
}
