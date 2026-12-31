import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart';
import 'package:offibox/models/search_result.dart';
import 'package:offibox/models/source_type.dart';

import 'data_sources.dart';
import 'offiboxdata_fetch.dart';

/// Catalogue PDF S1 2027 (fichier compressé, Firebase).
/// Le fragment `#page=` est ajouté par [academieCataloguePdfUrlForPage] **après** le query string (`token`).
const String kAcademieCatalogueS12027PdfUrl =
    'https://firebasestorage.googleapis.com/v0/b/offibox-prod.firebasestorage.app/o/academie%20CERP%2F2027%2FCatalogue%20formation%20Academie%201er%20semestre%202027_compressed.pdf?alt=media&token=91cb7fe2-96ce-466b-8299-ebecaa8a550b';

const int kAcademieCatalogueDefaultPdfPage = 3;

const String kAcademiePlusInfosBadgeLabel = 'Plus d’infos';
const String kAcademieInscriptionBadgeLabel = 'Je m’inscris';

/// URL Firebase du catalogue + `#page=` (page 3 si [pdfPage] vide ou invalide).
String academieCataloguePdfUrlForPage(int? pdfPage) {
  final page =
      (pdfPage == null || pdfPage <= 0) ? kAcademieCatalogueDefaultPdfPage : pdfPage;
  final base = kAcademieCatalogueS12027PdfUrl.split('#').first;
  return '$base#page=$page';
}

/// Requête menu Academy / « rechercher une formation » (ouvre le panneau filtres).
bool isAcademySearchHubQuery(String raw) {
  final n = _normalizeAcademyQuery(raw);
  if (n.isEmpty) return false;
  if (n == 'rechercher une formation') return true;
  if (n == 'academy' || n == 'academie') return true;
  if (n.contains('rechercher une formation')) return true;
  if (n.contains('formation academie') || n.contains('academie formation')) {
    return true;
  }
  if (n.contains('academie cerp')) return true;
  return false;
}

String _normalizeAcademyQuery(String raw) {
  return raw
      .toLowerCase()
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[àâ]'), 'a')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ùûü]'), 'u')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Ligne résultat : Nom, Ville, Date, Type, Horaires, Durée.
String academieFormationLine1Text(SearchResult r) {
  final parts = <String>[
    r.label.trim(),
    r.laboratory.trim(),
    (r.commentaire ?? '').trim(),
    (r.groupLabel ?? '').trim(),
    (r.keywordAppearanceDate ?? '').trim(),
    (r.address ?? '').trim(),
  ].where((e) => e.isNotEmpty);
  return parts.join(' · ');
}

Future<List<SearchResult>> parseAcademieFormations() async {
  try {
    final response = await OffiboxDataFetch.get(FORMATIONS_ACADEMIE_S1_2027_CSV_URL);
    if (response.statusCode != 200) {
      if (kDebugMode) {
        debugPrint(
          '[Offibox] Formations Académie S1 2027 non disponibles '
          '(HTTP ${response.statusCode})',
        );
      }
      return const [];
    }
    return parseAcademieFormationsCsv(response.body);
  } catch (e) {
    if (kDebugMode) {
      debugPrint('[Offibox] Formations Académie S1 2027 erreur: $e');
    }
    return const [];
  }
}

/// Parse le CSV mapping (séparateur `;`).
List<SearchResult> parseAcademieFormationsCsv(String body) {
  final normalized = body
      .replaceFirst(RegExp(r'^\uFEFF'), '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  if (normalized.isEmpty) return const [];

  final parsed = const CsvToListConverter(
    fieldDelimiter: ';',
    textDelimiter: '"',
    eol: '\n',
    shouldParseNumbers: false,
  ).convert(normalized);
  if (parsed.isEmpty) return const [];

  var start = 0;
  final header = parsed.first.map((e) => e.toString().trim().toLowerCase()).toList();
  if (header.isNotEmpty &&
      (header.first == 'excel_row' || header.contains('nom'))) {
    start = 1;
  }

  int col(String name, int fallback) {
    final i = header.indexOf(name.toLowerCase());
    return i >= 0 ? i : fallback;
  }

  final iNom = col('nom', 1);
  final iVille = col('ville', 2);
  final iDate = col('date', 3);
  final iType = col('type', 4);
  final iHoraires = col('horaires', 5);
  final iDuree = col('duree', 6);
  final iAgence = col('agence', 7);
  final iInscr = col('col_h_inscription', 8);
  final iPage = col('pdf_page', 9);

  String cell(List<dynamic> row, int i) {
    if (i < 0 || i >= row.length) return '';
    return row[i].toString().replaceAll('"', '').trim();
  }

  final results = <SearchResult>[];
  for (final raw in parsed.skip(start)) {
    final row = raw;
    final nom = cell(row, iNom);
    if (nom.isEmpty) continue;
    final ville = cell(row, iVille);
    final date = cell(row, iDate);
    final type = cell(row, iType);
    final horaires = cell(row, iHoraires);
    final duree = cell(row, iDuree);
    final agence = cell(row, iAgence);
    final inscription = cell(row, iInscr);
    final pageRaw = cell(row, iPage);
    final pdfPage = int.tryParse(pageRaw);
    final pdfUrl = academieCataloguePdfUrlForPage(pdfPage);

    results.add(
      SearchResult(
        source: SourceType.academieFormation,
        label: nom,
        labelRaw: '$nom $ville $date $type $horaires $duree $agence',
        laboratory: ville,
        commentaire: date,
        groupLabel: type,
        keywordAppearanceDate: horaires,
        address: duree,
        url: inscription.isEmpty ? null : inscription,
        catalogueUrl: pdfUrl,
        badge1Name: kAcademiePlusInfosBadgeLabel,
        badge1Url: pdfUrl,
        badge2Name: kAcademieInscriptionBadgeLabel,
        badge2Url: inscription.isEmpty ? null : inscription,
        nsfp: false,
        hospitalOnly: false,
      ),
    );
  }

  if (kDebugMode) {
    debugPrint('[Offibox] Formations Académie S1 2027 : ${results.length} sessions');
  }
  return results;
}
