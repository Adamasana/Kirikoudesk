import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'services/synchronisation/synchronisation_incrementale_service.dart';

import 'core/database/database_helper.dart';
import 'pages/connexion_page.dart';
import 'pages/dashboard_page.dart';
import 'pages/caisse_page.dart';
import 'pages/factures_page.dart';
import 'pages/produit_page.dart';
import 'pages/inventaire_page.dart';
import 'pages/transfert_page.dart';
import 'pages/approvisionnement_page.dart';
import 'repositories/authentification_repository.dart';
import 'repositories/commande_repository.dart';
import 'services/journal_erreurs.dart';
import 'services/journal_demarrage.dart';
import 'services/rapport_erreurs_service.dart';
import 'services/session_expiree.dart';
import 'services/api/api_client.dart';
import 'services/synchronisation/synchronisation_globale_service.dart';
import 'services/synchronisation/synchronisation_connexion_service.dart';
import 'models/desktop_permissions.dart';
import 'services/desktop_permissions_service.dart';
import 'widgets/menu_lateral.dart';
import 'theme/couleurs.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(
      JournalDemarrage.ecrire(
        'flutter_error',
        detail: '${details.exception.runtimeType}: ${details.exception}',
      ),
    );
    unawaited(
      JournalErreurs.enregistrer(
        type: 'FlutterError',
        service: 'Flutter',
        erreur: details.exception,
        stackTrace: details.stack,
      ),
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(
      JournalDemarrage.ecrire(
        'dart_runtime_error',
        detail: '${error.runtimeType}: $error',
      ),
    );
    unawaited(
      JournalErreurs.enregistrer(
        type: 'PlatformError',
        service: 'Dart runtime',
        erreur: error,
        stackTrace: stack,
      ),
    );
    return true;
  };

  unawaited(JournalDemarrage.ecrire('lancement_flutter'));

  // Afficher la fenêtre avant tout accès disque ou lecture de session.
  // Les étapes longues s'exécutent ensuite dans DemarragePage avec un état visible.
  unawaited(RapportErreursService.transmettre());
  Timer.periodic(const Duration(minutes: 5), (_) {
    unawaited(RapportErreursService.transmettre());
  });

  runApp(const KirikouBF());
}

class KirikouBF extends StatelessWidget {
  const KirikouBF({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'KirikouBF',
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Inter',
        scaffoldBackgroundColor: Couleurs.fond,
        colorScheme: ColorScheme.fromSeed(seedColor: Couleurs.primaire),
      ),
      home: const DemarragePage(),
    );
  }
}

// ============================================================
// PAGE DE DEMARRAGE
// ============================================================

class DemarragePage extends StatefulWidget {
  const DemarragePage({super.key});

  @override
  State<DemarragePage> createState() => _DemarragePageState();
}

