import 'dart:async';

import 'package:flutter/material.dart';

import '../models/point_vente.dart';
import '../models/session.dart';
import '../models/transfert_stock.dart';
import '../repositories/point_vente_repository.dart';
import '../repositories/produit_repository.dart';
import '../repositories/sous_produit_repository.dart';
import '../services/journal_erreurs.dart';
import '../services/synchronisation/donnees_reference_service.dart';
import '../services/transfert_stock_service.dart';
import '../theme/couleurs.dart';
import 'transfert_operation_pages.dart';
import '../widgets/transfert_dialogs.dart';

class TransfertPage extends StatefulWidget {
  final bool estVisible;

  const TransfertPage({super.key, this.estVisible = true});

  @override
  State<TransfertPage> createState() => _TransfertPageState();
}

class _TransfertPageState extends State<TransfertPage> {
  final TransfertStockService _service = TransfertStockService();
  final DonneesReferenceService _references = DonneesReferenceService();

  Session? _session;
  List<TransfertStock> _transferts = [];
  List<PointVente> _pointsVente = [];
  final Map<String, String> _libelles = {};

  bool _chargement = true;
  bool _chargementTransfert = false;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _initialiser();
  }

  @override
  void didUpdateWidget(covariant TransfertPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.estVisible && widget.estVisible) {
      _chargerTransferts();
    }
  }

  Future<void> _initialiser() async {
    try {
      final session = await Session.fromPreferences();
      if (session == null || session.token.isEmpty) {
        throw StateError('Session utilisateur introuvable.');
      }
      _session = session;
      final points = await const PointVenteRepository().obtenirTous();
      final produits = await const ProduitRepository().obtenirTous();
      final sousProduits = await const SousProduitRepository().obtenirTous();
      final produitsParId = {for (final p in produits) p.id: p};
      for (final sousProduit in sousProduits) {
        final numero = sousProduit.numero?.trim();
        if (numero == null || numero.isEmpty) continue;
        final produit = produitsParId[sousProduit.produitId];
        final parties = [
          produit?.nom ?? '',
          sousProduit.pointure,
          sousProduit.couleur,
        ].where((part) => part.trim().isNotEmpty);
        _libelles[numero] = parties.join(' · ');
      }
      if (!mounted) return;
      setState(() {
        _pointsVente = points;
        _chargement = false;
      });
      await _chargerTransferts();
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'transfert_stock',
        service: 'initialisation écran transfert',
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

  Future<void> _chargerTransferts() async {
    if (_chargementTransfert) return;
    setState(() {
      _chargementTransfert = true;
      _erreur = null;
    });
    try {
      final transferts = await _service.obtenirTransferts();
      if (!mounted) return;
      setState(() {
        _transferts = transferts;
        _erreur = null;
      });
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'transfert_stock',
        service: 'chargement liste des transferts',
        erreur: e,
        stackTrace: st,
      );
      if (mounted) setState(() => _erreur = _messageErreur(e));
    } finally {
      if (mounted) setState(() => _chargementTransfert = false);
    }
  }

  Future<void> _actualiserStocksLocaux() async {
    try {
      await _references.synchroniserStocks();
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'transfert_stock',
        service: 'mise à jour locale des stocks après transfert',
        erreur: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _ouvrirCreation() async {
    final session = _session;
    final pointDepartId = session?.pointVenteId;
    if (pointDepartId == null) {
      _notifier(
        'Aucun point de vente de départ associé à cette session.',
        erreur: true,
      );
      return;
    }
    final destinations = _pointsVente
        .where((point) => point.id != pointDepartId)
        .toList();
    if (destinations.isEmpty) {
      _notifier('Aucun autre point de vente disponible.', erreur: true);
      return;
    }

    PointVente? pointDepart;
    for (final point in _pointsVente) {
      if (point.id == pointDepartId) {
        pointDepart = point;
        break;
      }
    }
    final transfert = await Navigator.of(context).push<TransfertStock>(
      MaterialPageRoute(
        builder: (context) => TransfertCreationPage(
          pointDepart: pointDepart?.ville ?? session?.ville ?? '',
          pointDepartId: pointDepartId,
          destinations: destinations,
          libelles: _libelles,
          requestId: _service.creerUuid(),
          utilisateurId: session!.utilisateurId,
          onValider: (destinationId, quantites, requestId) async {
            return _service.creerTransfert(
              pointDeVenteDestinationId: destinationId,
              quantitesParNumero: quantites,
              idempotencyId: requestId,
            );
          },
        ),
      ),
    );
    if (transfert != null && mounted) {
      _notifier('Transfert créé. Le stock de départ a été débité.');
      unawaited(_actualiserStocksLocaux());
      await _chargerTransferts();
      if (mounted) _ouvrirDetail(transfert);
    }
  }

  Future<void> _ouvrirDetail(TransfertStock transfert) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => TransfertDetailDialog(
        initial: transfert,
        utilisateurCourant: _session?.username ?? '',
        service: _service,
        libelles: _libelles,
        onStockModifie: () => unawaited(_actualiserStocksLocaux()),
        onTransfertModifie: () => unawaited(_chargerTransferts()),
        ouvrirReception: (transfert) => Navigator.of(context)
            .push<({TransfertStock transfert, bool confirmationRequise})>(
              MaterialPageRoute(
                builder: (context) => TransfertReceptionPage(
                  transfert: transfert,
                  libelles: _libelles,
                  utilisateurId: _session?.utilisateurId ?? 0,
                  pointVenteId: _session?.pointVenteId ?? 0,
                  onValider: (quantites) async {
                    final result = await _service.envoyerReception(
                      transfertId: transfert.id,
                      quantitesParNumero: quantites,
                    );
                    if (result.transfert.statut == 'termine') {
                      unawaited(_actualiserStocksLocaux());
                    }
                    return result;
                  },
                ),
              ),
            ),
      ),
    );
    if (mounted) await _chargerTransferts();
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

  String _messageErreur(Object e) {
    final text = e.toString();
    if (text.contains('SocketException') ||
        text.contains('TimeoutException') ||
        text.contains('ClientException')) {
      return 'Connexion Internet requise pour consulter et gérer les transferts.';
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

  String _statut(String statut) => switch (statut) {
    'en_cours' => 'En cours',
    'attente_confirmation' => 'Écart à confirmer',
    'ecart_confirme' => 'À finaliser',
    'termine' => 'Terminé',
    'annule' => 'Annulé',
    _ => statut,
  };

  Color _couleurStatut(String statut) => switch (statut) {
    'termine' => Couleurs.succes,
    'annule' => Couleurs.muted,
    'attente_confirmation' => Couleurs.avertissement,
    'ecart_confirme' => Couleurs.information,
    _ => Couleurs.primaire,
  };

  @override
  void dispose() {
    _service.fermer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalEnCours = _transferts
        .where((t) => t.statut != 'termine' && t.statut != 'annule')
        .length;
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _chargerTransferts,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(22),
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.local_shipping_outlined,
                    color: Couleurs.primaire,
                    size: 25,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Transferts de stock',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Couleurs.texte,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Envoie et réceptionne des sous-produits entre boutiques.',
                          style: TextStyle(fontSize: 12, color: Couleurs.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Actualiser',
                    onPressed: _chargementTransfert ? null : _chargerTransferts,
                    icon: _chargementTransfert
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _chargement ? null : _ouvrirCreation,
                    style: FilledButton.styleFrom(
                      foregroundColor: Couleurs.blanc,
                      backgroundColor: Couleurs.primaire,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Nouveau transfert'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _CarteResume(
                    titre: 'Transferts affichés',
                    valeur: '${_transferts.length}',
                    icone: Icons.swap_horiz,
                  ),
                  const SizedBox(width: 12),
                  _CarteResume(
                    titre: 'À traiter',
                    valeur: '$totalEnCours',
                    icone: Icons.pending_actions_outlined,
                  ),
                ],
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 12),
                _ErreurPage(message: _erreur!, onRetry: _chargerTransferts),
              ],
              const SizedBox(height: 14),
              if (_chargement)
                const SizedBox(
                  height: 240,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_transferts.isEmpty)
                SizedBox(
                  height: 260,
                  child: _EtatVide(
                    chargement: _chargementTransfert,
                    erreur: _erreur,
                  ),
                )
              else
                ..._transferts.map(
                  (transfert) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _CarteTransfert(
                      transfert: transfert,
                      date: _date(transfert.dateCreation),
                      statut: _statut(transfert.statut),
                      couleur: _couleurStatut(transfert.statut),
                      onTap: () => _ouvrirDetail(transfert),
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

class _CarteTransfert extends StatelessWidget {
  final TransfertStock transfert;
  final String date;
  final String statut;
  final Color couleur;
  final VoidCallback onTap;

  const _CarteTransfert({
    required this.transfert,
    required this.date,
    required this.statut,
    required this.couleur,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Couleurs.blanc,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        decoration: BoxDecoration(
          border: Border.all(color: Couleurs.bordure),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: couleur.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(Icons.swap_horiz, color: couleur),
            ),
            const SizedBox(width: 13),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${transfert.pointDeVenteDepart}  →  ${transfert.pointDeVenteDestination}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Couleurs.texte,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'UUID ${transfert.id}  ·  $date',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Couleurs.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Text(
              '${transfert.totalEnvoye} envoyé(s)  ·  ${transfert.totalRecu} reçu(s)',
              style: const TextStyle(fontSize: 12, color: Couleurs.texte),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: couleur.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                statut,
                style: TextStyle(
                  color: couleur,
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
    constraints: const BoxConstraints(minWidth: 185),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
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

class _EtatVide extends StatelessWidget {
  final bool chargement;
  final String? erreur;
  const _EtatVide({required this.chargement, required this.erreur});

  @override
  Widget build(BuildContext context) {
    final horsConnexion =
        erreur?.startsWith('Connexion Internet requise') ?? false;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            erreur == null
                ? Icons.local_shipping_outlined
                : horsConnexion
                ? Icons.cloud_off_outlined
                : Icons.cloud_sync_outlined,
            size: 52,
            color: Couleurs.muted.withValues(alpha: .45),
          ),
          const SizedBox(height: 12),
          Text(
            erreur == null
                ? 'Aucun transfert pour le moment'
                : horsConnexion
                ? 'Connexion au serveur impossible'
                : 'API des transferts indisponible',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Couleurs.texte,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            erreur == null
                ? 'Les transferts de cette boutique apparaîtront ici.'
                : horsConnexion
                ? 'Vérifie Internet puis actualise la page.'
                : 'Le serveur répond, mais sa route API des transferts est introuvable. Vérifie son URL et son déploiement.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Couleurs.muted),
          ),
        ],
      ),
    );
  }
}

class _ErreurPage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErreurPage({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
        TextButton(onPressed: onRetry, child: const Text('Réessayer')),
      ],
    ),
  );
}
