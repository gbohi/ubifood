import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cantine_app/core/utils/lecteur_badge.dart';

void main() {
  test('chiffres tapés en AZERTY sans majuscule', () {
    expect(corrigerAzerty("ààà'é(é-__"), '0004252688');
    expect(
        corrigerAzerty('UBI-0457'), 'UBI-0457'); // matricule normal : inchangé
  });

  test('touche physique du chiffre, quelle que soit la disposition', () {
    const e = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.digit4,
        logicalKey: LogicalKeyboardKey.quoteSingle,
        character: "'",
        timeStamp: Duration.zero);
    expect(caractereLecteur(e), '4');
  });

  test('le champ matricule corrige la saisie', () {
    const f = ChiffresAzertyFormatter();
    final v = f.formatEditUpdate(
        TextEditingValue.empty, const TextEditingValue(text: "ààà'é(é-__"));
    expect(v.text, '0004252688');
  });
}
