import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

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
import 'repositories/equipe_repository.dart';
import 'repositories/point_vente_repository.dart';
import 'services/journal_erreurs.dart';
import 'services/rapport_erreurs_service.dart';
import 'services/session_expiree.dart';
import 'services/api/api_client.dart';
import 'services/synchronisation/synchronisation_globale_service.dart';
import 'services/synchronisation/synchronisation_connexion_service.dart';
import 'models/desktop_permissions.dart';
import 'services/desktop_permissions_service.dart';
import 'widgets/menu_lateral.dart';
import 'theme/couleurs.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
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
      JournalErreurs.enregistrer(
        type: 'PlatformError',
        service: 'Dart runtime',
        erreur: error,
        stackTrace: stack,
      ),
    );
    return true;
  };

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  try {
    await DatabaseHelper.obtenirBase();
  } catch (e, st) {
    await JournalErreurs.enregistrer(
      type: 'initialisation_sqlite',
      service: 'démarrage application',
      erreur: e,
      stackTrace: st,
    );
    unawaited(RapportErreursService.transmettre());
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Impossible d’ouvrir les données locales : $e'),
            ),
          ),
        ),
      ),
    );
    return;
  }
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

  @override
  void initState() {
    super.initState();
    _verifierSession();
  }

  Future<void> _verifierSession() async {
    final session = await _authentificationRepository.obtenirSession();

    if (!mounted) return;

    if (session != null && session.token.isNotEmpty) {
      var sessionValide = true;
      final preferences = await SharedPreferences.getInstance();
      final catalogueInitialise =
          preferences.getBool('catalogue_initialise') ?? false;
      final permissionService = DesktopPermissionsService();
      final permissions = await permissionService.charger();
      await permissionService.fermer();
      var synchronisationCompleteEffectuee = false;

      if (!catalogueInitialise && permissions.peutSynchroniserCatalogue) {
        if (!await _serveurApiJoignable()) {
          if (!mounted) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => const ConnexionPage(
                erreurInitiale:
                    'Une connexion au serveur est nécessaire pour charger les données avant l’ouverture.',
              ),
            ),
          );
          return;
        }
        final synchronisation = SynchronisationConnexionService();
        try {
          await synchronisation.synchroniserApresConnexion();
          await preferences.setBool('catalogue_initialise', true);
          synchronisationCompleteEffectuee = true;
        } catch (e, st) {
          await JournalErreurs.enregistrer(
            type: 'synchronisation_connexion',
            service: 'initialisation avant ouverture',
            erreur: e,
            stackTrace: st,
          );
          if (!mounted) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => ConnexionPage(
                erreurInitiale:
                    'La session existe, mais les données n’ont pas pu être synchronisées. Réessaie la connexion.\n$e',
              ),
            ),
          );
          return;
        } finally {
          synchronisation.fermer();
        }
      }

      final api = ApiClient();
      try {
        if (permissions.peutSynchroniserCatalogue &&
            !synchronisationCompleteEffectuee && await _serveurApiJoignable()) {
          await api.get('/user/');
          final incremental = SynchronisationIncrementaleService();
          try {
            await incremental.synchroniser();
          } finally {
            incremental.fermer();
          }
        }
      } on ApiException catch (e, st) {
        if (e.statusCode == 401) {
          sessionValide = false;
          try {
            await _authentificationRepository.deconnecter();
          } catch (erreur, pile) {
            await JournalErreurs.enregistrer(
              type: 'authentification',
              service: 'expiration de session',
              erreur: erreur,
              stackTrace: pile,
            );
          }
        } else {
          await JournalErreurs.enregistrer(
            type: 'synchronisation_partielle',
            service: 'vérification à la réouverture',
            erreur: e,
            stackTrace: st,
          );
        }
      } catch (e, st) {
        // Hors connexion, on garde la session locale et on saute cette
        // synchronisation de démarrage.
        final estHorsLigne =
            e is SocketException ||
            e is TimeoutException ||
            e is http.ClientException;
        if (!estHorsLigne) {
          await JournalErreurs.enregistrer(
            type: 'synchronisation_partielle',
            service: 'vérification à la réouverture',
            erreur: e,
            stackTrace: st,
          );
        }
      } finally {
        api.fermer();
      }

      if (!mounted) return;
      if (!sessionValide) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const ConnexionPage()),
        );
        return;
      }

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              const ApplicationPage(synchronisationInitialeFaite: true),
        ),
      );
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const ConnexionPage()),
      );
    }
  }

  Future<bool> _serveurApiJoignable() async {
    final uri = Uri.tryParse(ApiClient.baseUrl);
    if (uri == null || uri.host.isEmpty) return false;
    Socket? socket;
    try {
      socket = await Socket.connect(
        uri.host,
        uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80),
        timeout: const Duration(seconds: 2),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  @override
  void dispose() {
    _authentificationRepository.fermer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Couleurs.fond,
      body: Center(child: CircularProgressIndicator(color: Couleurs.primaire)),
    );
  }
}

