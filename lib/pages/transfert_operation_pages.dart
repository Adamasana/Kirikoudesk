import 'dart:async';

import 'package:flutter/material.dart';

import '../models/point_vente.dart';
import '../models/transfert_stock.dart';
import '../repositories/operation_brouillon_repository.dart';
import '../services/journal_erreurs.dart';
import '../services/api/api_client.dart';
import '../theme/couleurs.dart';
import '../widgets/transfert_dialogs.dart';

typedef CreerTransfertOperation =
    Future<TransfertStock> Function(
      int destinationId,
      Map<String, int> quantites,
      String requestId,
    );

typedef ReceptionTransfertOperation =
    Future<({TransfertStock transfert, bool confirmationRequise})> Function(
      Map<String, int> quantites,
    );

class TransfertCreationPage extends StatefulWidget {
  final String pointDepart;
  final int pointDepartId;
  final List<PointVente> destinations;
  final Map<String, String> libelles;
  final String requestId;
  final int utilisateurId;
  final CreerTransfertOperation onValider;

  const TransfertCreationPage({
    super.key,
    required this.pointDepart,
    required this.pointDepartId,
    required this.destinations,
    required this.libelles,
    required this.requestId,
    required this.utilisateurId,
    required this.onValider,
  });

  @override
  State<TransfertCreationPage> createState() => _TransfertCreationPageState();
}

class _TransfertCreationPageState extends State<TransfertCreationPage> {
  int? _destinationId;
  int _etape = 0;
  Map<String, int> _quantites = {};
  bool _envoi = false;
  String? _erreur;
  final OperationBrouillonRepository _brouillons =
      OperationBrouillonRepository();
  late String _requestId = widget.requestId;
  bool _pret = false;
  final Set<String> _codesInconnus = {};

  @override
  void initState() {
    super.initState();
    if (widget.destinations.isNotEmpty) {
      _destinationId = widget.destinations.first.id;
    }
    _reprendreBrouillon();
  }

