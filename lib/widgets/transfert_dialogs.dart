import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/point_vente.dart';
import '../models/transfert_stock.dart';
import '../services/transfert_stock_service.dart';
import '../services/api/api_client.dart';
import '../services/inventaire/scanner_usb_controller.dart';
import '../services/journal_erreurs.dart';
import '../theme/couleurs.dart';

typedef QuantitesTransfertCallback =
    Future<TransfertStock> Function(
      int pointVenteDestinationId,
      Map<String, int> quantites,
      String requestId,
    );

typedef QuantitesReceptionCallback =
    Future<({TransfertStock transfert, bool confirmationRequise})> Function(
      Map<String, int> quantites,
    );

class TransfertCreationDialog extends StatefulWidget {
  final String pointDepart;
  final int pointDepartId;
  final List<PointVente> destinations;
  final Map<String, String> libelles;
  final String Function() creerUuid;
  final QuantitesTransfertCallback onCreer;

  const TransfertCreationDialog({
    super.key,
    required this.pointDepart,
    required this.pointDepartId,
    required this.destinations,
    required this.libelles,
    required this.creerUuid,
    required this.onCreer,
  });

  @override
  State<TransfertCreationDialog> createState() =>
      _TransfertCreationDialogState();
}

class _TransfertCreationDialogState extends State<TransfertCreationDialog> {
  int? _destinationId;
  Map<String, int> _quantites = {};
  bool _envoi = false;
  String? _erreur;
  late final String _uuid;

  @override
  void initState() {
    super.initState();
    _uuid = widget.creerUuid();
    if (widget.destinations.isNotEmpty) {
      _destinationId = widget.destinations.first.id;
    }
  }

  Future<void> _creer() async {
    if (_envoi || _destinationId == null || _quantites.isEmpty) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final transfert = await widget.onCreer(
        _destinationId!,
        Map.of(_quantites),
        _uuid,
      );
      if (mounted) Navigator.of(context).pop(transfert);
    } catch (e) {
      _journaliser(e, 'création transfert');
      if (mounted) setState(() => _erreur = _messageErreur(e));
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: const Text('Nouveau transfert de stock'),
      content: SizedBox(
        width: _dialogWidth(context, 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Boutique de départ : ${widget.pointDepart}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _destinationId,
              decoration: const InputDecoration(
                labelText: 'Boutique destinataire',
                border: OutlineInputBorder(),
              ),
              items: widget.destinations
                  .map(
                    (p) => DropdownMenuItem(value: p.id, child: Text(p.ville)),
                  )
                  .toList(),
              onChanged: _envoi
                  ? null
                  : (value) => setState(() => _destinationId = value),
            ),
            const SizedBox(height: 14),
            const Text(
              'Scanne les numéros des sous-produits à envoyer. Les scans répétés sont regroupés en quantité.',
              style: TextStyle(fontSize: 12, color: Couleurs.muted),
            ),
            const SizedBox(height: 8),
            TransfertScanPanel(
              libelles: widget.libelles,
              quantitesInitiales: const {},
              onChanged: (value) => setState(() => _quantites = value),
              actif: !_envoi,
            ),
            if (_erreur != null) ...[
              const SizedBox(height: 10),
              _MessageErreur(message: _erreur!),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _envoi ? null : () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton.icon(
          onPressed: _envoi || _destinationId == null || _quantites.isEmpty
              ? null
              : _creer,
          icon: _envoi
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send_outlined, size: 18),
          label: Text(_envoi ? 'Envoi…' : 'Créer le transfert'),
        ),
      ],
    );
  }
}

class TransfertReceptionDialog extends StatefulWidget {
  final TransfertStock transfert;
  final Map<String, String> libelles;
  final QuantitesReceptionCallback onReceptionner;

  const TransfertReceptionDialog({
    super.key,
    required this.transfert,
    required this.libelles,
    required this.onReceptionner,
  });

  @override
  State<TransfertReceptionDialog> createState() =>
      _TransfertReceptionDialogState();
}

class _TransfertReceptionDialogState extends State<TransfertReceptionDialog> {
  Map<String, int> _quantites = {};
  bool _envoi = false;
  String? _erreur;

