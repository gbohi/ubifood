// lib/core/utils/lecteur_badge.dart
//
// Lecteur de badge « clavier » (USB / OTG) sur un appareil en AZERTY sans
// verrouillage majuscule : la touche du chiffre donne « à & é " ' ( - è _ ç »
// au lieu de « 0 … 9 » (« 0004252688 » lu « ààà'é(é-__ »). On lit la touche
// physique (indépendante de la disposition) et on corrige le texte saisi.
// Le serveur corrige aussi ces caractères (api/badges.py).

import 'package:flutter/services.dart';

const _azerty = {
  'à': '0',
  '&': '1',
  'é': '2',
  '"': '3',
  "'": '4',
  '(': '5',
  '-': '6',
  'è': '7',
  '_': '8',
  'ç': '9',
};
final _signesAzerty = RegExp(r'''[à&é"'(è_ç]''');

/// « ààà'é(é-__ » → « 0004252688 » (inchangé sans caractère AZERTY)
String corrigerAzerty(String texte) {
  if (!_signesAzerty.hasMatch(texte)) return texte;
  return texte.split('').map((c) => _azerty[c] ?? c).join();
}

final _chiffres = <PhysicalKeyboardKey, String>{
  PhysicalKeyboardKey.digit0: '0',
  PhysicalKeyboardKey.digit1: '1',
  PhysicalKeyboardKey.digit2: '2',
  PhysicalKeyboardKey.digit3: '3',
  PhysicalKeyboardKey.digit4: '4',
  PhysicalKeyboardKey.digit5: '5',
  PhysicalKeyboardKey.digit6: '6',
  PhysicalKeyboardKey.digit7: '7',
  PhysicalKeyboardKey.digit8: '8',
  PhysicalKeyboardKey.digit9: '9',
  PhysicalKeyboardKey.numpad0: '0',
  PhysicalKeyboardKey.numpad1: '1',
  PhysicalKeyboardKey.numpad2: '2',
  PhysicalKeyboardKey.numpad3: '3',
  PhysicalKeyboardKey.numpad4: '4',
  PhysicalKeyboardKey.numpad5: '5',
  PhysicalKeyboardKey.numpad6: '6',
  PhysicalKeyboardKey.numpad7: '7',
  PhysicalKeyboardKey.numpad8: '8',
  PhysicalKeyboardKey.numpad9: '9',
};

/// Caractère d'une touche du lecteur : le chiffre de la touche physique
/// (quelle que soit la disposition du clavier), sinon le caractère produit.
String? caractereLecteur(KeyEvent e) => _chiffres[e.physicalKey] ?? e.character;

/// Champ texte : corrige les chiffres tapés en AZERTY sans majuscule
class ChiffresAzertyFormatter extends TextInputFormatter {
  const ChiffresAzertyFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final texte = corrigerAzerty(newValue.text);
    if (texte == newValue.text) return newValue;
    return newValue.copyWith(
        text: texte, selection: TextSelection.collapsed(offset: texte.length));
  }
}
