import 'package:flutter_test/flutter_test.dart';
import 'package:offibox/data/formations_academie_parser.dart';
import 'package:offibox/models/source_type.dart';

void main() {
  const csv = '''
excel_row;Nom;Ville;Date;Type;Horaires;Duree;Agence;col_H_inscription;pdf_page
2;Vaccination en officine, geste vaccinal;St Brieuc;Mardi 19 janvier;présentiel;9h00-12h30 et 14h00-17h30;7h;St Brieuc;https://www.academiecerpba.fr/nos-formations/formation/37/vaccination-en-officine/;
5;Intégrer dans son conseil la Micronutrition;St Brieuc;Vendredi 19 mars;présentiel;9h00-12h30 et 14h00-17h30;7h;St Brieuc;https://www.academiecerpba.fr/nos-formations/formation/13/micronutrition-ameliorer-son-conseil/;38
''';

  test('parse sessions + page PDF par défaut 3', () {
    final rows = parseAcademieFormationsCsv(csv);
    expect(rows.length, 2);
    expect(rows.first.source, SourceType.academieFormation);
    expect(rows.first.label, contains('Vaccination'));
    expect(rows.first.laboratory, 'St Brieuc');
    expect(rows.first.commentaire, 'Mardi 19 janvier');
    expect(rows.first.groupLabel, 'présentiel');
    expect(rows.first.keywordAppearanceDate, contains('9h00'));
    expect(rows.first.address, '7h');
    expect(rows.first.badge2Url, contains('vaccination-en-officine'));
    expect(rows.first.badge1Url, endsWith('#page=3'));
    expect(rows.last.badge1Url, endsWith('#page=38'));
    expect(
      academieFormationLine1Text(rows.first),
      contains('St Brieuc'),
    );
  });

  test('hub query rechercher une formation', () {
    expect(isAcademySearchHubQuery('rechercher une formation'), isTrue);
    expect(isAcademySearchHubQuery('Académie CERP'), isTrue);
    expect(isAcademySearchHubQuery('vaccination'), isFalse);
  });

  test('pdf url constante + fragment après le token', () {
    const firebase =
        'https://firebasestorage.googleapis.com/v0/b/offibox-prod.firebasestorage.app/o/academie%20CERP%2F2027%2FCatalogue%20formation%20Academie%201er%20semestre%202027_compressed.pdf?alt=media&token=91cb7fe2-96ce-466b-8299-ebecaa8a550b';
    expect(kAcademieCatalogueS12027PdfUrl, firebase);
    expect(academieCataloguePdfUrlForPage(null), '$firebase#page=3');
    expect(academieCataloguePdfUrlForPage(0), '$firebase#page=3');
    expect(academieCataloguePdfUrlForPage(45), '$firebase#page=45');
    expect(academieCataloguePdfUrlForPage(38).contains('token='), isTrue);
    expect(academieCataloguePdfUrlForPage(38).contains('?alt=media&token='), isTrue);
    expect(
      academieCataloguePdfUrlForPage(38).indexOf('#page=38'),
      greaterThan(academieCataloguePdfUrlForPage(38).indexOf('token=')),
    );
  });
}
