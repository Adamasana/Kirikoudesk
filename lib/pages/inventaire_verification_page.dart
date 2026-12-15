import 'package:flutter/material.dart';

import '../services/inventaire/inventaire_service.dart';
import '../theme/couleurs.dart';

class InventaireVerificationPage extends StatefulWidget {
  final String boutique;
  final String typeInventaireInitial;
  final List<Map<String, dynamic>> lignes;
  final Future<void> Function(String typeInventaire) onValider;
  final Future<void> Function(String code) onSupprimerCode;
  final Future<void> Function() onExporter;

  const InventaireVerificationPage({
    super.key,
    required this.boutique,
    required this.typeInventaireInitial,
    required this.lignes,
    required this.onValider,
    required this.onSupprimerCode,
    required this.onExporter,
  });

  @override
  State<InventaireVerificationPage> createState() =>
      _InventaireVerificationPageState();
}

class _InventaireVerificationPageState
    extends State<InventaireVerificationPage> {
  late final List<Map<String, dynamic>> _lignes;
  List<Map<String, dynamic>> _erreurs = [];
  late String _typeInventaire;
  String? _messageErreur;
  bool _validationEnCours = false;
  bool _fichierEnCours = false;
  String? _codeSuppressionEnCours;

  @override
  void initState() {
    super.initState();
    _typeInventaire = widget.typeInventaireInitial;
    _lignes = widget.lignes.map(Map<String, dynamic>.from).toList()
      ..sort((a, b) => '${a['code']}'.compareTo('${b['code']}'));
  }

  int get _totalUnites => _lignes.fold<int>(
    0,
    (total, ligne) => total + ((ligne['quantite'] as num?)?.toInt() ?? 0),
  );

  Future<void> _valider() async {
    if (_validationEnCours || _lignes.isEmpty) return;
    setState(() {
      _validationEnCours = true;
      _messageErreur = null;
    });
    try {
      await widget.onValider(_typeInventaire);
      if (mounted) Navigator.of(context).pop();
    } on InventaireValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _messageErreur = e.message;
        _erreurs = e.erreurs;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _messageErreur = 'Validation refusée : $e');
    } finally {
      if (mounted) setState(() => _validationEnCours = false);
    }
  }

  Future<void> _supprimerCode(String code) async {
    if (_codeSuppressionEnCours != null) return;
    setState(() => _codeSuppressionEnCours = code);
    try {
      await widget.onSupprimerCode(code);
      if (!mounted) return;
      setState(() {
        _lignes.removeWhere((ligne) => ligne['code'] == code);
        _erreurs.removeWhere((erreur) => erreur['code']?.toString() == code);
        _messageErreur = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _messageErreur = 'Suppression impossible : $e');
      }
    } finally {
      if (mounted) setState(() => _codeSuppressionEnCours = null);
    }
  }

  Future<void> _exporter() async {
    if (_fichierEnCours) return;
    setState(() => _fichierEnCours = true);
    try {
      await widget.onExporter();
    } finally {
      if (mounted) setState(() => _fichierEnCours = false);
    }
  }

  String _libelleErreur(Map<String, dynamic> erreur) {
    return switch (erreur['erreur']?.toString()) {
      'sous_produit_introuvable' => 'Sous-produit introuvable sur Django',
      'stock_introuvable' => 'Stock absent pour cette boutique',
      _ => erreur['message']?.toString() ?? 'Ligne refusée par le serveur',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Retour au scan',
                    onPressed: _validationEnCours
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.fact_check_outlined,
                    color: Couleurs.primaire,
                    size: 25,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Vérification de l’inventaire',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Couleurs.texte,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Vérifie les quantités avant l’envoi à Django.',
                          style: TextStyle(fontSize: 12, color: Couleurs.muted),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _fichierEnCours || _validationEnCours
                        ? null
                        : _exporter,
                    icon: _fichierEnCours
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined, size: 18),
                    label: const Text('Exporter JSON global'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _resume(),
              if (_messageErreur != null) ...[
                const SizedBox(height: 10),
                _message(_messageErreur!, Couleurs.danger),
              ],
              if (_erreurs.isNotEmpty) ...[
                const SizedBox(height: 10),
                _blocErreurs(),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text(
                    'Type d’inventaire :',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Couleurs.texte,
                    ),
                  ),
                  const SizedBox(width: 10),
                  DropdownButton<String>(
                    value: _typeInventaire,
                    borderRadius: BorderRadius.circular(8),
                    items: const [
                      DropdownMenuItem(
                        value: 'partiel',
                        child: Text('Partiel — garder les stocks non scannés'),
                      ),
                      DropdownMenuItem(
                        value: 'total',
                        child: Text('Total — produits non scannés à zéro'),
                      ),
                    ],
                    onChanged: _validationEnCours
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _typeInventaire = value);
                            }
                          },
                  ),
                  const Spacer(),
                  Text(
                    '${_lignes.length} sous-produit(s) · $_totalUnites unité(s)',
                    style: const TextStyle(
                      color: Couleurs.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Couleurs.blanc,
                    border: Border.all(color: Couleurs.bordure),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: const BoxDecoration(
                          color: Couleurs.fond,
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(9),
                          ),
                        ),
                        child: const Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text(
                                'Sous-produit / code scanné',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                'Quantité',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          itemCount: _lignes.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1, color: Couleurs.bordure),
                          itemBuilder: (context, index) {
                            final ligne = _lignes[index];
                            final code = ligne['code']?.toString() ?? '';
                            final quantite =
                                (ligne['quantite'] as num?)?.toInt() ?? 0;
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: Text(
                                      code,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        color: Couleurs.texte,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      '$quantite',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: Couleurs.texte,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: _validationEnCours
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.qr_code_scanner, size: 18),
                    label: const Text('Retour au scan'),
                    style: _styleSecondaire,
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _validationEnCours || _lignes.isEmpty
                        ? null
                        : _valider,
                    icon: _validationEnCours
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.cloud_upload_outlined, size: 18),
                    label: Text(
                      _validationEnCours
                          ? 'Envoi et calcul Django…'
                          : 'Valider l’inventaire',
                    ),
                    style: _stylePrincipal,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resume() => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        const Icon(Icons.store_outlined, color: Couleurs.primaire),
        const SizedBox(width: 10),
        const Text('Boutique : ', style: TextStyle(color: Couleurs.muted)),
        Expanded(
          child: Text(
            widget.boutique,
            style: const TextStyle(
              color: Couleurs.texte,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const Text(
          'Aucun calcul de stock ou de valeur n’est fait sur cette page.',
          style: TextStyle(fontSize: 11, color: Couleurs.muted),
        ),
      ],
    ),
  );

  Widget _message(String texte, Color couleur) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: couleur.withValues(alpha: .08),
      border: Border.all(color: couleur.withValues(alpha: .3)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      texte,
      style: TextStyle(color: couleur, fontWeight: FontWeight.w600),
    ),
  );

  Widget _blocErreurs() => Container(
    constraints: const BoxConstraints(maxHeight: 155),
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Couleurs.danger.withValues(alpha: .06),
      border: Border.all(color: Couleurs.danger.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Lignes refusées par Django (${_erreurs.length})',
          style: const TextStyle(
            color: Couleurs.danger,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        Expanded(
          child: ListView.builder(
            itemCount: _erreurs.length,
            itemBuilder: (context, index) {
              final erreur = _erreurs[index];
              final code = erreur['code']?.toString() ?? 'Code inconnu';
              final introuvable =
                  erreur['erreur'] == 'sous_produit_introuvable';
              final ligne = _lignes.cast<Map<String, dynamic>?>().firstWhere(
                (element) => element?['code']?.toString() == code,
                orElse: () => null,
              );
              final quantite = ligne?['quantite'];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 16,
                      color: Couleurs.danger,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '$code${quantite == null ? '' : ' (quantité : $quantite)'} — '
                        '${erreur['message'] ?? _libelleErreur(erreur)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (introuvable)
                      TextButton.icon(
                        onPressed: _codeSuppressionEnCours == code
                            ? null
                            : () => _supprimerCode(code),
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: Text(
                          _codeSuppressionEnCours == code
                              ? 'Suppression…'
                              : 'Retirer',
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    ),
  );

  static final _styleSecondaire = OutlinedButton.styleFrom(
    foregroundColor: Couleurs.texte,
    minimumSize: const Size(0, 46),
    padding: const EdgeInsets.symmetric(horizontal: 18),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  );

  static final _stylePrincipal = FilledButton.styleFrom(
    foregroundColor: Colors.white,
    backgroundColor: Couleurs.primaire,
    minimumSize: const Size(0, 46),
    padding: const EdgeInsets.symmetric(horizontal: 18),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  );
}
