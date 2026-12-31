import 'package:flutter/material.dart';
import 'package:offibox/constants/offibox_window_ui.dart';
import 'package:offibox/constants/ui_constants.dart';
import 'package:offibox/data/formations_academie_parser.dart';
import 'package:offibox/models/search_result.dart';
import 'package:offibox/models/source_type.dart';
import 'package:offibox/utils/normalize.dart';

import 'academie_formation_badges.dart';

/// Panneau Academy : filtres Ville / thème (Nom) / Date / Type + sessions.
class AcademySearchPanel extends StatefulWidget {
  const AcademySearchPanel({
    super.key,
    required this.barWidth,
    required this.sessions,
    required this.onClose,
    required this.onOpenUrl,
    this.onPick,
  });

  final double barWidth;
  final List<SearchResult> sessions;
  final VoidCallback onClose;
  final void Function(String url) onOpenUrl;
  final void Function(SearchResult item)? onPick;

  @override
  State<AcademySearchPanel> createState() => _AcademySearchPanelState();
}

class _AcademySearchPanelState extends State<AcademySearchPanel> {
  static const BorderRadius _fieldRadius = BorderRadius.all(Radius.circular(8));

  List<SearchResult> _all = [];
  String? _ville;
  String? _theme;
  String? _date;
  String? _type;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _all = _academyOnly(widget.sessions);
    if (_all.isEmpty) {
      _loading = true;
      parseAcademieFormations().then((rows) {
        if (!mounted) return;
        setState(() {
          _all = rows;
          _loading = false;
        });
      });
    }
  }

  @override
  void didUpdateWidget(covariant AcademySearchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessions != widget.sessions && widget.sessions.isNotEmpty) {
      setState(() => _all = _academyOnly(widget.sessions));
    }
  }

  static List<SearchResult> _academyOnly(List<SearchResult> src) {
    return src.where((r) => r.source == SourceType.academieFormation).toList();
  }

  List<String> _unique(String Function(SearchResult r) pick) {
    final seen = <String>{};
    final out = <String>[];
    for (final r in _all) {
      final v = pick(r).trim();
      if (v.isEmpty) continue;
      if (seen.add(v)) out.add(v);
    }
    out.sort(
      (a, b) => normalizeText(a)
          .toLowerCase()
          .compareTo(normalizeText(b).toLowerCase()),
    );
    return out;
  }

  List<SearchResult> get _filtered {
    return _all.where((r) {
      if (_ville != null && r.laboratory.trim() != _ville) return false;
      if (_theme != null && r.label.trim() != _theme) return false;
      if (_date != null && (r.commentaire ?? '').trim() != _date) return false;
      if (_type != null && (r.groupLabel ?? '').trim() != _type) return false;
      return true;
    }).toList();
  }

  InputDecoration _fieldDecoration(String label) {
    return InputDecoration(
      labelText: label,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: _fieldRadius,
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: _fieldRadius,
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: _fieldRadius,
        borderSide: const BorderSide(color: OffiboxColors.primary, width: 1.4),
      ),
      labelStyle: const TextStyle(fontFamily: 'Spinnaker', fontSize: 12),
    );
  }

  Widget _dropdown({
    required String label,
    required String? value,
    required List<String> items,
    required void Function(String?) onChanged,
  }) {
    const allKey = '';
    final valid = value != null && items.contains(value) ? value : allKey;
    return SizedBox(
      width: 210,
      child: InputDecorator(
        decoration: _fieldDecoration(label),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            isDense: true,
            dropdownColor: Colors.white,
            menuMaxHeight: 280,
            value: valid,
            items: [
              const DropdownMenuItem<String>(
                value: allKey,
                child: Text('Tous', style: TextStyle(fontFamily: 'Spinnaker', fontSize: 12)),
              ),
              for (final v in items)
                DropdownMenuItem<String>(
                  value: v,
                  child: Text(
                    v,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'Spinnaker', fontSize: 12),
                  ),
                ),
            ],
            onChanged: (v) => onChanged((v == null || v.isEmpty) ? null : v),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return Material(
      color: Colors.transparent,
      child: Container(
        width: widget.barWidth,
        constraints: const BoxConstraints(maxHeight: 520),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(OffiboxWindowUI.borderRadius),
          border: Border.all(
            color: OffiboxColors.primary.withValues(alpha: 0.30),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 4, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Rechercher une formation — Académie S1 2027',
                      style: TextStyle(
                        fontFamily: 'Spinnaker',
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: OffiboxColors.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Fermer',
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _dropdown(
                  label: 'Ville',
                  value: _ville,
                  items: _unique((r) => r.laboratory),
                  onChanged: (v) => setState(() => _ville = v),
                ),
                _dropdown(
                  label: 'Thème',
                  value: _theme,
                  items: _unique((r) => r.label),
                  onChanged: (v) => setState(() => _theme = v),
                ),
                _dropdown(
                  label: 'Date',
                  value: _date,
                  items: _unique((r) => r.commentaire ?? ''),
                  onChanged: (v) => setState(() => _date = v),
                ),
                _dropdown(
                  label: 'Type',
                  value: _type,
                  items: _unique((r) => r.groupLabel ?? ''),
                  onChanged: (v) => setState(() => _type = v),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _loading
                  ? 'Chargement des sessions…'
                  : '${filtered.length} session${filtered.length > 1 ? 's' : ''}',
              style: TextStyle(
                fontFamily: 'Spinnaker',
                fontSize: 11,
                color: Colors.grey.shade700,
                fontStyle: FontStyle.italic,
              ),
            ),
            const SizedBox(height: 6),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Aucune session pour ces filtres.',
                  style: TextStyle(
                    fontFamily: 'Spinnaker',
                    fontSize: 13,
                    color: Colors.grey.shade700,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: Scrollbar(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      color: Colors.grey.shade200,
                    ),
                    itemBuilder: (context, i) {
                      final r = filtered[i];
                      return InkWell(
                        onTap: widget.onPick == null
                            ? null
                            : () => widget.onPick!(r),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                academieFormationLine1Text(r),
                                style: const TextStyle(
                                  fontFamily: 'Spinnaker',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: academieFormationBadgeRow(
                                  item: r,
                                  onOpenUrl: widget.onOpenUrl,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
