import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('rustdesk/desktop_input_diagnostics');

String touchpadDiagnosticTitle(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'ru'
        ? 'Диагностика тачпада'
        : 'Touchpad diagnostics';

class TouchpadDiagnosticsPage extends StatefulWidget {
  const TouchpadDiagnosticsPage({super.key});

  @override
  State<TouchpadDiagnosticsPage> createState() => _TouchpadDiagnosticsPageState();
}

class _TouchpadDiagnosticsPageState extends State<TouchpadDiagnosticsPage> {
  Map<String, dynamic> _snapshot = const {};
  Timer? _timer;
  bool _busy = false;
  bool _refreshing = false;
  bool _ready = false;
  int _generation = 0;
  bool _unavailable = false;
  bool get _recording => _snapshot['recording'] == true;
  int get _eventCount => (_snapshot['totalEvents'] as num?)?.toInt() ?? 0;
  int get _dropped => (_snapshot['droppedEvents'] as num?)?.toInt() ?? 0;
  int get _elapsed => ((_snapshot['elapsedMs'] as num?)?.toInt() ?? 0) ~/ 1000;
  String get _preview => _snapshot['report'] as String? ?? '';

  String _t(String en, String ru) =>
      Localizations.localeOf(context).languageCode == 'ru' ? ru : en;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_recording) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    // Recording intentionally continues when leaving this page for a remote
    // session. The native buffer has a three-minute timeout.
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_busy || _refreshing) return;
    _refreshing = true;
    final generation = _generation;
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('snapshot');
      if (!mounted || _busy || generation != _generation) return;
      setState(() {
        _snapshot = result ?? const {};
        _ready = true;
        _unavailable = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _ready = true;
        _unavailable = true;
      });
    } finally {
      _refreshing = false;
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _command(String method) async {
    if (_busy || _unavailable) return;
    _generation++;
    setState(() => _busy = true);
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(method);
      if (!mounted) return;
      setState(() => _snapshot = result ?? const {});
    } catch (_) {
      if (mounted) {
        _message(_t('Unable to change recording state',
            'Не удалось изменить состояние записи'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    if (_eventCount > 0) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_t('Start a new recording?', 'Начать новую запись?')),
          content: Text(_t('The previous unsaved trace will be cleared.',
              'Предыдущий несохранённый журнал будет очищен.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_t('Cancel', 'Отмена')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('Start', 'Начать')),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    await _command('start');
  }

  Future<void> _export({required bool copy}) async {
    if (_busy || _recording || _eventCount == 0) return;
    setState(() => _busy = true);
    try {
      if (copy) {
        final text = await _channel.invokeMethod<String>('report');
        if (text == null) throw StateError('Missing diagnostic report');
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) _message(_t('Report copied', 'Журнал скопирован'));
      } else {
        final saved = await _channel.invokeMethod<bool>('save');
        if (saved == true && mounted) {
          _message(_t('Report saved', 'Журнал сохранён'));
        }
      }
    } catch (_) {
      if (mounted) {
        _message(_t('Unable to export report', 'Не удалось экспортировать журнал'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _ready && !_unavailable && !_busy;
    final status = _recording
        ? _t('Recording', 'Идёт запись')
        : _snapshot['reason'] == 'timeout'
            ? _t('Stopped automatically', 'Запись остановлена автоматически')
            : _t('Not recording', 'Запись выключена');

    return Scaffold(
      appBar: AppBar(title: Text(touchpadDiagnosticTitle(context))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              _t(
                'Record pointer-event metadata to investigate touchpad gestures. '
                'You can leave this page and test a remote session, then return to stop and export. '
                'Recording stops automatically after 3 minutes.',
                'Запишите события указателя для проверки жестов тачпада. '
                'Можно выйти из этого раздела, проверить удалённый рабочий стол, '
                'затем вернуться, остановить запись и сохранить журнал. '
                'Запись автоматически остановится через 3 минуты.',
              ),
            ),
            const SizedBox(height: 8),
            Text(_t(
              'Stored only in memory until you export. No coordinates, motion distances, '
              'keystrokes, device IDs, screen content or session data.',
              'Журнал хранится только в памяти до ручного экспорта. Без координат, '
              'расстояний движения, ввода с клавиатуры, ID устройств, экрана и данных подключения.',
            )),
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(_recording ? Icons.circle : Icons.circle_outlined,
                    color: _recording ? Colors.red : null, size: 16),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(_unavailable
                        ? _t('Diagnostics unavailable', 'Диагностика недоступна')
                        : _ready
                            ? status
                            : _t('Loading…', 'Загрузка…'))),
                Text('${_elapsed}s'),
              ],
            ),
            const SizedBox(height: 6),
            Text(_t('Events: $_eventCount · Dropped: $_dropped',
                'Событий: $_eventCount · Потеряно: $_dropped')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: enabled
                      ? (_recording ? () => _command('stop') : _start)
                      : null,
                  icon: Icon(_recording ? Icons.stop : Icons.fiber_manual_record),
                  label: Text(_recording
                      ? _t('Stop', 'Остановить')
                      : _t('Start recording', 'Начать запись')),
                ),
                OutlinedButton.icon(
                  onPressed: enabled && !_recording && _eventCount > 0
                      ? () => _export(copy: false)
                      : null,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_t('Save report', 'Сохранить журнал')),
                ),
                OutlinedButton.icon(
                  onPressed: enabled && !_recording && _eventCount > 0
                      ? () => _export(copy: true)
                      : null,
                  icon: const Icon(Icons.copy),
                  label: Text(_t('Copy', 'Копировать')),
                ),
                TextButton(
                  onPressed: enabled && !_recording && _eventCount > 0
                      ? () => _command('clear')
                      : null,
                  child: Text(_t('Clear', 'Очистить')),
                ),
                if (_unavailable)
                  TextButton(
                    onPressed: _busy ? null : _refresh,
                    child: Text(_t('Retry', 'Повторить')),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(_t('Recent events (full report is exported)',
                'Последние события (экспортируется весь сохранённый журнал)'),
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            if (_preview.isNotEmpty)
              Container(
                constraints: const BoxConstraints(minHeight: 100),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  _preview,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
