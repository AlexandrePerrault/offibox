import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:offibox/constants/offibox_icons.dart';
import 'package:offibox/data/formations_academie_parser.dart';
import 'package:offibox/models/search_result.dart';
import 'package:offibox/ui/widgets/hover_pill_button.dart';
import 'package:offibox/ui/widgets/offibox_tooltip.dart';

/// Badge teal « Plus d’infos » → PDF Firebase `#page=`.
class AcademiePlusInfosBadge extends StatelessWidget {
  const AcademiePlusInfosBadge({
    super.key,
    required this.pdfUrl,
    required this.onOpenUrl,
  });

  final String pdfUrl;
  final void Function(String url) onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final url = pdfUrl.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    return HoverPillButton(
      label: kAcademiePlusInfosBadgeLabel,
      maxLabelWidth: 500,
      iconWidget: SvgPicture.network(
        kPdfRedIconUrl,
        width: 16,
        height: 16,
        fit: BoxFit.contain,
      ),
      tooltip: 'Ouvrir le catalogue PDF (page de la formation)',
      onTap: () => onOpenUrl(url),
    );
  }
}

/// Badge rouge « Je m’inscris » → URL inscription (col H).
class AcademieInscriptionBadge extends StatefulWidget {
  const AcademieInscriptionBadge({
    super.key,
    required this.url,
    required this.onOpenUrl,
  });

  final String url;
  final void Function(String url) onOpenUrl;

  @override
  State<AcademieInscriptionBadge> createState() =>
      _AcademieInscriptionBadgeState();
}

class _AcademieInscriptionBadgeState extends State<AcademieInscriptionBadge> {
  static const Color _red = Color(0xFFB91C1C);
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final url = widget.url.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final bg = _hovered ? Colors.white : _red;
    final fg = _hovered ? _red : Colors.white;
    return OffiboxTooltip(
      message: 'S’inscrire à la formation',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: () => widget.onOpenUrl(url),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 30.8,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(15.4),
              border: Border.all(color: _red, width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.edit_calendar_outlined, size: 14, color: fg),
                const SizedBox(width: 6),
                Text(
                  kAcademieInscriptionBadgeLabel,
                  style: TextStyle(
                    fontFamily: 'Spinnaker',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<Widget> academieFormationBadgeRow({
  required SearchResult item,
  required void Function(String url) onOpenUrl,
}) {
  final out = <Widget>[];
  final pdf = (item.badge1Url ?? item.catalogueUrl ?? '').trim();
  if (pdf.isNotEmpty) {
    out.add(AcademiePlusInfosBadge(pdfUrl: pdf, onOpenUrl: onOpenUrl));
  }
  final ins = (item.badge2Url ?? item.url ?? '').trim();
  if (ins.isNotEmpty) {
    if (out.isNotEmpty) out.add(const SizedBox(width: 8));
    out.add(AcademieInscriptionBadge(url: ins, onOpenUrl: onOpenUrl));
  }
  return out;
}