class _DemarragePageState extends State<DemarragePage> {
  final AuthentificationRepository _authentificationRepository =
      AuthentificationRepository();
  String _etape = 'Préparation du logiciel';
  String? _erreur;
  Object? _erreurTechnique;
  bool _enCours = false;
  bool _etapeLongue = false;
  Timer? _surveillanceEtape;
  DateTime? _debutEtape;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_verifierSession());
    });
  }

  Future<void> _verifierSession() async {
    if (_enCours) return;
    setState(() {
      _enCours = true;
      _erreur = null;
      _erreurTechnique = null;
    });
    _suivreEtape('Initialisation des données locales');
    try {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      _suivreEtape('Ouverture des données locales');
      await DatabaseHelper.obtenirBaseAvecRecuperation();
      if (DatabaseHelper.baseReconstruite) {
        final cause =
            DatabaseHelper.erreurBaseReparee ??
            StateError('SQLite a demandé une reconstruction de la base.');
        await JournalErreurs.enregistrer(
          type: 'sqlite_base_reconstruite',
          service: 'réparation automatique au démarrage',
          erreur: cause,
          stackTrace: DatabaseHelper.pileErreurBaseReparee,
          contexte: {
            'etape_demarrage': 'ouverture SQLite',
            'chemin_sqlite': DatabaseHelper.cheminBaseActif,
            'action': 'base locale supprimée et recréée',
          },
        );
        unawaited(
          JournalDemarrage.ecrire(
            'sqlite_reconstruite',
            detail:
                'La base illisible a été recréée; une synchronisation complète sera requise.',
          ),
        );
        final preferences = await SharedPreferences.getInstance().timeout(
          const Duration(seconds: 10),
        );
        await preferences
            .setBool('catalogue_initialise', false)
            .timeout(const Duration(seconds: 10));
        await _effacerSessionLocale(preferences);
        DatabaseHelper.confirmerBaseReconstruite();
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => const ConnexionPage(
              erreurInitiale:
                  'Les données locales ont été reconstruites. Connecte-toi pour recharger les données de ta boutique.',
            ),
          ),
        );
        return;
      }

      _suivreEtape('Lecture de la session');
      final session = await _authentificationRepository.obtenirSession();
      if (!mounted) return;
      if (session != null && session.token.isNotEmpty) {
        unawaited(JournalDemarrage.ecrire('session_presente'));
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) =>
                const ApplicationPage(synchronisationInitialeFaite: false),
          ),
        );
      } else {
        unawaited(JournalDemarrage.ecrire('aucune_session_locale'));
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const ConnexionPage()),
        );
      }
    } catch (erreur, pile) {
      unawaited(
        JournalDemarrage.ecrire(
          'echec_demarrage',
          detail: '$_etape — ${erreur.runtimeType}: $erreur',
        ),
      );
      unawaited(
        JournalErreurs.enregistrer(
          type: _etape.contains('session')
              ? 'lecture_session'
              : 'initialisation_sqlite',
          service: _etape,
          erreur: erreur,
          stackTrace: pile,
          contexte: {
            'etape_demarrage': _etape,
            'plateforme': 'Windows desktop',
            'version_platforme': Platform.operatingSystemVersion,
            'chemin_sqlite': DatabaseHelper.cheminBaseActif,
            if (_debutEtape != null)
              'duree_etape_secondes': DateTime.now()
                  .difference(_debutEtape!)
                  .inSeconds,
          },
        ),
      );
      if (mounted) {
        setState(() {
          _erreurTechnique = erreur;
          _erreur = _messageDemarrage(erreur);
        });
      }
    } finally {
      _surveillanceEtape?.cancel();
      if (mounted) setState(() => _enCours = false);
    }
  }

  void _suivreEtape(String valeur) {
    _surveillanceEtape?.cancel();
    setState(() {
      _etape = valeur;
      _etapeLongue = false;
    });
    _debutEtape = DateTime.now();
    unawaited(JournalDemarrage.ecrire(valeur));
    _surveillanceEtape = Timer(const Duration(seconds: 25), () {
      if (!mounted || !_enCours) return;
      setState(() => _etapeLongue = true);
      unawaited(JournalDemarrage.ecrire('etape_trop_longue', detail: valeur));
    });
  }

  String _messageDemarrage(Object erreur) {
    if (_etape.contains('session')) {
      return 'La session enregistrée n’a pas pu être lue. Réessaie ou retourne à la connexion.';
    }
    if (DatabaseHelper.peutProposerReinitialisation(erreur)) {
      return 'Les données locales ne peuvent pas être ouvertes. Réessaie ou reconstruis la base locale.';
    }
    return 'Le logiciel n’a pas pu préparer ses données locales. Réessaie; si le problème continue, transmets le rapport au développeur.';
  }

  Future<void> _reconstruireBaseLocale() async {
    if (_enCours) return;
    setState(() {
      _enCours = true;
      _erreur = null;
    });
    _suivreEtape('Reconstruction des données locales');
    try {
      await DatabaseHelper.reinitialiserBase();
      await DatabaseHelper.obtenirBase();
      final preferences = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 10),
      );
      await preferences
          .setBool('catalogue_initialise', false)
          .timeout(const Duration(seconds: 10));
      await _effacerSessionLocale(preferences);
      DatabaseHelper.confirmerBaseReconstruite();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => const ConnexionPage(
            erreurInitiale:
                'La base locale a été reconstruite. Connecte-toi pour recharger les données de ta boutique.',
          ),
        ),
      );
    } catch (erreur, pile) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'reconstruction_base_locale',
          service: _etape,
          erreur: erreur,
          stackTrace: pile,
          contexte: {'etape_demarrage': _etape},
        ),
      );
      if (mounted) {
        setState(() {
          _erreur =
              'La base locale n’a pas pu être reconstruite. Réessaie ou contacte le développeur.';
        });
      }
    } finally {
      _surveillanceEtape?.cancel();
      if (mounted) setState(() => _enCours = false);
    }
  }

  Future<void> _effacerSessionLocale(SharedPreferences preferences) async {
    final cles = preferences
        .getKeys()
        .where((cle) => cle.startsWith('auth_'))
        .toList(growable: false);
    for (final cle in cles) {
      await preferences.remove(cle).timeout(const Duration(seconds: 10));
    }
  }

  void _retourConnexion() {
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute(builder: (_) => const ConnexionPage()));
  }

  @override
  void dispose() {
    _surveillanceEtape?.cancel();
    _authentificationRepository.fermer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PagePreparation(
      etape: _etape,
      erreur: _erreur,
      enCours: _enCours,
      etapeLongue: _etapeLongue,
      onReessayer: _verifierSession,
      onRetourConnexion: _retourConnexion,
      onReconstruireBase:
          _erreurTechnique != null &&
              DatabaseHelper.peutProposerReinitialisation(_erreurTechnique!)
          ? _reconstruireBaseLocale
          : null,
    );
  }
}

