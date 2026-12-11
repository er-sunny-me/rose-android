import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/vision_snapshot.dart';
import '../../state/agent_controller.dart';

/// Vision snapshot (Update 8): "Rose ki Aankhein".
///
/// Snapshot-first: preview frames stay on the phone, one captured
/// photo goes to Gemini per request, the answer comes back redacted
/// and spoken. Screen text summary works fully offline.
class VisionScreen extends StatefulWidget {
  final AgentController controller;

  const VisionScreen({super.key, required this.controller});

  @override
  State<VisionScreen> createState() => _VisionScreenState();
}

class _VisionScreenState extends State<VisionScreen> {
  VisionMode _mode = VisionMode.describe;
  VisionLanguage _language = VisionLanguage.hinglish;
  final TextEditingController _question = TextEditingController();
  Uint8List? _photo;
  String _photoSource = 'camera';
  VisionResultText? _result;
  String? _error;
  bool _working = false;

  AgentController get c => widget.controller;

  @override
  void dispose() {
    _question.dispose();
    // Leaving the screen always stops the preview camera.
    c.stopVisionPreview();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _togglePreview() async {
    if (c.visionPreviewActive) {
      await c.stopVisionPreview();
      return;
    }
    final res = await c.startVisionPreview();
    if (res['ok'] != true) {
      _snack(res['error']?.toString() ?? 'Camera did not open.');
    }
  }

  Future<void> _capture() async {
    final bytes = await c.captureVisionPhoto();
    if (bytes == null || bytes.isEmpty) {
      _snack('No photo received. Check the camera permission.');
      return;
    }
    setState(() {
      _photo = bytes;
      _photoSource = 'camera';
      _result = null;
      _error = null;
    });
  }

  Future<void> _pickGallery() async {
    final bytes = await c.pickVisionPhoto();
    if (bytes == null || bytes.isEmpty) return;
    setState(() {
      _photo = bytes;
      _photoSource = 'gallery';
      _result = null;
      _error = null;
    });
  }

  Future<void> _analyze() async {
    final photo = _photo;
    if (photo == null) {
      _snack('Take a photo first or choose one from the gallery.');
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await c.analyzeVisionPhoto(
        jpegBytes: photo,
        mode: _mode == VisionMode.screen ? VisionMode.describe : _mode,
        language: _language,
        question: _question.text,
        source: _photoSource,
      );
      if (!mounted) return;
      setState(() => _result = result);
      await c.speakOffline(result.spokenText);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _screenText() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final text = await c.visionScreenTextSummary(query: _question.text);
      if (!mounted) return;
      setState(() => _result = VisionRedaction.parse(text));
      await c.speakOffline(text);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _screenPhoto() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final result = await c.analyzeScreenPhoto(
        language: _language,
        question: _question.text,
      );
      if (!mounted) return;
      setState(() => _result = result);
      await c.speakOffline(result.spokenText);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _saveToMemory() async {
    final entry = c.visionHistory.isEmpty ? null : c.visionHistory.first;
    if (entry == null || _result == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save to memory?'),
        content: Text(entry.resultText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await c.saveVisionResultToMemory(entry);
      _snack('Saved to memory.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Rose Vision'),
        backgroundColor: const Color(0xFF0F1524),
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final frame = c.lastCameraFrame;
          final previewOn = c.visionPreviewActive;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Show the camera and Rose will explain it. One photo, '
                'one answer — no live stream, and the photo is not saved.',
                style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final mode in VisionMode.values)
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: _mode == mode,
                      onSelected: (_) => setState(() => _mode = mode),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Answer language: '),
                  const SizedBox(width: 8),
                  DropdownButton<VisionLanguage>(
                    value: _language,
                    items: [
                      for (final lang in VisionLanguage.values)
                        DropdownMenuItem(value: lang, child: Text(lang.label)),
                    ],
                    onChanged: (v) =>
                        setState(() => _language = v ?? _language),
                  ),
                ],
              ),
              TextField(
                controller: _question,
                decoration: const InputDecoration(
                  labelText: 'Specific question (optional)',
                  hintText: 'For example: how much money is written?',
                ),
              ),
              const SizedBox(height: 12),
              if (_mode == VisionMode.document)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A1A12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFB45309)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFF59E0B),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          VisionPrompts.sensitiveWarning,
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_mode == VisionMode.document) const SizedBox(height: 12),
              // Preview / captured photo
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  height: 260,
                  color: const Color(0xFF131A2B),
                  child: _photo != null
                      ? Image.memory(_photo!, fit: BoxFit.cover)
                      : previewOn && frame != null
                      ? Image.memory(
                          frame,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        )
                      : const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.photo_camera_rounded,
                                size: 44,
                                color: Color(0xFF64748B),
                              ),
                              SizedBox(height: 8),
                              Text(
                                'Camera is off — turn the preview ON\n'
                                'or choose a photo from the gallery',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              if (_photo != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Photo ready: ${VisionImageBudget.describe(_photo!)} '
                    '($_photoSource) — only this photo will be sent.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _working ? null : _togglePreview,
                    icon: Icon(
                      previewOn
                          ? Icons.videocam_off_rounded
                          : Icons.videocam_rounded,
                    ),
                    label: Text(previewOn ? 'Preview OFF' : 'Preview ON'),
                  ),
                  FilledButton.icon(
                    onPressed: _working ? null : _capture,
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: const Text('Take photo'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _working ? null : _pickGallery,
                    icon: const Icon(Icons.photo_library_rounded),
                    label: const Text('From gallery'),
                  ),
                  if (_photo != null)
                    OutlinedButton.icon(
                      onPressed: _working
                          ? null
                          : () => setState(() {
                              _photo = null;
                              _result = null;
                            }),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Remove photo'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _working || _photo == null ? null : _analyze,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: Text(
                  _working ? 'Looking...' : '${_mode.label} — answer',
                ),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const Text(
                'Screen vision',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'I read screen text offline (free, without a '
                'screenshot). Type a name in the question box and I will tell you '
                'where it is on screen. If you need a photo, use the screenshot '
                'button — that also runs only when you tap it.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _working ? null : _screenText,
                    icon: const Icon(Icons.text_snippet_rounded),
                    label: const Text('Read screen text (offline)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _working ? null : _screenPhoto,
                    icon: const Icon(Icons.screenshot_monitor_rounded),
                    label: const Text('Read screen photo'),
                  ),
                ],
              ),
              if (c.visionStatus != null) ...[
                const SizedBox(height: 10),
                Text(
                  c.visionStatus!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFF59E0B),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A1215),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF7F1D1D)),
                  ),
                  child: Text(_error!, style: const TextStyle(fontSize: 13)),
                ),
              ],
              if (_result != null) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131A2B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF283548)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.visibility_rounded,
                            color: Color(0xFF38BDF8),
                          ),
                          SizedBox(width: 8),
                          Text(
                            'What Rose saw',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SelectableText(_result!.text),
                      if (_result!.redactedSecrets > 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Sensitive numbers masked: ${_result!.redactedSecrets}.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFF59E0B),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () =>
                                c.speakOffline(_result!.spokenText),
                            icon: const Icon(Icons.volume_up_rounded),
                            label: const Text('Read aloud'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: _result!.text),
                              );
                              _snack('Answer copied.');
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: const Text('Copy'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _saveToMemory,
                            icon: const Icon(Icons.bookmark_add_rounded),
                            label: const Text('Save to memory'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              final entry = c.visionHistory.isEmpty
                                  ? null
                                  : c.visionHistory.first;
                              if (entry == null) return;
                              _snack(await c.saveVisionResultToInbox(entry));
                            },
                            icon: const Icon(Icons.send_to_mobile_rounded),
                            label: const Text('Send to PC inbox'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Previous answers (text only, no photos)',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (c.visionHistory.isNotEmpty)
                    TextButton(
                      onPressed: c.clearVisionHistory,
                      child: const Text('Clear all'),
                    ),
                ],
              ),
              if (c.visionHistory.isEmpty)
                const Text(
                  'No vision answers yet.',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                ),
              for (final entry in c.visionHistory)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.image_search_rounded),
                  title: Text(
                    '${entry.mode.label} • ${entry.source}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    entry.resultText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: 'Delete this answer',
                    onPressed: () => c.deleteVisionHistoryEntry(entry.id),
                  ),
                  onTap: () => setState(
                    () => _result = VisionRedaction.parse(entry.resultText),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