  Future<void> _terminerScan() async {
    if (_envoi) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    try {
      final resultat = await widget.onReceptionner(Map.of(_quantites));
      if (mounted) Navigator.of(context).pop(resultat);
    } catch (e) {
      _journaliser(e, 'envoi réception transfert');
      if (mounted) setState(() => _erreur = _messageErreur(e));
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final attendus = {
      for (final unite in widget.transfert.unites)
        unite.numero: unite.quantiteEnvoyee,
    };
    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: const Text('Scanner la réception'),
      content: SizedBox(
        width: _dialogWidth(context, 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.transfert.pointDeVenteDepart}  →  ${widget.transfert.pointDeVenteDestination}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'Scanne tous les sous-produits reçus. Le stock destinataire ne changera qu’après validation complète.',
              style: TextStyle(fontSize: 12, color: Couleurs.muted),
            ),
            const SizedBox(height: 8),
            TransfertScanPanel(
              libelles: widget.libelles,
              attendus: attendus,
              quantitesInitiales: const {},
              onChanged: (value) => setState(() => _quantites = value),
              actif: !_envoi,
            ),
            if (_erreur != null) ...[
              const SizedBox(height: 10),
              _MessageErreur(message: _erreur!),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _envoi ? null : () => Navigator.of(context).pop(),
          child: const Text('Continuer plus tard'),
        ),
        FilledButton.icon(
          onPressed: _envoi ? null : _terminerScan,
          icon: _envoi
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.fact_check_outlined, size: 18),
          label: Text(_envoi ? 'Vérification…' : 'Terminer le scan'),
        ),
      ],
    );
  }
}

class TransfertScanPanel extends StatefulWidget {
  final Map<String, String> libelles;
  final Map<String, int> quantitesInitiales;
  final Map<String, int> attendus;
  final ValueChanged<Map<String, int>> onChanged;
  final bool actif;
  final double? height;

  const TransfertScanPanel({
    super.key,
    required this.libelles,
    required this.quantitesInitiales,
    required this.onChanged,
    this.attendus = const {},
    this.actif = true,
    this.height = 245,
  });

  @override
  State<TransfertScanPanel> createState() => _TransfertScanPanelState();
}

class _TransfertScanPanelState extends State<TransfertScanPanel> {
  late List<String> _scans;
  ScannerUsbController? _scanner;