class PagePreparation extends StatelessWidget {
  final String etape;
  final String? erreur;
  final bool enCours;
  final bool etapeLongue;
  final VoidCallback onReessayer;
  final VoidCallback? onRetourConnexion;
  final VoidCallback? onReconstruireBase;

  const PagePreparation({
    super.key,
    required this.etape,
    required this.erreur,
    required this.enCours,
    required this.etapeLongue,
    required this.onReessayer,
    this.onRetourConnexion,
    this.onReconstruireBase,
  });

  @override
  Widget build(BuildContext context) {
    final echoue = erreur != null;
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            margin: const EdgeInsets.all(28),
            color: Couleurs.blanc,
            elevation: 1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Couleurs.bordure),
            ),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.storefront_outlined,
                    size: 42,
                    color: Couleurs.primaire,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'KirikouBF prépare votre espace',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Couleurs.texte,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!echoue) ...[
                    const CircularProgressIndicator(color: Couleurs.primaire),
                    const SizedBox(height: 18),
                    Text(etape, textAlign: TextAlign.center),
                    if (etapeLongue) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'Cette étape prend plus de temps que prévu. Les pages de travail resteront fermées tant que les données ne seront pas prêtes.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ] else ...[
                    Text(erreur!, textAlign: TextAlign.center),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: enCours ? null : onReessayer,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Réessayer'),
                        ),
                        if (onReconstruireBase != null)
                          OutlinedButton.icon(
                            onPressed: enCours ? null : onReconstruireBase,
                            icon: const Icon(Icons.restart_alt),
                            label: const Text('Reconstruire la base locale'),
                          ),
                        if (onRetourConnexion != null)
                          TextButton(
                            onPressed: enCours ? null : onRetourConnexion,
                            child: const Text('Retour à la connexion'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// APPLICATION PRINCIPALE
// ============================================================

class ApplicationPage extends StatefulWidget {
  final bool premiereConnexion;
  final bool synchronisationInitialeFaite;
  final bool sessionSauvegardee;

  const ApplicationPage({
    super.key,
    this.premiereConnexion = false,
    this.synchronisationInitialeFaite = false,
    this.sessionSauvegardee = true,
  });

  @override
  State<ApplicationPage> createState() => _ApplicationPageState();
}

class _ApplicationPageState extends State<ApplicationPage> {
  int _indexActif = 0;
  bool _menuOuvert = true;
  bool _permissionsChargement = true;
  bool _demarrageTermine = false;
  bool _preparationEnCours = false;
  bool _preparationLongue = false;
  String _etapePreparation = 'Préparation du compte';
  String? _erreurPreparation;
  DateTime? _debutEtapePreparation;
  DesktopPermissions _permissions = const DesktopPermissions(<String, bool>{});

  // ============================================================
  // SYNCHRONISATION INCREMENTALE
  // ============================================================

  late final SynchronisationIncrementaleService
  _synchronisationIncrementaleService;

  Timer? _timerSynchronisationIncrementale;
  Timer? _surveillancePreparation;
  bool _synchronisationArrierePlanEnCours = false;
  StreamSubscription<void>? _sessionExpireeSubscription;

  // ============================================================
  // CLÉ DE LA PAGE CAISSE
  // ============================================================

  final GlobalKey<CaissePageState> _caissePageKey =
      GlobalKey<CaissePageState>();

  // ============================================================
  // CLÉ DE LA PAGE FACTURES
  // ============================================================

  final GlobalKey<FacturesPageState> _facturesPageKey =
      GlobalKey<FacturesPageState>();

  // ============================================================
  // CLÉ DE LA PAGE DASHBOARD
  // ============================================================

  final GlobalKey<DashboardPageState> _dashboardPageKey =
      GlobalKey<DashboardPageState>();

  final GlobalKey<ProduitPageState> _produitPageKey =
      GlobalKey<ProduitPageState>();

  // ============================================================
  // CONSERVATION DES PAGES
  // ============================================================

  // Les pages sont créées uniquement lorsqu'on les ouvre
  // pour la première fois.
  //
  // Une fois créées, elles restent conservées dans l'IndexedStack.
  //
  // Cela évite de détruire l'état d'une page lorsqu'on change
  // de menu.

  final List<Widget?> _pages = List<Widget?>.filled(7, null);

  final List<String> _titres = const [
    'Dashboard',
    'Caisse',
    'Factures',
    'Produit',
    'Inventaire',
    'Transfert',
    'Approvision',
  ];

  final List<String> _sousTitres = const [
    'Vue d’ensemble de votre activité.',
    'Gérez vos ventes.',
    'Consultez et gérez vos factures.',
    'Gérez vos produits.',
    'Scannez et enregistrez les articles de votre inventaire.',
    'Transférez du stock entre vos points de vente.',
    'Ajoutez des sous-produits au stock de cette boutique.',
  ];

  @override
  void initState() {
    super.initState();

    _sessionExpireeSubscription = SessionExpiree.evenements.listen((_) {
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ConnexionPage()),
        (route) => false,
      );
    });

    // Initialisation du service de synchronisation incrémentale.
    _synchronisationIncrementaleService = SynchronisationIncrementaleService();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_preparerApplication());
    });

    // Synchronisation automatique toutes les 5 minutes.
    _timerSynchronisationIncrementale = Timer.periodic(
      const Duration(minutes: 5),
      (_) {
        if (!mounted) return;
        _rafraichirDroitsEtSynchroniser();
      },
    );
  }

  Future<void> _chargerAutorisations({bool strict = false}) async {
    final service = DesktopPermissionsService();
    try {
      final autorisations = await service.charger().timeout(
        const Duration(seconds: 25),
      );
      if (!mounted) return;
      setState(() {
        _permissions = autorisations;
        _permissionsChargement = false;
        for (var i = 0; i < _pages.length; i++) {
          if (!autorisations.indicesAutorises.contains(i)) _pages[i] = null;
        }
        if (!autorisations.autorise(_nomMenu(_indexActif))) {
          _indexActif = autorisations.indicesAutorises.isEmpty
              ? -1
              : autorisations.indicesAutorises.first;
        }
        if (_indexActif >= 0 && _pages[_indexActif] == null) {
          _pages[_indexActif] = _creerPage(_indexActif);
        }
      });
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'autorisations_desktop',
          service: 'chargement des droits',
          erreur: e,
          stackTrace: st,
        ),
      );
      if (mounted) setState(() => _permissionsChargement = false);
      if (strict) rethrow;
    } finally {
      await service.fermer();
    }
  }

  Future<void> _preparerApplication() async {
    if (_preparationEnCours || _demarrageTermine) return;
    setState(() {
      _preparationEnCours = true;
      _erreurPreparation = null;
    });
    try {
      if (!widget.premiereConnexion && !widget.synchronisationInitialeFaite) {
        _marquerEtape('Vérification de la session');
        await _verifierSessionAuServeur();
      }

      _marquerEtape('Chargement des autorisations');
      await _chargerAutorisations(strict: true);
      if (!mounted) return;

      if (!_permissions.aUnAcces) {
        _terminerPreparation();
        return;
      }

      SharedPreferences? preferences;
      var catalogueInitialise = false;
      try {
        preferences = await SharedPreferences.getInstance().timeout(
          const Duration(seconds: 10),
        );
        catalogueInitialise = preferences.get('catalogue_initialise') == true;
      } catch (erreur, pile) {
        // La session reçue de Django reste exploitable en mémoire. Un cache
        // local illisible doit seulement forcer le rechargement du catalogue.
        await JournalErreurs.enregistrer(
          type: 'stockage_local',
          service: 'lecture du repère de catalogue',
          erreur: erreur,
          stackTrace: pile,
        );
      }
      final chargementGlobal = widget.premiereConnexion || !catalogueInitialise;

      if (chargementGlobal) {
        _marquerEtape('Synchronisation complète des données de la boutique');
        final synchronisation = SynchronisationConnexionService();
        try {
          await synchronisation.synchroniserApresConnexion();
          await _marquerCatalogueInitialise(preferences);
        } finally {
          synchronisation.fermer();
        }
      } else {
        _marquerEtape('Mise à jour des produits et des stocks');
        try {
          await _synchroniserIncrementalement();
        } catch (erreur, pile) {
          // Une ancienne fiche référencée par une commande peut empêcher
          // SQLite de remplacer le catalogue. Dans ce cas, reprendre le
          // parcours global déjà prévu : tenter les commandes, les signaler
          // si Django les refuse, puis recharger le catalogue proprement.
          if (!erreur.toString().contains('ligne(s) de commande')) rethrow;

          await JournalErreurs.enregistrer(
            type: 'recuperation_conflit_catalogue',
            service: 'synchronisation incrémentale au démarrage',
            erreur: erreur,
            stackTrace: pile,
            contexte: const {
              'action': 'reprise globale avec traitement des commandes locales',
            },
          );
          _marquerEtape('Réparation du catalogue et des commandes locales');
          final synchronisation = SynchronisationConnexionService();
          try {
            await synchronisation.synchroniserApresConnexion();
            await _marquerCatalogueInitialise(preferences);
          } finally {
            synchronisation.fermer();
          }
        }
      }

      if (!mounted) return;
      unawaited(JournalDemarrage.ecrire('catalogue_pret'));
      _terminerPreparation();
    } catch (erreur, pile) {
      unawaited(
        JournalDemarrage.ecrire(
          'echec_synchronisation_demarrage',
          detail: '$_etapePreparation — ${erreur.runtimeType}: $erreur',
        ),
      );
      unawaited(
        JournalErreurs.enregistrer(
          type: 'preparation_application',
          service: _etapePreparation,
          erreur: erreur,
          stackTrace: pile,
          contexte: {
            'etape_demarrage': _etapePreparation,
            'premiere_connexion': widget.premiereConnexion,
            'version_base_sqlite': DatabaseHelper.versionBase,
            'plateforme': 'Windows desktop',
            'version_platforme': Platform.operatingSystemVersion,
            'chemin_sqlite': DatabaseHelper.cheminBaseActif,
            if (_debutEtapePreparation != null)
              'duree_etape_secondes': DateTime.now()
                  .difference(_debutEtapePreparation!)
                  .inSeconds,
          },
        ),
      );
      if (mounted) {
        setState(() {
          _erreurPreparation =
              'Les données de la boutique ne sont pas prêtes. Vérifie la connexion Internet puis réessaie. Les pages de travail resteront fermées jusque-là.';
        });
      }
    } finally {
      _surveillancePreparation?.cancel();
      if (mounted) setState(() => _preparationEnCours = false);
    }
  }

  void _marquerEtape(String valeur) {
    _surveillancePreparation?.cancel();
    if (mounted) {
      setState(() {
        _etapePreparation = valeur;
        _preparationLongue = false;
      });
    }
    _debutEtapePreparation = DateTime.now();
    unawaited(JournalDemarrage.ecrire(valeur));
    _surveillancePreparation = Timer(const Duration(seconds: 30), () {
      if (!mounted || !_preparationEnCours) return;
      setState(() => _preparationLongue = true);
      unawaited(
        JournalDemarrage.ecrire('etape_synchronisation_longue', detail: valeur),
      );
    });
  }

  void _terminerPreparation() {
    if (!mounted) return;
    setState(() {
      _demarrageTermine = true;
      _erreurPreparation = null;
      _permissionsChargement = false;
    });
    if (!widget.sessionSauvegardee) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Connexion réussie. La session n’a pas pu être enregistrée sur cet ordinateur; '
              'tu devras te reconnecter après la fermeture du logiciel.',
            ),
            duration: Duration(seconds: 8),
          ),
        );
      });
    }
  }

  Future<void> _marquerCatalogueInitialise(
    SharedPreferences? preferences,
  ) async {
    if (preferences == null) return;
    try {
      await preferences
          .setBool('catalogue_initialise', true)
          .timeout(const Duration(seconds: 5));
    } catch (erreur, pile) {
      await JournalErreurs.enregistrer(
        type: 'stockage_local',
        service: 'enregistrement du repère de catalogue',
        erreur: erreur,
        stackTrace: pile,
      );
    }
  }

  Future<void> _rafraichirDroitsEtSynchroniser() async {
    if (!_demarrageTermine) return;
    await _chargerAutorisations();
    await _demarrerSynchronisationArrierePlan();
  }

  String _nomMenu(int index) => const [
    'dashboard',
    'caisse',
    'factures',
    'produit',
    'inventaire',
    'transfert',
    'approvision',
  ][index.clamp(0, 6).toInt()];

  Future<void> _demarrerSynchronisationArrierePlan() async {
    if (_synchronisationArrierePlanEnCours ||
        !_demarrageTermine ||
        _permissionsChargement ||
        !_permissions.peutSynchroniserCatalogue) {
      return;
    }
    _synchronisationArrierePlanEnCours = true;
    try {
      await _synchroniserIncrementalement();
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'synchronisation',
          service: 'synchronisation incrémentale automatique',
          erreur: e,
          stackTrace: st,
          contexte: {'etape': 'mise à jour automatique du catalogue'},
        ),
      );
    } finally {
      _synchronisationArrierePlanEnCours = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_demarrageTermine) {
      return PagePreparation(
        etape: _etapePreparation,
        erreur: _erreurPreparation,
        enCours: _preparationEnCours,
        etapeLongue: _preparationLongue,
        onReessayer: _preparerApplication,
      );
    }
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: LayoutBuilder(
        builder: (context, contraintes) {
          final largeur = contraintes.maxWidth;
          final petitEcran = largeur <= 768;

          if (petitEcran) {
            return _construireVersionMobile();
          }

          return _construireVersionDesktop();
        },
      ),
    );
  }

  Future<void> _verifierSessionAuServeur() async {
    final client = ApiClient();
    try {
      await client.get('/user/');
    } catch (e, st) {
      unawaited(
        JournalErreurs.enregistrer(
          type: 'api',
          service: 'validation de session',
          erreur: e,
          stackTrace: st,
        ),
      );
    } finally {
      client.fermer();
    }
  }

  // ============================================================
  // CRÉER UNE PAGE
  // ============================================================

  Widget _creerPage(int index) {
    switch (index) {
      case 0:
        return DashboardPage(
          key: _dashboardPageKey,
          onMenuSelectionne: _selectionnerMenu,
        );

      case 1:
        return CaissePage(
          key: _caissePageKey,
          onFactureSynchronisee: () async {
            await _facturesPageKey.currentState?.actualiser();
          },
        );

      case 2:
        return FacturesPage(key: _facturesPageKey);

      case 3:
        return ProduitPage(
          key: _produitPageKey,
          onSynchronisationIncrementale: _synchroniserIncrementalement,
        );

      case 4:
        return InventairePage(
          key: const ValueKey('inventaire-page'),
          estVisible: true,
        );

      case 5:
        return TransfertPage(
          key: const ValueKey('transfert-page'),
          estVisible: true,
        );

      case 6:
        return ApprovisionnementPage(
          key: const ValueKey('approvisionnement-page'),
          estVisible: true,
        );

      default:
        return DashboardPage(onMenuSelectionne: _selectionnerMenu);
    }
  }

  // ============================================================
  // CONSTRUIRE LES PAGES CONSERVÉES
  // ============================================================

  Widget _construirePages() {
    if (_permissionsChargement) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_permissions.aUnAcces) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Text(
            'Aucun accès desktop n’est attribué à ce compte. Contactez l’administrateur pour demander une autorisation.',
            textAlign: TextAlign.center,
            style: TextStyle(fontFamily: 'Inter', fontSize: 15),
          ),
        ),
      );
    }
    return IndexedStack(
      index: _indexActif,
      children: List.generate(_pages.length, (index) {
        return _pages[index] ?? const SizedBox.shrink();
      }),
    );
  }

  // ============================================================
  // SYNCHRONISATION INCREMENTALE
  // ============================================================

  Future<Map<String, int>?> _synchroniserIncrementalement() async {
    if (_permissionsChargement || !_permissions.peutSynchroniserCatalogue) {
      return null;
    }
    final resultat = await _synchronisationIncrementaleService.synchroniser();

    if (resultat == null) {
      debugPrint('Une synchronisation incrémentale est déjà en cours.');

      return null;
    }

    await _produitPageKey.currentState?.actualiser();
    await _caissePageKey.currentState?.actualiserCatalogue();

    debugPrint('Synchronisation incrémentale terminée.');

    debugPrint('Produits : ${resultat['produits']}');

    debugPrint('Sous-produits : ${resultat['sous_produits']}');

    debugPrint('Stocks : ${resultat['stocks']}');

    return resultat;
  }

  // ============================================================
  // VERSION DESKTOP
  // ============================================================

  Widget _construireVersionDesktop() {
    return Row(
      children: [
        MenuLateral(
          indexActif: _indexActif,
          menuOuvert: _menuOuvert,
          menusAutorises: _permissions.indicesAutorises.toSet(),
          onMenuSelectionne: _selectionnerMenu,
          onDeconnexion: _seDeconnecter,
          onSynchronisationGlobale: _permissions.peutSynchroniserCatalogue
              ? _synchroniserGlobalement
              : null,
        ),
        Expanded(child: _construireZonePrincipale()),
      ],
    );
  }

  // ============================================================
  // VERSION MOBILE
  // ============================================================

  Widget _construireVersionMobile() {
    return Stack(
      children: [
        _construireZonePrincipale(),

        if (_menuOuvert)
          Positioned.fill(
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _menuOuvert = false;
                });
              },
              child: Container(color: Colors.black.withValues(alpha: 0.35)),
            ),
          ),

        AnimatedPositioned(
          duration: const Duration(seconds: 1),
          curve: Curves.easeInOutCubic,
          left: _menuOuvert ? 0 : -245,
          top: 0,
          bottom: 0,
          width: 245,
          child: MenuLateral(
            indexActif: _indexActif,
            menuOuvert: true,
            menusAutorises: _permissions.indicesAutorises.toSet(),
            onMenuSelectionne: _selectionnerMenu,
            onDeconnexion: _seDeconnecter,
            onSynchronisationGlobale: _permissions.peutSynchroniserCatalogue
                ? _synchroniserGlobalement
                : null,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // ZONE PRINCIPALE
  // ============================================================

  Widget _construireZonePrincipale() {
    return Column(
      children: [
        _construireEntete(),
        Expanded(child: _construirePages()),
      ],
    );
  }

  // ============================================================
  // ENTÊTE
  // ============================================================

  Widget _construireEntete() {
    return Container(
      height: 76,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Couleurs.blanc,
        border: Border(bottom: BorderSide(color: Couleurs.bordure)),
      ),
      child: Row(
        children: [
          _construireBoutonMenu(),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _indexActif < 0
                      ? 'Accès non configuré'
                      : _titres[_indexActif],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Couleurs.texte,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _indexActif < 0
                      ? 'Contactez l’administrateur pour demander un accès.'
                      : _sousTitres[_indexActif],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w400,
                    color: Couleurs.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            tooltip: 'Notifications',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Aucune nouvelle notification.',
                    style: TextStyle(fontFamily: 'Inter'),
                  ),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            },
            icon: const Icon(
              Icons.notifications_none_outlined,
              size: 21,
              color: Couleurs.muted,
            ),
          ),
          const SizedBox(width: 4),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Couleurs.fond,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.person_outline,
              size: 19,
              color: Couleurs.primaire,
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BOUTON MENU
  // ============================================================

  Widget _construireBoutonMenu() {
    return SizedBox(
      width: 40,
      height: 40,
      child: Material(
        color: Couleurs.fond,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            setState(() {
              _menuOuvert = !_menuOuvert;
            });
          },
          child: Center(
            child: Icon(
              _menuOuvert ? Icons.menu_open_outlined : Icons.menu_outlined,
              size: 21,
              color: Couleurs.texte,
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // SÉLECTION MENU
  // ============================================================

  void _selectionnerMenu(int index) {
    if (index < 0 ||
        index >= _pages.length ||
        !_permissions.indicesAutorises.contains(index)) {
      return;
    }

    final pageFacturesDejaCreee = index == 2 && _pages[index] != null;

    setState(() {
      _indexActif = index;

      // Créer la page uniquement lors de sa première ouverture.
      _pages[index] ??= _creerPage(index);

      // Mettre à jour la visibilité de la page Inventaire.
      if (_pages[4] is InventairePage) {
        _pages[4] = InventairePage(
          key: const ValueKey('inventaire-page'),
          estVisible: index == 4,
        );
      }

      if (_pages[5] is TransfertPage) {
        _pages[5] = TransfertPage(
          key: const ValueKey('transfert-page'),
          estVisible: index == 5,
        );
      }

      if (_pages[6] is ApprovisionnementPage) {
        _pages[6] = ApprovisionnementPage(
          key: const ValueKey('approvisionnement-page'),
          estVisible: index == 6,
        );
      }

      if (MediaQuery.of(context).size.width <= 768) {
        _menuOuvert = false;
      }
    });

    // Actualiser les statistiques à chaque ouverture du Dashboard.
    if (index == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        _dashboardPageKey.currentState?.actualiser();
      });
    }

    // La page reste montée dans l'IndexedStack. La recharger à chaque retour
    // récupère les suppressions faites sur Django depuis sa dernière visite.
    if (index == 2 && pageFacturesDejaCreee) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_facturesPageKey.currentState?.actualiser());
      });
    }
  }

  // ============================================================
  // SYNCHRONISATION GLOBALE
  // ============================================================

  Future<void> _synchroniserGlobalement() async {
    if (!_permissions.peutSynchroniserCatalogue) return;
    final service = SynchronisationGlobaleService();

    try {
      final resultat = await service.synchroniser();

      if (!mounted) return;

      final total = resultat.totalCommandes;

      final synchronisees = resultat.commandesSynchronisees;

      final dejaSynchronisees = resultat.commandesDejaSynchronisees;

      final erreurs = resultat.nombreErreurs;

      String message;

      if (total == 0) {
        message =
            'Synchronisation terminée. '
            'Aucune commande en attente.';
      } else if (erreurs > 0) {
        message =
            'Synchronisation terminée : '
            '$synchronisees synchronisée(s), '
            '$dejaSynchronisees déjà synchronisée(s), '
            '$erreurs erreur(s).';
      } else {
        message =
            'Synchronisation terminée : '
            '$synchronisees commande(s) synchronisée(s).';
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message, style: const TextStyle(fontFamily: 'Inter')),
          behavior: SnackBarBehavior.floating,
        ),
      );

      // ========================================================
      // ACTUALISATION DES PAGES APRÈS SYNCHRONISATION
      // ========================================================

      // Actualiser la caisse si elle est affichée.
      if (_indexActif == 1) {
        await _caissePageKey.currentState?.actualiser();
      }

      // Actualiser les factures si la page existe.
      await _facturesPageKey.currentState?.actualiser();

      // Actualiser les statistiques du Dashboard.
      await _dashboardPageKey.currentState?.actualiser();
    } on SynchronisationGlobaleException catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message, style: const TextStyle(fontFamily: 'Inter')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Erreur pendant la synchronisation : $e',
            style: const TextStyle(fontFamily: 'Inter'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      service.fermer();
    }
  }

  // ============================================================
  // DÉCONNEXION
  // ============================================================

  Future<void> _seDeconnecter() async {
    final authentificationRepository = AuthentificationRepository();
    try {
      await authentificationRepository.deconnecter();
    } on CommandesLocalesNonSynchroniseesException catch (e) {
      if (!mounted) return;
      final commande = e.nombre == 1 ? 'commande' : 'commandes';
      final accord = e.nombre == 1 ? 'e' : 'es';
      final auxiliaire = e.nombre == 1 ? 'n’a' : 'n’ont';
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Déconnexion impossible pour le moment'),
          content: Text(
            'Il reste ${e.nombre} $commande enregistré$accord sur cet ordinateur '
            'qui $auxiliaire pas encore été envoyé$accord.\n\n'
            'Pour garder ces ventes, reste connecté et termine leur envoi avec '
            'le bouton de synchronisation. Si une commande est encore en '
            'préparation, valide-la ou supprime-la depuis la caisse. Si son '
            'envoi est refusé et que tu ne peux pas la corriger, supprime-la '
            'aussi depuis la caisse. Tu pourras te déconnecter quand il ne '
            'restera plus de commande à traiter.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Rester connecté'),
            ),
          ],
        ),
      );
      return;
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'deconnexion_refusee',
        service: 'commandes locales',
        erreur: e,
        stackTrace: st,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Déconnexion non effectuée'),
          content: const Text(
            'Je n’ai pas pu vérifier les commandes enregistrées sur cet '
            'ordinateur. Tu restes connecté pour éviter de perdre une vente. '
            'Réessaie dans un instant. Si le problème continue, contacte '
            'l’administrateur.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Compris'),
            ),
          ],
        ),
      );
      return;
    } finally {
      authentificationRepository.fermer();
    }

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const ConnexionPage()),
      (route) => false,
    );
  }

  // ============================================================
  // LIBÉRATION DES RESSOURCES
  // ============================================================

  @override
  void dispose() {
    // Arrêter le timer automatique.
    _timerSynchronisationIncrementale?.cancel();
    _surveillancePreparation?.cancel();
    _sessionExpireeSubscription?.cancel();

    // Fermer le client API de synchronisation incrémentale.
    _synchronisationIncrementaleService.fermer();

    super.dispose();
  }
}