  Future<void> _reprendreBrouillon() async {
    final draft = await _brouillons.obtenir(
      type: 'transfert_creation',
      utilisateurId: widget.utilisateurId,
      pointVenteId: widget.pointDepartId,
    );
    if (!mounted) return;
    if (draft != null) {
      _requestId = draft.id;
      _destinationId =
          int.tryParse('${draft.donnees['destination'] ?? ''}') ??
          _destinationId;
      final raw = draft.donnees['quantites'];
      if (raw is Map)
        _quantites = raw.map(
          (k, v) => MapEntry(k.toString(), int.tryParse(v.toString()) ?? 0),
        );
      final inconnus = draft.donnees['inconnus'];
      if (inconnus is List)
        _codesInconnus.addAll(inconnus.map((e) => e.toString()));
      _etape = draft.donnees['etape'] == 1 ? 1 : 0;
    }
    setState(() => _pret = true);
    if (draft != null && _quantites.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Brouillon de transfert repris : ${_quantites.values.fold<int>(0, (a, b) => a + b)} scan(s) retrouvé(s).',
          ),
        ),
      );
    }
  }

  Future<void> _sauver() => _brouillons.enregistrer(
    id: _requestId,
    type: 'transfert_creation',
    utilisateurId: widget.utilisateurId,
    pointVenteId: widget.pointDepartId,
    donnees: {
      'destination': _destinationId,
      'quantites': _quantites,
      'etape': _etape,
      'inconnus': _codesInconnus.toList(),
    },
  );

  Future<void> _valider() async {
    final destinationId = _destinationId;
    if (_envoi || destinationId == null || _quantites.isEmpty) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final transfert = await widget.onValider(
        destinationId,
        Map.of(_quantites),
        _requestId,
      );
      await _brouillons.supprimer(
        type: 'transfert_creation',
        utilisateurId: widget.utilisateurId,
        pointVenteId: widget.pointDepartId,
      );
      if (mounted) Navigator.of(context).pop(transfert);
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'transfert_stock',
          service: 'validation du transfert sortant',
          erreur: e,
          stackTrace: st,
        ),
      );
      if (e is ApiException && e.data is Map) {
        final codes = (e.data as Map)['codes'];
        if (codes is List)
          _codesInconnus.addAll(codes.map((code) => code.toString()));
      }
      if (mounted)
        setState(
          () => _erreur = e is ApiException && e.statusCode == 400
              ? 'Certains codes ne correspondent à aucun sous-produit du catalogue. Retire-les puis valide à nouveau.'
              : _messageErreur(e),
        );
      await _sauver();
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final taille = MediaQuery.sizeOf(context);
    final compact = taille.height < 680;
    final codes = _quantites.keys.toList()..sort();
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(compact ? 12 : 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_pret)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                _EnteteOperation(
                  titre: _etape == 0
                      ? 'Nouveau transfert'
                      : 'Vérifier le transfert',
                  sousTitre: _etape == 0
                      ? 'Scanne les sous-produits à envoyer.'
                      : 'Vérifie les codes et les quantités avant le débit du stock.',
                  etape: _etape,
                  onRetour: _envoi
                      ? null
                      : () => Navigator.of(context).maybePop(),
                ),
                SizedBox(height: compact ? 10 : 18),
                if (_etape == 0) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _InfoOperation(
                          titre: 'Boutique de départ',
                          valeur: widget.pointDepart,
                          icone: Icons.store_outlined,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          initialValue: _destinationId,
                          decoration: const InputDecoration(
                            labelText: 'Boutique destinataire',
                            filled: true,
                            fillColor: Couleurs.blanc,
                            border: OutlineInputBorder(),
                          ),
                          items: widget.destinations
                              .map(
                                (point) => DropdownMenuItem(
                                  value: point.id,
                                  child: Text(
                                    point.ville,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _envoi
                              ? null
                              : (value) {
                                  setState(() => _destinationId = value);
                                  _sauver();
                                },
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  Row(
                    children: [
                      _StatOperation(
                        label: 'Unités scannées',
                        valeur:
                            '${_quantites.values.fold<int>(0, (a, b) => a + b)}',
                      ),
                      const SizedBox(width: 10),
                      _StatOperation(
                        label: 'Sous-produits',
                        valeur: '${_quantites.length}',
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  Expanded(
                    child: TransfertScanPanel(
                      height: null,
                      libelles: widget.libelles,
                      quantitesInitiales: _quantites,
                      onChanged: (value) {
                        setState(() => _quantites = value);
                        _sauver();
                      },
                      actif: !_envoi,
                    ),
                  ),
                ] else ...[
                  if (_codesInconnus.isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Couleurs.danger.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Codes inconnus — retire-les avant de valider :',
                            style: TextStyle(
                              color: Couleurs.danger,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            children: _codesInconnus
                                .map(
                                  (code) => InputChip(
                                    label: Text(code),
                                    onDeleted: () {
                                      setState(() {
                                        _codesInconnus.remove(code);
                                        _quantites.remove(code);
                                      });
                                      _sauver();
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                    ),
                  _InfoOperation(
                    titre: 'Trajet',
                    valeur: '${widget.pointDepart}  →  $_destinationNom',
                    icone: Icons.swap_horiz,
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  Expanded(
                    child: _TableVerification(
                      codes: codes,
                      libelles: widget.libelles,
                      quantites: _quantites,
                    ),
                  ),
                ],
                if (_erreur != null) ...[
                  const SizedBox(height: 8),
                  _ErreurOperation(message: _erreur!),
                ],
                SizedBox(height: compact ? 8 : 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      style: _styleSecondaire,
                      onPressed: _envoi
                          ? null
                          : _etape == 0
                          ? () => Navigator.of(context).maybePop()
                          : () {
                              setState(() => _etape = 0);
                              _sauver();
                            },
                      child: Text(_etape == 0 ? 'Annuler' : 'Retour au scan'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: _stylePrincipal,
                      onPressed: _envoi
                          ? null
                          : _etape == 0
                          ? (_quantites.isEmpty || _destinationId == null
                                ? null
                                : () {
                                    setState(() {
                                      _etape = 1;
                                      _erreur = null;
                                    });
                                    _sauver();
                                  })
                          : _valider,
                      icon: _envoi
                          ? const SizedBox.square(
                              dimension: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Couleurs.blanc,
                              ),
                            )
                          : Icon(
                              _etape == 0 ? Icons.arrow_forward : Icons.check,
                              size: 18,
                            ),
                      label: Text(
                        _envoi
                            ? 'Validation…'
                            : _etape == 0
                            ? 'Continuer'
                            : 'Valider le transfert',
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String get _destinationNom =>
      widget.destinations
          .where((point) => point.id == _destinationId)
          .map((point) => point.ville)
          .firstOrNull ??
      '';
}

class TransfertReceptionPage extends StatefulWidget {
  final TransfertStock transfert;
  final Map<String, String> libelles;
  final int utilisateurId;
  final int pointVenteId;
  final ReceptionTransfertOperation onValider;

  const TransfertReceptionPage({
    super.key,
    required this.transfert,
    required this.libelles,
    required this.utilisateurId,
    required this.pointVenteId,
    required this.onValider,
  });

  @override
  State<TransfertReceptionPage> createState() => _TransfertReceptionPageState();
}

class _TransfertReceptionPageState extends State<TransfertReceptionPage> {
  int _etape = 0;
  Map<String, int> _quantites = {};
  bool _envoi = false;
  String? _erreur;
  final OperationBrouillonRepository _brouillons =
      OperationBrouillonRepository();

  @override
  void initState() {
    super.initState();
    _reprendre();
  }

  Future<void> _reprendre() async {
    if (widget.utilisateurId <= 0 || widget.pointVenteId <= 0) return;
    final draft = await _brouillons.obtenir(
      type: 'transfert_reception',
      utilisateurId: widget.utilisateurId,
      pointVenteId: widget.pointVenteId,
      reference: widget.transfert.id,
    );
    if (!mounted || draft == null) return;
    final raw = draft.donnees['quantites'];
    if (raw is Map) {
      setState(
        () => _quantites = raw.map(
          (k, v) => MapEntry(k.toString(), int.tryParse(v.toString()) ?? 0),
        ),
      );
      _etape = draft.donnees['etape'] == 1 ? 1 : 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Scan de réception repris : ${_quantites.values.fold<int>(0, (a, b) => a + b)} scan(s) retrouvé(s).',
          ),
        ),
      );
    }
  }

  Future<void> _sauver() async {
    if (widget.utilisateurId <= 0 || widget.pointVenteId <= 0) return;
    await _brouillons.enregistrer(
      id: widget.transfert.id,
      type: 'transfert_reception',
      utilisateurId: widget.utilisateurId,
      pointVenteId: widget.pointVenteId,
      reference: widget.transfert.id,
      donnees: {'quantites': _quantites, 'etape': _etape},
    );
  }

  Future<void> _valider() async {
    if (_envoi) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final resultat = await widget.onValider(Map.of(_quantites));
      if (!resultat.confirmationRequise)
        await _brouillons.supprimer(
          type: 'transfert_reception',
          utilisateurId: widget.utilisateurId,
          pointVenteId: widget.pointVenteId,
          reference: widget.transfert.id,
        );
      if (mounted) Navigator.of(context).pop(resultat);
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'transfert_stock',
          service: 'validation de la réception',
          erreur: e,
          stackTrace: st,
        ),
      );
      if (mounted) setState(() => _erreur = _messageErreur(e));
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  void _refaireScan() {
    setState(() {
      _quantites = {};
      _etape = 0;
      _erreur = null;
    });
    _sauver();
  }

  @override
  Widget build(BuildContext context) {
    final taille = MediaQuery.sizeOf(context);
    final compact = taille.height < 680;
    final attendus = {
      for (final unite in widget.transfert.unites)
        unite.numero: unite.quantiteEnvoyee,
    };
    final codes = {...attendus.keys, ..._quantites.keys}.toList()..sort();
    final nombreEcarts = codes
        .where((code) => (attendus[code] ?? 0) != (_quantites[code] ?? 0))
        .length;

    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(compact ? 12 : 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _EnteteOperation(
                titre: _etape == 0
                    ? 'Scanner la réception'
                    : 'Vérifier la réception',
                sousTitre: _etape == 0
                    ? widget.transfert.statut == 'attente_confirmation'
                          ? 'Ce nouveau scan remplacera les quantités en attente. Scanne la réception complète.'
                          : 'Scanne tous les sous-produits réellement reçus.'
                    : 'Compare les quantités reçues avec celles envoyées.',
                etape: _etape,
                onRetour: _envoi
                    ? null
                    : () => Navigator.of(context).maybePop(),
              ),
              SizedBox(height: compact ? 10 : 18),
              _InfoOperation(
                titre: 'Trajet',
                valeur:
                    '${widget.transfert.pointDeVenteDepart}  →  ${widget.transfert.pointDeVenteDestination}',
                icone: Icons.swap_horiz,
              ),
              if (_etape == 0) ...[
                SizedBox(height: compact ? 10 : 16),
                Row(
                  children: [
                    _StatOperation(
                      label: 'Quantité envoyée',
                      valeur: '${widget.transfert.totalEnvoye}',
                    ),
                    const SizedBox(width: 10),
                    _StatOperation(
                      label: 'Unités scannées',
                      valeur:
                          '${_quantites.values.fold<int>(0, (a, b) => a + b)}',
                    ),
                  ],
                ),
                SizedBox(height: compact ? 10 : 16),
                Expanded(
                  child: TransfertScanPanel(
                    height: null,
                    libelles: widget.libelles,
                    attendus: attendus,
                    quantitesInitiales: _quantites,
                    onChanged: (value) {
                      setState(() => _quantites = value);
                      _sauver();
                    },
                    actif: !_envoi,
                  ),
                ),
              ] else ...[
                SizedBox(height: compact ? 10 : 16),
                Row(
                  children: [
                    _StatOperation(
                      label: 'Écarts détectés',
                      valeur: '$nombreEcarts',
                      erreur: nombreEcarts > 0,
                    ),
                    const SizedBox(width: 10),
                    _StatOperation(
                      label: 'Quantité réellement reçue',
                      valeur:
                          '${_quantites.values.fold<int>(0, (a, b) => a + b)}',
                    ),
                  ],
                ),
                SizedBox(height: compact ? 10 : 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: Couleurs.information.withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: const Text(
                    'Tu peux refaire le scan autant de fois que nécessaire. Chaque nouveau scan remplace entièrement le précédent.',
                    style: TextStyle(fontSize: 12, color: Couleurs.texte),
                  ),
                ),
                SizedBox(height: compact ? 8 : 12),
                Expanded(
                  child: _TableVerification(
                    codes: codes,
                    libelles: widget.libelles,
                    quantites: _quantites,
                    attendus: attendus,
                  ),
                ),
              ],
              if (_erreur != null) ...[
                const SizedBox(height: 8),
                _ErreurOperation(message: _erreur!),
              ],
              SizedBox(height: compact ? 8 : 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    style: _styleSecondaire,
                    onPressed: _envoi
                        ? null
                        : _etape == 0
                        ? () => Navigator.of(context).maybePop()
                        : _refaireScan,
                    child: Text(_etape == 0 ? 'Fermer' : 'Refaire le scan'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    style: _stylePrincipal,
                    onPressed: _envoi
                        ? null
                        : _etape == 0
                        ? () => setState(() {
                            _etape = 1;
                            _erreur = null;
                          })
                        : _valider,
                    icon: _envoi
                        ? const SizedBox.square(
                            dimension: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Couleurs.blanc,
                            ),
                          )
                        : Icon(
                            _etape == 0
                                ? Icons.arrow_forward
                                : Icons.fact_check_outlined,
                            size: 18,
                          ),
                    label: Text(
                      _envoi
                          ? 'Vérification…'
                          : _etape == 0
                          ? 'Continuer'
                          : 'Confirmer la réception',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EnteteOperation extends StatelessWidget {
  final String titre;
  final String sousTitre;
  final int etape;
  final VoidCallback? onRetour;

  const _EnteteOperation({
    required this.titre,
    required this.sousTitre,
    required this.etape,
    required this.onRetour,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        onPressed: onRetour,
        tooltip: 'Retour',
        icon: const Icon(Icons.arrow_back),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Couleurs.texte,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              sousTitre,
              style: const TextStyle(fontSize: 12, color: Couleurs.muted),
            ),
          ],
        ),
      ),
      _EtapePuce(numero: 1, active: etape == 0, texte: 'Scan'),
      const SizedBox(width: 8),
      const Icon(Icons.chevron_right, color: Couleurs.muted),
      const SizedBox(width: 8),
      _EtapePuce(numero: 2, active: etape == 1, texte: 'Vérification'),
    ],
  );
}

class _EtapePuce extends StatelessWidget {
  final int numero;
  final bool active;
  final String texte;

  const _EtapePuce({
    required this.numero,
    required this.active,
    required this.texte,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: active ? Couleurs.primaire : Couleurs.blanc,
      border: Border.all(color: active ? Couleurs.primaire : Couleurs.bordure),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(
      '$numero. $texte',
      style: TextStyle(
        color: active ? Couleurs.blanc : Couleurs.muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _InfoOperation extends StatelessWidget {
  final String titre;
  final String valeur;
  final IconData icone;
  const _InfoOperation({
    required this.titre,
    required this.valeur,
    required this.icone,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        Icon(icone, size: 20, color: Couleurs.primaire),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              style: const TextStyle(fontSize: 11, color: Couleurs.muted),
            ),
            const SizedBox(height: 3),
            Text(
              valeur,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Couleurs.texte,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _StatOperation extends StatelessWidget {
  final String label;
  final String valeur;
  final bool erreur;
  const _StatOperation({
    required this.label,
    required this.valeur,
    this.erreur = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label  ',
          style: const TextStyle(fontSize: 11, color: Couleurs.muted),
        ),
        Text(
          valeur,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: erreur ? Couleurs.danger : Couleurs.texte,
          ),
        ),
      ],
    ),
  );
}

class _TableVerification extends StatelessWidget {
  final List<String> codes;
  final Map<String, String> libelles;
  final Map<String, int> quantites;
  final Map<String, int> attendus;

  const _TableVerification({
    required this.codes,
    required this.libelles,
    required this.quantites,
    this.attendus = const {},
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: codes.isEmpty
        ? const Center(child: Text('Aucun sous-produit scanné.'))
        : LayoutBuilder(
            builder: (context, contraintes) {
              final largeurTableau = contraintes.maxWidth < 760
                  ? 760.0
                  : contraintes.maxWidth;
              final reception = attendus.isNotEmpty;
              final colonnes = reception
                  ? const <int, TableColumnWidth>{
                      0: FlexColumnWidth(1.35),
                      1: FlexColumnWidth(2.5),
                      2: FlexColumnWidth(.8),
                      3: FlexColumnWidth(.8),
                      4: FlexColumnWidth(.8),
                    }
                  : const <int, TableColumnWidth>{
                      0: FlexColumnWidth(1.25),
                      1: FlexColumnWidth(3),
                      2: FlexColumnWidth(1),
                    };
              return SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: largeurTableau,
                    child: Table(
                      defaultVerticalAlignment:
                          TableCellVerticalAlignment.middle,
                      columnWidths: colonnes,
                      border: const TableBorder(
                        horizontalInside: BorderSide(
                          color: Color(0xFFEEEEEE),
                          width: 1,
                        ),
                      ),
                      children: [
                        TableRow(
                          decoration: const BoxDecoration(
                            color: Couleurs.primaire,
                          ),
                          children: [
                            _celluleTableau('Code', entete: true),
                            _celluleTableau('Sous-produit', entete: true),
                            if (reception)
                              _celluleTableau('Envoyé', entete: true),
                            _celluleTableau(
                              reception ? 'Reçu' : 'Quantité à envoyer',
                              entete: true,
                            ),
                            if (reception)
                              _celluleTableau('Écart', entete: true),
                          ],
                        ),
                        ...codes.asMap().entries.map((entry) {
                          final index = entry.key;
                          final code = entry.value;
                          final recu = quantites[code] ?? 0;
                          final envoye = attendus[code] ?? 0;
                          final difference = recu - envoye;
                          final avecEcart = reception && difference != 0;
                          final couleurLigne = avecEcart
                              ? Couleurs.avertissement.withValues(alpha: .09)
                              : index.isEven
                              ? Couleurs.blanc
                              : const Color(0xFFF8F9FA);
                          final libelle = libelles[code]?.trim();
                          return TableRow(
                            decoration: BoxDecoration(color: couleurLigne),
                            children: [
                              _celluleTableau(code, gras: true),
                              _celluleTableau(
                                libelle == null || libelle.isEmpty
                                    ? 'Sous-produit'
                                    : libelle,
                              ),
                              if (reception)
                                _celluleTableau('$envoye', gras: true),
                              _celluleTableau('$recu', gras: true),
                              if (reception)
                                _celluleTableau(
                                  difference > 0
                                      ? '+$difference'
                                      : '$difference',
                                  couleurTexte: avecEcart
                                      ? Couleurs.danger
                                      : Couleurs.texte,
                                  gras: true,
                                ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
  );

  Widget _celluleTableau(
    String valeur, {
    bool entete = false,
    bool gras = false,
    Color couleurTexte = Couleurs.texte,
  }) => Container(
    constraints: BoxConstraints(minHeight: entete ? 54 : 66),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    alignment: Alignment.center,
    child: Text(
      valeur,
      textAlign: TextAlign.center,
      softWrap: true,
      style: TextStyle(
        color: entete ? Couleurs.blanc : couleurTexte,
        fontSize: entete ? 13 : 14,
        fontWeight: entete || gras ? FontWeight.w700 : FontWeight.w400,
        height: 1.25,
      ),
    ),
  );
}

class _ErreurOperation extends StatelessWidget {
  final String message;
  const _ErreurOperation({required this.message});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Couleurs.danger.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      message,
      style: const TextStyle(fontSize: 12, color: Couleurs.danger),
    ),
  );
}

String _messageErreur(Object error) {
  final text = error.toString();
  if (text.contains('SocketException') ||
      text.contains('TimeoutException') ||
      text.contains('ClientException')) {
    return 'Connexion Internet requise. Aucune modification partielle du stock n’a été appliquée. Réessaie lorsque le serveur est accessible.';
  }
  return text;
}

ButtonStyle get _stylePrincipal => FilledButton.styleFrom(
  backgroundColor: Couleurs.primaire,
  foregroundColor: Couleurs.blanc,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  minimumSize: const Size(0, 50),
  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);

ButtonStyle get _styleSecondaire => OutlinedButton.styleFrom(
  foregroundColor: Couleurs.texte,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  minimumSize: const Size(0, 50),
  side: const BorderSide(color: Couleurs.primaire, width: 1.3),
  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);