// ============================================================
// APPLICATION PRINCIPALE
// ============================================================

class ApplicationPage extends StatefulWidget {
  final bool premiereConnexion;
  final bool synchronisationInitialeFaite;

  const ApplicationPage({
    super.key,
    this.premiereConnexion = false,
    this.synchronisationInitialeFaite = false,
  });

  @override
  State<ApplicationPage> createState() => _ApplicationPageState();
}

class _ApplicationPageState extends State<ApplicationPage> {
  int _indexActif = 0;
  bool _menuOuvert = true;
  bool _permissionsChargement = true;
  DesktopPermissions _permissions =
      const DesktopPermissions(<String, bool>{});

  // ============================================================
  // SYNCHRONISATION INCREMENTALE
  // ============================================================

  late final SynchronisationIncrementaleService
  _synchronisationIncrementaleService;

  Timer? _timerSynchronisationIncrementale;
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

    if (!widget.premiereConnexion && !widget.synchronisationInitialeFaite) {
      _verifierSessionAuServeur();
    }

    unawaited(_chargerAutorisations());

    // Initialisation du service de synchronisation incrémentale.
    _synchronisationIncrementaleService = SynchronisationIncrementaleService();

    // Première synchronisation après l'ouverture de l'application.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.synchronisationInitialeFaite) return;
      _demarrerSynchronisationArrierePlan();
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

  Future<void> _chargerAutorisations() async {
    final service = DesktopPermissionsService();
    try {
      final autorisations = await service.charger();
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
      if (!widget.synchronisationInitialeFaite &&
          autorisations.peutSynchroniserCatalogue) {
        unawaited(_demarrerSynchronisationArrierePlan());
      }
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'autorisations_desktop',
        service: 'chargement des droits',
        erreur: e,
        stackTrace: st,
      );
      if (mounted) setState(() => _permissionsChargement = false);
    } finally {
      await service.fermer();
    }
  }

  Future<void> _rafraichirDroitsEtSynchroniser() async {
    await _chargerAutorisations();
    await _demarrerSynchronisationArrierePlan();
  }

  String _nomMenu(int index) => const [
    'dashboard', 'caisse', 'factures', 'produit', 'inventaire', 'transfert', 'approvision',
  ][index.clamp(0, 6).toInt()];

  Future<void> _demarrerSynchronisationArrierePlan() async {
    try {
      await _synchroniserIncrementalement();
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'synchronisation',
        service: 'incrémentale',
        erreur: e,
        stackTrace: st,
      );
    }
  }

  Future<void> _verifierSessionAuServeur() async {
    final client = ApiClient();
    try {
      await client.get('/user/');
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'api',
        service: 'validation de session',
        erreur: e,
        stackTrace: st,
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
    final points = await const PointVenteRepository().obtenirTous();
    final equipes = await const EquipeRepository().obtenirToutes();
    if (points.isEmpty || equipes.isEmpty) return null;

    final resultat = await _synchronisationIncrementaleService.synchroniser();

    if (resultat == null) {
      debugPrint('Une synchronisation incrémentale est déjà en cours.');

      return null;
    }

    debugPrint('Synchronisation incrémentale terminée.');

    debugPrint('Produits : ${resultat['produits']}');

    debugPrint('Sous-produits : ${resultat['sous_produits']}');

    debugPrint('Stocks : ${resultat['stocks']}');

    return resultat;
  }

  @override
  Widget build(BuildContext context) {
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
                  _indexActif < 0 ? 'Accès non configuré' : _titres[_indexActif],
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
    if (index < 0 || index >= _pages.length ||
        !_permissions.indicesAutorises.contains(index)) {
      return;
    }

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

    await authentificationRepository.deconnecter();

    authentificationRepository.fermer();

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
    _sessionExpireeSubscription?.cancel();

    // Fermer le client API de synchronisation incrémentale.
    _synchronisationIncrementaleService.fermer();

    super.dispose();
  }
}