  @override
  void initState() {
    super.initState();
    _scans = [
      for (final entry in widget.quantitesInitiales.entries)
        for (var i = 0; i < entry.value; i++) entry.key,
    ];
    _scanner = ScannerUsbController(
      onCodeScanne: _ajouterScan,
      estActif: () => mounted && widget.actif,
      onErreur: (error) {
        if (mounted) widget.onChanged(_quantitesGroupees);
      },
    )..demarrer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged(_quantitesGroupees);
    });
  }

  Future<void> _ajouterScan(String code) async {
    final numero = code.trim();
    if (numero.isEmpty || !mounted || !widget.actif) return;
    setState(() => _scans.add(numero));
    widget.onChanged(_quantitesGroupees);
  }

  Map<String, int> get _quantitesGroupees {
    final quantites = <String, int>{};
    for (final code in _scans) {
      quantites.update(code, (value) => value + 1, ifAbsent: () => 1);
    }
    return quantites;
  }

  void _retirerScan(int index) {
    if (index < 0 || index >= _scans.length) return;
    setState(() => _scans.removeAt(index));
    widget.onChanged(_quantitesGroupees);
  }

  @override
  void dispose() {
    _scanner?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _scans.length;
    return Container(
      height: widget.height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: Couleurs.fond,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Couleurs.bordure),
      ),
      child: _scans.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.qr_code_scanner, size: 38, color: Couleurs.muted),
                  SizedBox(height: 8),
                  Text(
                    'En attente du premier scan',
                    style: TextStyle(color: Couleurs.muted),
                  ),
                ],
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(10),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisExtent: 68,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: total,
              itemBuilder: (context, index) {
                final code = _scans[index];
                return Container(
                  padding: const EdgeInsets.only(left: 13, right: 5),
                  decoration: BoxDecoration(
                    color: Couleurs.blanc,
                    border: Border.all(color: Couleurs.bordure),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.qr_code_2,
                        color: Couleurs.primaire,
                        size: 21,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Couleurs.texte,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Supprimer ce scan',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.actif
                            ? () => _retirerScan(index)
                            : null,
                        icon: const Icon(
                          Icons.close,
                          size: 17,
                          color: Couleurs.danger,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

String _messageErreur(Object error) {
  if (error is SocketException ||
      error is TimeoutException ||
      error is http.ClientException) {
    return 'Connexion Internet requise. Les stocks n’ont pas été modifiés par une requête non confirmée. Réessaie lorsque le serveur est accessible.';
  }
  if (error is ApiException) return error.message;
  return error.toString();
}

void _journaliser(Object error, String service) {
  unawaited(
    JournalErreurs.enregistrer(
      type: 'transfert_stock',
      service: service,
      erreur: error,
      stackTrace: StackTrace.current,
    ),
  );
}

class _MessageErreur extends StatelessWidget {
  final String message;
  const _MessageErreur({required this.message});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Couleurs.danger.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      message,
      style: const TextStyle(color: Couleurs.danger, fontSize: 12),
    ),
  );
}

class TransfertDetailDialog extends StatefulWidget {
  final TransfertStock initial;
  final String utilisateurCourant;
  final TransfertStockService service;
  final Map<String, String> libelles;
  final VoidCallback onStockModifie;
  final VoidCallback onTransfertModifie;
  final Future<({TransfertStock transfert, bool confirmationRequise})?>
  Function(TransfertStock transfert)
  ouvrirReception;

  const TransfertDetailDialog({
    super.key,
    required this.initial,
    this.utilisateurCourant = '',
    required this.service,
    required this.libelles,
    required this.onStockModifie,
    required this.onTransfertModifie,
    required this.ouvrirReception,
  });

  @override
  State<TransfertDetailDialog> createState() => _TransfertDetailDialogState();
}

class _TransfertDetailDialogState extends State<TransfertDetailDialog> {
  late TransfertStock _transfert = widget.initial;
  bool _operation = false;
  String? _erreur;

  Future<void> _actualiser() async {
    try {
      final transfert = await widget.service.obtenirDetail(_transfert.id);
      if (!mounted) return;
      setState(() {
        _transfert = transfert;
        _erreur = null;
      });
    } catch (e) {
      _journaliser(e, 'actualisation détail transfert');
      if (mounted) setState(() => _erreur = _messageErreur(e));
    }
  }

  Future<void> _ouvrirReception() async {
    final resultat = await widget.ouvrirReception(_transfert);
    if (resultat == null || !mounted) return;
    setState(() {
      _transfert = resultat.transfert;
      _erreur = null;
    });
    widget.onTransfertModifie();
  }

  Future<bool> _confirmerDialogue({
    required String titre,
    required String message,
    required String action,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(titre),
            content: Text(message),
            actions: [
              TextButton(
                style: TextButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Retour'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                onPressed: () => Navigator.pop(context, true),
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _confirmerEcart() async {
    final oui = await _confirmerDialogue(
      titre: 'Confirmer les quantités reçues ?',
      message:
          'Cette confirmation autorisera la boutique destinataire à finaliser la réception. Le stock destinataire sera crédité avec les quantités scannées.',
      action: 'Confirmer l’écart',
    );
    if (!oui || !mounted) return;
    await _executer(() => widget.service.confirmerEcart(_transfert.id));
  }

  Future<void> _finaliser() async {
    final oui = await _confirmerDialogue(
      titre: 'Finaliser la réception ?',
      message:
          'Les quantités réellement reçues seront ajoutées au stock de destination. Cette action ne pourra pas être répétée sur le stock.',
      action: 'Finaliser',
    );
    if (!oui || !mounted) return;
    final success = await _executer(
      () => widget.service.finaliser(_transfert.id),
    );
    if (success) widget.onStockModifie();
  }

  Future<void> _annulerTransfert() async {
    final oui = await _confirmerDialogue(
      titre: 'Annuler ce transfert ?',
      message:
          'Les quantités envoyées seront remises dans le stock de départ. Cette action est réservée à la personne qui a créé le transfert.',
      action: 'Annuler le transfert',
    );
    if (!oui || !mounted) return;
    final success = await _executer(
      () => widget.service.annuler(_transfert.id),
    );
    if (success) widget.onStockModifie();
  }

  Future<bool> _executer(Future<TransfertStock> Function() action) async {
    if (_operation) return false;
    setState(() {
      _operation = true;
      _erreur = null;
    });
    try {
      final transfert = await action();
      if (!mounted) return false;
      setState(() => _transfert = transfert);
      widget.onTransfertModifie();
      return true;
    } catch (e) {
      _journaliser(e, 'action sur transfert');
      if (mounted) {
        final message = e is ApiException && e.statusCode == 404
            ? 'Le serveur connecté ne reconnaît pas encore cette action ou ce transfert. Aucune remise en stock n’a été confirmée. Le serveur doit être mis à jour avant de réessayer.'
            : _messageErreur(e);
        setState(() => _erreur = message);
      }
      return false;
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  String _libelleStatut(String statut) => switch (statut) {
    'en_cours' => 'En attente de réception',
    'attente_confirmation' => 'Confirmation de l’écart requise',
    'ecart_confirme' => 'Écart confirmé — réception à finaliser',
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

  bool get _peutAnnulerLocalement {
    final statutActif = const {
      'en_cours',
      'attente_confirmation',
      'ecart_confirme',
    }.contains(_transfert.statut);
    return statutActif &&
        (_transfert.peutAnnuler ||
            (widget.utilisateurCourant.isNotEmpty &&
                widget.utilisateurCourant.trim().toLowerCase() ==
                    _transfert.initiePar.trim().toLowerCase()));
  }

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  @override
  Widget build(BuildContext context) {
    final peutRecevoir =
        _transfert.peutReceptionner &&
        (_transfert.statut == 'en_cours' ||
            _transfert.statut == 'attente_confirmation');
    final peutFinaliser =
        _transfert.peutReceptionner && _transfert.statut == 'ecart_confirme';
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Row(
        children: [
          const Expanded(child: Text('Détail du transfert')),
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _operation ? null : _actualiser,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: _dialogWidth(context, 880),
        height: _dialogHeight(context, 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _PuceInfo(label: 'UUID', value: _transfert.id),
                _PuceInfo(
                  label: 'Départ',
                  value: _transfert.pointDeVenteDepart,
                ),
                _PuceInfo(
                  label: 'Destination',
                  value: _transfert.pointDeVenteDestination,
                ),
                _PuceInfo(label: 'Initiateur', value: _transfert.initiePar),
                _PuceInfo(
                  label: 'Téléphone initiateur',
                  value: _transfert.initieParTelephone?.isNotEmpty == true
                      ? _transfert.initieParTelephone!
                      : '—',
                ),
                _PuceInfo(
                  label: 'Réceptionnaire',
                  value: _transfert.receptionnePar ?? '—',
                ),
                _PuceInfo(
                  label: 'Téléphone réceptionnaire',
                  value: _transfert.receptionneParTelephone?.isNotEmpty == true
                      ? _transfert.receptionneParTelephone!
                      : '—',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _couleurStatut(_transfert.statut).withValues(alpha: .09),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _libelleStatut(_transfert.statut),
                style: TextStyle(
                  color: _couleurStatut(_transfert.statut),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (_peutAnnulerLocalement) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Couleurs.danger,
                    side: const BorderSide(color: Couleurs.danger, width: 1.3),
                    minimumSize: const Size(190, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  onPressed: _operation ? null : _annulerTransfert,
                  icon: const Icon(Icons.cancel_outlined, size: 19),
                  label: const Text('Annuler le transfert'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(child: _TableauDetailTransfert(unites: _transfert.unites)),
            const SizedBox(height: 8),
            Text(
              'Total envoyé : ${_transfert.totalEnvoye}    ·    Total reçu : ${_transfert.totalRecu}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_erreur != null) ...[
              const SizedBox(height: 8),
              _MessageErreur(message: _erreur!),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: Couleurs.primaire,
            side: const BorderSide(color: Couleurs.primaire, width: 1.4),
            minimumSize: const Size(112, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
            ),
          ),
          onPressed: _operation ? null : () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
        if (peutRecevoir)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Couleurs.primaire,
              foregroundColor: Couleurs.blanc,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            onPressed: _operation ? null : _ouvrirReception,
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: Text(
              _transfert.statut == 'attente_confirmation'
                  ? 'Re-scanner la réception'
                  : 'Scanner la réception',
            ),
          ),
        if (_transfert.peutConfirmerEcart)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Couleurs.primaire,
              foregroundColor: Couleurs.blanc,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            onPressed: _operation ? null : _confirmerEcart,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: const Text('Confirmer l’écart'),
          ),
        if (peutFinaliser)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Couleurs.primaire,
              foregroundColor: Couleurs.blanc,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            onPressed: _operation ? null : _finaliser,
            icon: _operation
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline, size: 18),
            label: const Text('Finaliser la réception'),
          ),
      ],
    );
  }
}

class _TableauDetailTransfert extends StatelessWidget {
  final List<UniteTransfert> unites;

  const _TableauDetailTransfert({required this.unites});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: BoxDecoration(
      color: Couleurs.blanc,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: unites.isEmpty
        ? const Center(child: Text('Aucun sous-produit dans ce transfert.'))
        : LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth < 760
                  ? 760.0
                  : constraints.maxWidth;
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
                        columnWidths: const {
                          0: FlexColumnWidth(1.3),
                          1: FlexColumnWidth(2.5),
                          2: FlexColumnWidth(.8),
                          3: FlexColumnWidth(.8),
                          4: FlexColumnWidth(.8),
                        },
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
                              _cellule('Code scanné', entete: true),
                              _cellule('Sous-produit', entete: true),
                              _cellule('Envoyé', entete: true),
                              _cellule('Reçu', entete: true),
                              _cellule('Écart', entete: true),
                            ],
                          ),
                          ...unites.asMap().entries.map((entry) {
                            final index = entry.key;
                            final unite = entry.value;
                            final difference =
                                unite.quantiteRecue - unite.quantiteEnvoyee;
                            final avecEcart = difference != 0;
                            final couleurLigne = avecEcart
                                ? Couleurs.avertissement.withValues(alpha: .09)
                                : index.isEven
                                ? Couleurs.blanc
                                : const Color(0xFFF8F9FA);
                            final libelle =
                                [unite.produit, unite.pointure, unite.couleur]
                                    .where((part) => part.trim().isNotEmpty)
                                    .join(' · ');
                            return TableRow(
                              decoration: BoxDecoration(color: couleurLigne),
                              children: [
                                _cellule(unite.numero, gras: true),
                                _cellule(
                                  libelle.isEmpty ? unite.identifiant : libelle,
                                ),
                                _cellule(
                                  '${unite.quantiteEnvoyee}',
                                  gras: true,
                                ),
                                _cellule('${unite.quantiteRecue}', gras: true),
                                _cellule(
                                  difference > 0
                                      ? '+$difference'
                                      : '$difference',
                                  gras: true,
                                  couleurTexte: avecEcart
                                      ? Couleurs.danger
                                      : Couleurs.texte,
                                ),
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

  Widget _cellule(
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

class _PuceInfo extends StatelessWidget {
  final String label;
  final String value;
  const _PuceInfo({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: Couleurs.fond,
      border: Border.all(color: Couleurs.bordure),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text('$label : $value', style: const TextStyle(fontSize: 12)),
  );
}

double _dialogWidth(BuildContext context, double maximum) {
  final largeurEcran = MediaQuery.sizeOf(context).width;
  return largeurEcran > maximum + 48
      ? maximum
      : (largeurEcran - 48).clamp(0.0, maximum).toDouble();
}

double _dialogHeight(BuildContext context, double maximum) {
  final hauteurEcran = MediaQuery.sizeOf(context).height;
  return (hauteurEcran - 190).clamp(280.0, maximum).toDouble();
}
