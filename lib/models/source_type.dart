import 'package:freezed_annotation/freezed_annotation.dart';

part 'source_type.g.dart';

@JsonEnum(alwaysCreate: true)
enum SourceType {
  bdm,
  dm,
  veto,
  lpp,
  amc,
  keyword,
  siteWeb,
  catalogue,
  cerp,
  amo,
  pharmacovigilance,
  centresAntiPoison,
  chu,
  ceipAddictovigilance,
  annuaireSanteRpps,
  codesActes,

  /// Sessions Académie CERP BA (formations_academie_s1_2027.csv).
  academieFormation,
}

extension SourceTypePriority on SourceType {
  int get priority {
    switch (this) {
      case SourceType.bdm:
        return 0;
      case SourceType.keyword:
      case SourceType.siteWeb:
      case SourceType.codesActes:
      case SourceType.academieFormation:
        return 1;
      case SourceType.dm:
        return 2;
      case SourceType.veto:
        return 3;
      case SourceType.lpp:
        return 4;
      case SourceType.amc:
        return 5;
      case SourceType.amo:
        return 5; // 🟩 même niveau qu’AMC (organismes)
      case SourceType.catalogue:
      case SourceType.cerp:
        return 6;
      case SourceType.pharmacovigilance:
      case SourceType.centresAntiPoison:
      case SourceType.chu:
      case SourceType.ceipAddictovigilance:
      case SourceType.annuaireSanteRpps:
        return 5;
    }
  }
}
