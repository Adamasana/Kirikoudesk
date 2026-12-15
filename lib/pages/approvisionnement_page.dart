import 'dart:async';

import 'package:flutter/material.dart';

import '../models/approvisionnement.dart';
import '../models/point_vente.dart';
import '../models/session.dart';
import '../repositories/point_vente_repository.dart';
import '../repositories/operation_brouillon_repository.dart';
import '../repositories/produit_repository.dart';
import '../repositories/sous_produit_repository.dart';
import '../services/approvisionnement_service.dart';
import '../services/api/api_client.dart';
import '../services/journal_erreurs.dart';
import '../services/synchronisation/donnees_reference_service.dart';
import '../theme/couleurs.dart';
import '../widgets/transfert_dialogs.dart';

class ApprovisionnementPage extends StatefulWidget {
  final bool estVisible;

  const ApprovisionnementPage({super.key, this.estVisible = true});

  @override
  State<ApprovisionnementPage> createState() => _ApprovisionnementPageState();
}

class _ApprovisionnementPageState extends State<ApprovisionnementPage> {
  final ApprovisionnementService _service = ApprovisionnementService();
  final DonneesReferenceService _references = DonneesReferenceService();
  final Map<String, String> _libelles = {};

  Session? _session;
  PointVente? _pointVente;
  List<ApprovisionnementStock> _approvisionnements = [];
  bool _chargement = true;
  bool _actualisation = false;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _initialiser();
  }

  @override
  void didUpdateWidget(covariant ApprovisionnementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.estVisible && widget.estVisible) {
      _chargerApprovisionnements();
    }
  }

  Future<void> _initialiser() async {
    try {
      final session = await Session.fromPreferences();
      if (session == null || session.token.isEmpty) {
        throw StateError('Session utilisateur introuvable.');
      }
      final point = session.pointVenteId == null
          ? null
          : await const PointVenteRepository().obtenirParId(
              session.pointVenteId!,
            );
      final produits = await const ProduitRepository().obtenirTous();
      final sousProduits = await const SousProduitRepository().obtenirTous();
      final produitsParId = {
        for (final produit in produits) produit.id: produit,
      };
      for (final sousProduit in sousProduits) {
        final code = sousProduit.numero?.trim();
        if (code == null || code.isEmpty) continue;
        final produit = produitsParId[sousProduit.produitId];
        _libelles[code] = [
          produit?.nom ?? '',
          sousProduit.pointure,
          sousProduit.couleur,
        ].where((part) => part.trim().isNotEmpty).join(' · ');
      }
      if (!mounted) return;
      setState(() {
        _session = session;
        _pointVente = point;
        _chargement = false;
      });
      await _chargerApprovisionnements();
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'approvisionnement',
        service: 'initialisation de la page Approvision',
        erreur: e,
        stackTrace: st,
      );
      if (mounted) {
        setState(() {
          _chargement = false;
          _erreur = e.toString();
        });
      }
    }
  }

  Future<void> _chargerApprovisionnements() async {
    if (_actualisation) return;
    setState(() {
      _actualisation = true;
      _erreur = null;
    });
    try {
      final approvisionnements = await _service.obtenirApprovisionnements();
      if (!mounted) return;
      setState(() => _approvisionnements = approvisionnements);
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'approvisionnement',
        service: 'chargement de la liste des approvisionnements',
        erreur: e,
        stackTrace: st,
      );
      if (mounted) setState(() => _erreur = _messageErreur(e));
    } finally {
      if (mounted) setState(() => _actualisation = false);
    }
  }

  Future<void> _actualiserStocksLocaux() async {
    try {
      await _references.synchroniserStocks();
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'approvisionnement',
        service: 'actualisation locale des stocks après approvisionnement',
        erreur: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _nouvelApprovisionnement() async {
    final session = _session;
    final pointId = session?.pointVenteId;
    if (pointId == null || pointId <= 0) {
      _notifier(
        'Aucun point de vente n’est associé à cette session.',
        erreur: true,
      );
      return;
    }
    final point = _pointVente;
    final resultat = await Navigator.of(context).push<ApprovisionnementStock>(
      MaterialPageRoute(
        builder: (_) => ApprovisionnementCreationPage(
          boutique: point?.ville ?? session?.ville ?? 'Boutique',
          libelles: _libelles,
          requestId: _service.creerUuid(),
          utilisateurId: session!.utilisateurId,
          pointVenteId: pointId,
          onValider: (quantites, requestId) => _service.creer(
            requestId: requestId,
            quantitesParNumero: quantites,
          ),
        ),
      ),
    );
    if (resultat == null || !mounted) return;
    await _actualiserStocksLocaux();
    await _chargerApprovisionnements();
    if (mounted) {
      _notifier(
        'Approvisionnement enregistré. ${resultat.quantite} unité(s) ajoutée(s) à ${resultat.pointDeVente}.',
      );
    }
  }

  void _notifier(String message, {bool erreur = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: erreur ? Couleurs.danger : Couleurs.primaire,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _messageErreur(Object error) {
    final text = error.toString();
    if (text.contains('SocketException') ||
        text.contains('TimeoutException') ||
        text.contains('ClientException')) {
      return 'Connexion Internet requise pour consulter ou enregistrer un approvisionnement.';
    }
    return text;
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    final jour = local.day.toString().padLeft(2, '0');
    final mois = local.month.toString().padLeft(2, '0');
    final heure = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$jour/$mois/${local.year} à $heure:$minute';
  }

  void _ouvrirDetail(ApprovisionnementStock approvisionnement) {
    showDialog<void>(
      context: context,
      builder: (_) => _DetailApprovisionnementDialog(
        approvisionnement: approvisionnement,
        date: _date(approvisionnement.date),
      ),
    );
  }

  @override
  void dispose() {
    _service.fermer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalUnites = _approvisionnements.fold<int>(
      0,
      (total, item) => total + item.quantite,
    );
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _chargerApprovisionnements,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(22),
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.add_box_outlined,
                    color: Couleurs.primaire,
                    size: 25,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Approvisionnements',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Couleurs.texte,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Ajoute les quantités reçues au stock de cette boutique.',
                          style: TextStyle(fontSize: 12, color: Couleurs.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Actualiser',
                    onPressed: _actualisation
                        ? null
                        : _chargerApprovisionnements,
                    icon: _actualisation
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: _stylePrincipal,
                    onPressed: _chargement ? null : _nouvelApprovisionnement,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Nouvel approvisionnement'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _CarteResume(
                    titre: 'Approvisionnements',
                    valeur: '${_approvisionnements.length}',
                    icone: Icons.inventory_2_outlined,
                  ),
                  const SizedBox(width: 12),
                  _CarteResume(
                    titre: 'Unités ajoutées',
                    valeur: '$totalUnites',
                    icone: Icons.add_shopping_cart_outlined,
                  ),
                ],
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 12),
                _ErreurApprovisionnement(
                  message: _erreur!,
                  onRetry: _chargerApprovisionnements,
                ),
              ],
              const SizedBox(height: 14),
              if (_chargement)
                const SizedBox(
                  height: 240,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_approvisionnements.isEmpty)
                SizedBox(
                  height: 260,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _erreur == null
                              ? Icons.add_box_outlined
                              : Icons.cloud_off_outlined,
                          size: 52,
                          color: Couleurs.muted.withValues(alpha: .45),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _erreur == null
                              ? 'Aucun approvisionnement pour le moment'
                              : 'Approvisionnements indisponibles',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Couleurs.texte,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _erreur == null
                              ? 'Les entrées de stock de cette boutique apparaîtront ici.'
                              : 'Vérifie le serveur et actualise la page.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Couleurs.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ..._approvisionnements.map(
                  (approvisionnement) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _CarteApprovisionnement(
                      approvisionnement: approvisionnement,
                      date: _date(approvisionnement.date),
                      onTap: () => _ouvrirDetail(approvisionnement),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef ValiderApprovisionnement =
    Future<ApprovisionnementStock> Function(
      Map<String, int> quantites,
      String requestId,
    );

class ApprovisionnementCreationPage extends StatefulWidget {
  final String boutique;
  final Map<String, String> libelles;
  final String requestId;
  final int utilisateurId;
  final int pointVenteId;
  final ValiderApprovisionnement onValider;

  const ApprovisionnementCreationPage({
    super.key,
    required this.boutique,
    required this.libelles,
    required this.requestId,
    required this.utilisateurId,
    required this.pointVenteId,
    required this.onValider,
  });

  @override
  State<ApprovisionnementCreationPage> createState() =>
      _ApprovisionnementCreationPageState();
}

class _ApprovisionnementCreationPageState
    extends State<ApprovisionnementCreationPage> {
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
    _reprendreBrouillon();
  }

  Future<void> _reprendreBrouillon() async {
    final brouillon = await _brouillons.obtenir(
      type: 'approvisionnement',
      utilisateurId: widget.utilisateurId,
      pointVenteId: widget.pointVenteId,
    );
    if (!mounted) return;
    if (brouillon != null) {
      _requestId = brouillon.id;
      final brut = brouillon.donnees['quantites'];
      if (brut is Map)
        _quantites = brut.map(
          (k, v) => MapEntry(k.toString(), int.tryParse(v.toString()) ?? 0),
        );
      final inconnus = brouillon.donnees['inconnus'];
      if (inconnus is List)
        _codesInconnus.addAll(inconnus.map((e) => e.toString()));
      _etape = brouillon.donnees['etape'] == 1 ? 1 : 0;
    }
    setState(() => _pret = true);
    if (brouillon != null && _quantites.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Brouillon repris : ${_quantites.values.fold<int>(0, (a, b) => a + b)} scan(s) retrouvé(s).',
          ),
        ),
      );
    }
  }

  Future<void> _sauver() => _brouillons.enregistrer(
    id: _requestId,
    type: 'approvisionnement',
    utilisateurId: widget.utilisateurId,
    pointVenteId: widget.pointVenteId,
    donnees: {
      'quantites': _quantites,
      'etape': _etape,
      'inconnus': _codesInconnus.toList(),
    },
  );

  Future<void> _valider() async {
    if (_envoi || _quantites.isEmpty) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final resultat = await widget.onValider(Map.of(_quantites), _requestId);
      await _brouillons.supprimer(
        type: 'approvisionnement',
        utilisateurId: widget.utilisateurId,
        pointVenteId: widget.pointVenteId,
      );
      if (mounted) Navigator.of(context).pop(resultat);
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'approvisionnement',
        service: 'validation de l’approvisionnement',
        erreur: e,
        stackTrace: st,
      );
      if (e is ApiException && e.data is Map) {
        final codes = (e.data as Map)['codes'];
        if (codes is List)
          _codesInconnus.addAll(codes.map((code) => code.toString()));
      }
      if (mounted)
        setState(
          () => _erreur = e is ApiException && e.statusCode == 400
              ? 'Certains codes ne correspondent à aucun sous-produit. Retire-les ci-dessous puis valide à nouveau.'
              : 'L’approvisionnement n’a pas été confirmé. Tes scans sont conservés ; vérifie la connexion puis réessaie.',
        );
      await _sauver();
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  void _recommencerScan() {
    setState(() {
      _etape = 0;
      _erreur = null;
    });
    _sauver();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 680;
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
                Row(
                  children: [
                    IconButton(
                      onPressed: _envoi
                          ? null
                          : () => Navigator.maybePop(context),
                      tooltip: 'Retour',
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _etape == 0
                                ? 'Nouvel approvisionnement'
                                : 'Vérifier l’approvisionnement',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: Couleurs.texte,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _etape == 0
                                ? 'Scanne les sous-produits à ajouter au stock.'
                                : 'Vérifie les codes et les quantités avant validation.',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Couleurs.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _EtapeApprovision(
                      numero: 1,
                      active: _etape == 0,
                      titre: 'Scan',
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(Icons.chevron_right, color: Couleurs.muted),
                    ),
                    _EtapeApprovision(
                      numero: 2,
                      active: _etape == 1,
                      titre: 'Vérification',
                    ),
                  ],
                ),
                SizedBox(height: compact ? 10 : 18),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: Couleurs.blanc,
                    border: Border.all(color: Couleurs.bordure),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.store_outlined,
                        color: Couleurs.primaire,
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Boutique concernée :',
                        style: TextStyle(color: Couleurs.muted, fontSize: 12),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.boutique,
                          style: const TextStyle(
                            color: Couleurs.texte,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: compact ? 10 : 14),
                if (_etape == 0) ...[
                  Row(
                    children: [
                      _StatApprovision(
                        label: 'Unités scannées',
                        value:
                            '${_quantites.values.fold<int>(0, (a, b) => a + b)}',
                      ),
                      const SizedBox(width: 10),
                      _StatApprovision(
                        label: 'Sous-produits',
                        value: '${_quantites.length}',
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 10 : 14),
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
                      'Les quantités seront ajoutées au stock de cette boutique après confirmation du serveur.',
                      style: TextStyle(fontSize: 12, color: Couleurs.texte),
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 12),
                  Expanded(
                    child: _TableauApprovisionnement(
                      lignes: [
                        for (final code in codes)
                          _LigneTableApprovisionnement(
                            numero: code,
                            libelle: widget.libelles[code] ?? 'Sous-produit',
                            quantite: _quantites[code] ?? 0,
                          ),
                      ],
                    ),
                  ),
                ],
                if (_erreur != null) ...[
                  const SizedBox(height: 8),
                  _ErreurApprovisionnement(
                    message: _erreur!,
                    onRetry: () {},
                    compact: true,
                  ),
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
                          ? () => Navigator.maybePop(context)
                          : _recommencerScan,
                      child: Text(
                        _etape == 0 ? 'Annuler' : 'Reprendre le scan',
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: _stylePrincipal,
                      onPressed: _envoi
                          ? null
                          : _etape == 0
                          ? (_quantites.isEmpty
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
                            : 'Valider et approvisionner',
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
}

class _CarteApprovisionnement extends StatelessWidget {
  final ApprovisionnementStock approvisionnement;
  final String date;
  final VoidCallback onTap;

  const _CarteApprovisionnement({
    required this.approvisionnement,
    required this.date,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Couleurs.blanc,
    borderRadius: BorderRadius.circular(9),
    child: InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        decoration: BoxDecoration(
          border: Border.all(color: Couleurs.bordure),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Couleurs.primaire.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.add_box_outlined,
                color: Couleurs.primaire,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Approvision #${approvisionnement.id} · ${approvisionnement.pointDeVente}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Couleurs.texte,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$date  ·  ${approvisionnement.lignes.length} sous-produit(s)  ·  ${approvisionnement.totalVente} FCFA en valeur de vente',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Couleurs.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Couleurs.succes.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                '+${approvisionnement.quantite} unité(s)',
                style: const TextStyle(
                  color: Couleurs.succes,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: Couleurs.muted),
          ],
        ),
      ),
    ),
  );
}

class _DetailApprovisionnementDialog extends StatelessWidget {
  final ApprovisionnementStock approvisionnement;
  final String date;

  const _DetailApprovisionnementDialog({
    required this.approvisionnement,
    required this.date,
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    title: Text('Approvision #${approvisionnement.id}'),
    content: SizedBox(
      width: MediaQuery.sizeOf(context).width.clamp(480.0, 920.0),
      height: MediaQuery.sizeOf(context).height.clamp(380.0, 600.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PuceApprovision(
                label: 'Boutique',
                value: approvisionnement.pointDeVente,
              ),
              _PuceApprovision(
                label: 'Utilisateur',
                value: approvisionnement.utilisateur ?? '—',
              ),
              _PuceApprovision(label: 'Date', value: date),
              _PuceApprovision(
                label: 'Quantité totale',
                value: '${approvisionnement.quantite}',
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _TableauApprovisionnement(
              lignes: [
                for (final line in approvisionnement.lignes)
                  _LigneTableApprovisionnement(
                    numero: line.numero,
                    libelle: [
                      line.produit,
                      line.pointure,
                      line.couleur,
                    ].where((part) => part.trim().isNotEmpty).join(' · '),
                    quantite: line.quantite,
                    valeurRevient: line.valeurRevient,
                    valeurVente: line.valeurVente,
                  ),
              ],
              afficherMontants: true,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Revient : ${approvisionnement.totalRevient} FCFA    ·    Vente : ${approvisionnement.totalVente} FCFA    ·    Marge : ${approvisionnement.marge} FCFA',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
    actions: [
      OutlinedButton(
        style: _styleSecondaire.copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(112, 48)),
        ),
        onPressed: () => Navigator.pop(context),
        child: const Text('Fermer'),
      ),
    ],
  );
}

class _LigneTableApprovisionnement {
  final String numero;
  final String libelle;
  final int quantite;
  final int? valeurRevient;
  final int? valeurVente;

  const _LigneTableApprovisionnement({
    required this.numero,
    required this.libelle,
    required this.quantite,
    this.valeurRevient,
    this.valeurVente,
  });
}

class _TableauApprovisionnement extends StatelessWidget {
  final List<_LigneTableApprovisionnement> lignes;
  final bool afficherMontants;

  const _TableauApprovisionnement({
    required this.lignes,
    this.afficherMontants = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: lignes.isEmpty
        ? const Center(child: Text('Aucun sous-produit.'))
        : LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth < 760
                  ? 760.0
                  : constraints.maxWidth;
              final widths = afficherMontants
                  ? const <int, TableColumnWidth>{
                      0: FlexColumnWidth(1.3),
                      1: FlexColumnWidth(2.3),
                      2: FlexColumnWidth(.8),
                      3: FlexColumnWidth(1),
                      4: FlexColumnWidth(1),
                    }
                  : const <int, TableColumnWidth>{
                      0: FlexColumnWidth(1.3),
                      1: FlexColumnWidth(3),
                      2: FlexColumnWidth(1),
                    };
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SingleChildScrollView(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: width,
                      child: Table(
                        defaultVerticalAlignment:
                            TableCellVerticalAlignment.middle,
                        columnWidths: widths,
                        border: const TableBorder(
                          horizontalInside: BorderSide(
                            color: Color(0xFFEEEEEE),
                          ),
                        ),
                        children: [
                          TableRow(
                            decoration: const BoxDecoration(
                              color: Couleurs.primaire,
                            ),
                            children: [
                              _cellule('Code scanné', entete: true),
                              _cellule('Sous-produit', entete: true),
                              _cellule('Quantité', entete: true),
                              if (afficherMontants) ...[
                                _cellule('Valeur revient', entete: true),
                                _cellule('Valeur vente', entete: true),
                              ],
                            ],
                          ),
                          ...lignes.asMap().entries.map((entry) {
                            final index = entry.key;
                            final ligne = entry.value;
                            return TableRow(
                              decoration: BoxDecoration(
                                color: index.isEven
                                    ? Couleurs.blanc
                                    : const Color(0xFFF8F9FA),
                              ),
                              children: [
                                _cellule(ligne.numero, gras: true),
                                _cellule(ligne.libelle),
                                _cellule('${ligne.quantite}', gras: true),
                                if (afficherMontants) ...[
                                  _cellule('${ligne.valeurRevient ?? 0} FCFA'),
                                  _cellule('${ligne.valeurVente ?? 0} FCFA'),
                                ],
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
  );

  Widget _cellule(String value, {bool entete = false, bool gras = false}) =>
      Container(
        constraints: BoxConstraints(minHeight: entete ? 54 : 66),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        alignment: Alignment.center,
        child: Text(
          value,
          textAlign: TextAlign.center,
          softWrap: true,
          style: TextStyle(
            color: entete ? Couleurs.blanc : Couleurs.texte,
            fontSize: entete ? 13 : 14,
            fontWeight: entete || gras ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      );
}

class _CarteResume extends StatelessWidget {
  final String titre;
  final String valeur;
  final IconData icone;
  const _CarteResume({
    required this.titre,
    required this.valeur,
    required this.icone,
  });

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 190),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icone, color: Couleurs.primaire, size: 21),
        const SizedBox(width: 9),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              style: const TextStyle(fontSize: 11, color: Couleurs.muted),
            ),
            Text(
              valeur,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Couleurs.texte,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _StatApprovision extends StatelessWidget {
  final String label;
  final String value;
  const _StatApprovision({required this.label, required this.value});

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
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: Couleurs.texte,
          ),
        ),
      ],
    ),
  );
}

class _EtapeApprovision extends StatelessWidget {
  final int numero;
  final bool active;
  final String titre;
  const _EtapeApprovision({
    required this.numero,
    required this.active,
    required this.titre,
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
      '$numero. $titre',
      style: TextStyle(
        color: active ? Couleurs.blanc : Couleurs.muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _PuceApprovision extends StatelessWidget {
  final String label;
  final String value;
  const _PuceApprovision({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: Couleurs.fond,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text('$label : $value', style: const TextStyle(fontSize: 12)),
  );
}

class _ErreurApprovisionnement extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final bool compact;
  const _ErreurApprovisionnement({
    required this.message,
    required this.onRetry,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: Couleurs.danger.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: Couleurs.danger, size: 19),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: Couleurs.danger, fontSize: 12),
          ),
        ),
        if (!compact)
          TextButton(onPressed: onRetry, child: const Text('Réessayer')),
      ],
    ),
  );
}

ButtonStyle get _stylePrincipal => FilledButton.styleFrom(
  backgroundColor: Couleurs.primaire,
  foregroundColor: Couleurs.blanc,
  minimumSize: const Size(0, 50),
  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);

ButtonStyle get _styleSecondaire => OutlinedButton.styleFrom(
  foregroundColor: Couleurs.texte,
  minimumSize: const Size(0, 50),
  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
  side: const BorderSide(color: Couleurs.primaire, width: 1.3),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);
