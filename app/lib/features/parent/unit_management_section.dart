import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/content/learning_unit.dart';
import '../../core/content/lesson_planner.dart';
import '../../core/learning/learning_repository.dart';

/// Mục bật/tắt từng Unit theo lớp trong khu vực phụ huynh.
class UnitManagementSection extends StatefulWidget {
  const UnitManagementSection({
    super.key,
    required this.repository,
    this.refreshVersion = 0,
  });

  final LearningRepository? repository;
  final int refreshVersion;

  @override
  State<UnitManagementSection> createState() => _UnitManagementSectionState();
}

class _UnitManagementSectionState extends State<UnitManagementSection> {
  bool _loading = false;
  bool _saving = false;
  List<LearningUnit> _units = const [];
  Set<String> _draftDisabled = <String>{};
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadUnits());
  }

  @override
  void didUpdateWidget(covariant UnitManagementSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository ||
        oldWidget.refreshVersion != widget.refreshVersion) {
      unawaited(_loadUnits());
    }
  }

  Future<void> _loadUnits() async {
    final repo = widget.repository;
    if (repo == null) return;
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }
    try {
      if (!repo.isInitialized) {
        await repo.initialize();
      }
      if (!mounted) return;
      setState(() {
        _units = repo.allUnits;
        _draftDisabled = Set<String>.from(repo.disabledUnitIds);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _isError = true;
        _statusMessage = 'Không tải được danh sách Unit.';
      });
    }
  }

  Map<int, List<LearningUnit>> _groupByGrade() {
    final grouped = <int, List<LearningUnit>>{};
    for (final unit in _units) {
      grouped.putIfAbsent(unit.grade, () => <LearningUnit>[]).add(unit);
    }
    return grouped;
  }

  int _enabledWordsInGrade(List<LearningUnit> units) {
    var total = 0;
    for (final u in units) {
      if (!_draftDisabled.contains(u.id)) {
        total += u.items.length;
      }
    }
    return total;
  }

  void _setUnitEnabled(String unitId, bool enabled) {
    setState(() {
      if (enabled) {
        _draftDisabled.remove(unitId);
      } else {
        _draftDisabled.add(unitId);
      }
      _statusMessage = null;
    });
  }

  void _setGradeAll(List<LearningUnit> gradeUnits, bool enabled) {
    setState(() {
      for (final u in gradeUnits) {
        if (enabled) {
          _draftDisabled.remove(u.id);
        } else {
          _draftDisabled.add(u.id);
        }
      }
      _statusMessage = null;
    });
  }

  Future<void> _save() async {
    final repo = widget.repository;
    if (repo == null || _saving) return;

    final grouped = _groupByGrade();
    final grades = grouped.keys.toList()..sort();

    // Kiểm tra lớp còn 1–5 từ đang bật -> chặn lưu.
    for (final grade in grades) {
      final enabledWords = _enabledWordsInGrade(grouped[grade]!);
      if (enabledWords > 0 && enabledWords < LessonPlanner.minLessonSize) {
        setState(() {
          _isError = true;
          _statusMessage =
              'Lớp $grade: Cần ít nhất 6 từ (hiện chỉ bật $enabledWords từ).';
        });
        return;
      }
    }

    // Nếu tắt hết mọi lớp -> hỏi xác nhận trước khi lưu.
    final totalEnabledWords = grades.fold<int>(
      0,
      (sum, g) => sum + _enabledWordsInGrade(grouped[g]!),
    );
    if (_units.isNotEmpty && totalEnabledWords == 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Tắt tất cả các lớp?'),
          content: const Text(
            'Bạn đang tắt toàn bộ Unit ở mọi lớp. Bé sẽ không có bài học nào '
            'cho tới khi bạn bật lại ít nhất một Unit.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              key: const Key('confirm_disable_all_units_btn'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Xác nhận tắt'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _saving = true;
      _statusMessage = null;
    });

    try {
      await repo.setDisabledUnitIds(_draftDisabled);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _isError = false;
        _statusMessage = 'Đã lưu cài đặt bật/tắt Unit.';
      });
    } on UnitToggleValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _isError = true;
        _statusMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _isError = true;
        _statusMessage = 'Không lưu được cài đặt Unit.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (widget.repository == null) {
      return const SizedBox.shrink();
    }

    final grouped = _groupByGrade();
    final grades = grouped.keys.toList()..sort();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Bật / tắt Unit theo lớp',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Unit bị tắt không xuất hiện trong bài học hay sổ câu sai; '
              'tiến độ ôn tập được giữ nguyên khi bật lại.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (grades.isEmpty)
              Text(
                'Chưa có Unit nào trong máy.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              for (final grade in grades) ...[
                _buildGradeTile(context, grade, grouped[grade]!),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMessage!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _isError ? colorScheme.error : colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('unit_toggles_save_btn'),
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Lưu cài đặt Unit'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGradeTile(
    BuildContext context,
    int grade,
    List<LearningUnit> units,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final enabledWords = _enabledWordsInGrade(units);
    final enabledUnitsCount = units
        .where((u) => !_draftDisabled.contains(u.id))
        .length;
    final tooFewWords =
        enabledWords > 0 && enabledWords < LessonPlanner.minLessonSize;

    return ExpansionTile(
      key: Key('parent_grade_tile_$grade'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        'Lớp $grade',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: Text(
        tooFewWords
            ? '$enabledUnitsCount/${units.length} Unit • $enabledWords từ — Cần ít nhất 6 từ'
            : '$enabledUnitsCount/${units.length} Unit • $enabledWords từ đang bật',
        style: theme.textTheme.bodySmall?.copyWith(
          color: tooFewWords ? colorScheme.error : colorScheme.onSurfaceVariant,
          fontWeight: tooFewWords ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                key: Key('grade_${grade}_enable_all'),
                onPressed: () => _setGradeAll(units, true),
                child: const Text('Bật tất cả'),
              ),
              OutlinedButton(
                key: Key('grade_${grade}_disable_all'),
                onPressed: () => _setGradeAll(units, false),
                child: const Text('Tắt tất cả'),
              ),
            ],
          ),
        ),
        for (final unit in units)
          SwitchListTile(
            key: Key('unit_switch_${unit.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text('Unit ${unit.unitNumber}: ${unit.title}'),
            subtitle: Text('${unit.items.length} từ • ${unit.bookName}'),
            value: !_draftDisabled.contains(unit.id),
            onChanged: (val) => _setUnitEnabled(unit.id, val),
          ),
      ],
    );
  }
}
