import 'dart:async';

import 'package:flutter/material.dart';
import '../services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/session.dart';
import '../repositories/authentification_repository.dart';
import '../services/journal_erreurs.dart';
import '../services/mise_a_jour/mise_a_jour_service.dart';
import '../theme/couleurs.dart';

class ConnexionPage extends StatefulWidget {
  final String? erreurInitiale;

  const ConnexionPage({super.key, this.erreurInitiale});

  @override
  State<ConnexionPage> createState() => _ConnexionPageState();
}

class _ConnexionPageState extends State<ConnexionPage>
    with WidgetsBindingObserver {
  final _formKey = GlobalKey<FormState>();

  final _emailController = TextEditingController();
  final _motDePasseController = TextEditingController();

  final AuthentificationRepository _authentificationRepository =
      AuthentificationRepository();
  final MiseAJourService _miseAJourService = MiseAJourService();

  bool _afficherMotDePasse = false;
  bool _seSouvenir = false;
  bool _connexionEnCours = false;
  bool _miseAJourEnCours = false;
  bool _verificationMiseAJourEnCours = false;
  double _progressionMiseAJour = 0;
  MiseAJourDesktop? _miseAJourDisponible;
  String? _erreurVerificationMiseAJour;

  String? _erreurConnexion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _erreurConnexion = widget.erreurInitiale;
    unawaited(_chercherMiseAJour());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_chercherMiseAJour());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _emailController.dispose();
    _motDePasseController.dispose();
    _authentificationRepository.fermer();
    _miseAJourService.fermer();
    super.dispose();
  }

  Future<void> _chercherMiseAJour() async {
    if (_verificationMiseAJourEnCours || !mounted) return;
    setState(() {
      _verificationMiseAJourEnCours = true;
      _erreurVerificationMiseAJour = null;
    });
    try {
      final miseAJour = await _miseAJourService.verifier();
      if (mounted) {
        setState(() {
          _miseAJourDisponible = miseAJour;
          _erreurVerificationMiseAJour = null;
        });
      }
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'verification_mise_a_jour',
        service: 'recherche de version desktop',
        erreur: e,
        stackTrace: st,
      );
      if (mounted) {
        setState(
          () => _erreurVerificationMiseAJour =
              'Vérification impossible. Vérifie la connexion Internet puis réessaie.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _verificationMiseAJourEnCours = false);
      }
    }
  }

  Future<void> _installerMiseAJour() async {
    final miseAJour = _miseAJourDisponible;
    if (miseAJour == null || _miseAJourEnCours) return;
    setState(() {
      _miseAJourEnCours = true;
      _progressionMiseAJour = 0;
    });
    try {
      final fichier = await _miseAJourService.telechargerEtVerifier(
        miseAJour,
        onProgression: (progression) {
          if (!mounted ||
              progression - _progressionMiseAJour < 0.02 && progression < 1) {
            return;
          }
          setState(() => _progressionMiseAJour = progression);
        },
      );
      await _miseAJourService.lancerInstallateurEtFermer(fichier);
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'installation_mise_a_jour',
        service: 'téléchargement ou lancement de l’installateur',
        erreur: e,
        stackTrace: st,
        contexte: {'version': miseAJour.version},
      );
      if (mounted) {
        setState(() => _miseAJourEnCours = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Mise à jour impossible : $e'),
            backgroundColor: Couleurs.danger,
          ),
        );
      }
    }
  }

  // ============================================================
  // VALIDATION EMAIL
  // ============================================================

  String? _verifierEmail(String? valeur) {
    final email = valeur?.trim() ?? '';

    if (email.isEmpty) {
      return 'Veuillez saisir votre adresse e-mail.';
    }

    final expression = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

    if (!expression.hasMatch(email)) {
      return 'Veuillez saisir une adresse e-mail valide.';
    }

    return null;
  }

  // ============================================================
  // VALIDATION MOT DE PASSE
  // ============================================================

  String? _verifierMotDePasse(String? valeur) {
    final motDePasse = valeur ?? '';

    if (motDePasse.isEmpty) {
      return 'Veuillez saisir votre mot de passe.';
    }

    if (motDePasse.length < 6) {
      return 'Le mot de passe doit contenir au moins 6 caractères.';
    }

    return null;
  }

  // ============================================================
  // CONNEXION
  // ============================================================

  Future<void> _seConnecter() async {
    FocusScope.of(context).unfocus();

    if (_erreurConnexion != null) {
      setState(() {
        _erreurConnexion = null;
      });
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _connexionEnCours = true;
    });

    try {
      await _authentificationRepository.connecter(
        email: _emailController.text.trim(),
        motDePasse: _motDePasseController.text,
      );
      final sessionSauvegardee = Session.derniereSauvegardeLocaleReussie;

      try {
        final preferences = await SharedPreferences.getInstance();
        await preferences
            .setBool('catalogue_initialise', false)
            .timeout(const Duration(seconds: 5));
      } catch (e, st) {
        await JournalErreurs.enregistrer(
          type: 'synchronisation_connexion',
          service: 'préparation du catalogue local',
          erreur: e,
          stackTrace: st,
        );
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _connexionEnCours = false;
      });

      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => ApplicationPage(
            premiereConnexion: true,
            synchronisationInitialeFaite: false,
            sessionSauvegardee: sessionSauvegardee,
          ),
        ),
      );
    } on AuthentificationException catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'authentification',
        service: 'connexion',
        erreur: e,
        stackTrace: st,
        contexte: {'email_tente': _emailController.text.trim()},
      );
      if (!mounted) {
        return;
      }

      setState(() {
        _connexionEnCours = false;
        _erreurConnexion = e.message;
      });
    } on ApiException catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'api',
        service: 'connexion et synchronisation initiale',
        erreur: e,
        stackTrace: st,
        contexte: {'email_tente': _emailController.text.trim()},
      );
      if (!mounted) {
        return;
      }

      setState(() {
        _connexionEnCours = false;
        _erreurConnexion = e.message;
      });
    } catch (e, st) {
      await JournalErreurs.enregistrer(
        type: 'synchronisation_connexion',
        service: 'initialisation avant ouverture',
        erreur: e,
        stackTrace: st,
        contexte: {'email_tente': _emailController.text.trim()},
      );
      if (!mounted) {
        return;
      }

      setState(() {
        _connexionEnCours = false;
        _erreurConnexion =
            'La connexion est établie, mais une erreur locale '
            'empêche l’ouverture de l’application : $e';
      });
    }
  }

  // ============================================================
  // MOT DE PASSE OUBLIÉ
  // ============================================================

  void _motDePasseOublie() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'La récupération du mot de passe sera ajoutée plus tard.',
          style: TextStyle(fontFamily: 'Inter'),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ============================================================
  // INTERFACE
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Couleurs.fond,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, contraintes) {
            final largeur = contraintes.maxWidth;
            final hauteur = contraintes.maxHeight;

            final margeHorizontale = largeur >= 700
                ? 32.0
                : largeur >= 450
                ? 24.0
                : 16.0;

            final margeVerticale = hauteur >= 650
                ? 40.0
                : hauteur >= 500
                ? 24.0
                : 12.0;

            return SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: margeHorizontale,
                vertical: margeVerticale,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: hauteur - (margeVerticale * 2),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 470),
                    child: _construireFormulaire(),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ============================================================
  // FORMULAIRE PRINCIPAL
  // ============================================================

  Widget _construireFormulaire() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(42),
      decoration: BoxDecoration(
        color: Couleurs.blanc,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Couleurs.bordure),
        boxShadow: const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 30,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _construireEntete(),

            const SizedBox(height: 32),

            _construireChamp(
              label: 'Email',
              hint: 'Email',
              icon: Icons.email_outlined,
              controller: _emailController,
              validator: _verifierEmail,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_erreurConnexion != null) {
                  setState(() {
                    _erreurConnexion = null;
                  });
                }
              },
            ),

            const SizedBox(height: 20),

            _construireChamp(
              label: 'Mot de passe',
              hint: 'Mot de passe',
              icon: Icons.lock_outline,
              controller: _motDePasseController,
              validator: _verifierMotDePasse,
              obscureText: !_afficherMotDePasse,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_erreurConnexion != null) {
                  setState(() {
                    _erreurConnexion = null;
                  });
                }
              },
              onFieldSubmitted: (_) {
                if (!_connexionEnCours) {
                  _seConnecter();
                }
              },
              suffixIcon: IconButton(
                tooltip: _afficherMotDePasse
                    ? 'Masquer le mot de passe'
                    : 'Afficher le mot de passe',
                onPressed: () {
                  setState(() {
                    _afficherMotDePasse = !_afficherMotDePasse;
                  });
                },
                icon: Icon(
                  _afficherMotDePasse
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: Couleurs.muted,
                ),
              ),
            ),

            const SizedBox(height: 13),

            _construireOptions(),

            if (_erreurConnexion != null) ...[
              const SizedBox(height: 18),
              _construireErreurConnexion(),
            ],

            const SizedBox(height: 25),

            _construireBoutonConnexion(),

            if (_miseAJourDisponible != null ||
                _miseAJourEnCours ||
                _verificationMiseAJourEnCours ||
                _erreurVerificationMiseAJour != null) ...[
              const SizedBox(height: 12),
              _construireBoutonMiseAJour(),
            ],

            const SizedBox(height: 27),

            _construirePied(),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // ENTÊTE
  // ============================================================

  Widget _construireEntete() {
    return Column(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: Couleurs.primaire,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: const Text(
            'K',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 25,
              fontWeight: FontWeight.w700,
              color: Couleurs.blanc,
            ),
          ),
        ),

        const SizedBox(height: 22),

        const Text(
          'Connexion',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: Couleurs.texte,
            letterSpacing: -0.5,
          ),
        ),

        const SizedBox(height: 8),

        const Text(
          'Connectez-vous à votre espace de gestion.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
            color: Couleurs.muted,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // OPTIONS
  // ============================================================

  Widget _construireOptions() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 19,
          height: 19,
          child: Checkbox(
            value: _seSouvenir,
            activeColor: Couleurs.primaire,
            side: const BorderSide(color: Couleurs.bordure, width: 1.4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            onChanged: (valeur) {
              setState(() {
                _seSouvenir = valeur ?? false;
              });
            },
          ),
        ),

        const SizedBox(width: 9),

        const Expanded(
          child: Text(
            'Se souvenir de moi',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              color: Couleurs.muted,
            ),
          ),
        ),

        const SizedBox(width: 8),

        TextButton(
          onPressed: _motDePasseOublie,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'Mot de passe oublié ?',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: Couleurs.primaire,
            ),
          ),
        ),
      ],
    );
  }

  // ============================================================
  // MESSAGE D'ERREUR DE CONNEXION
  // ============================================================

  Widget _construireErreurConnexion() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: Couleurs.danger.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Couleurs.danger.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, size: 19, color: Couleurs.danger),
          ),

          const SizedBox(width: 9),

          Expanded(
            child: Text(
              _erreurConnexion!,
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Couleurs.danger,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // BOUTON CONNEXION
  // ============================================================

  Widget _construireBoutonConnexion() {
    return SizedBox(
      height: 49,
      width: double.infinity,
      child: MouseRegion(
        cursor: _connexionEnCours
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: ElevatedButton(
          onPressed: _connexionEnCours ? null : _seConnecter,
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: Couleurs.primaire,
            disabledBackgroundColor: Couleurs.secondaire.withValues(
              alpha: 0.65,
            ),
            foregroundColor: Couleurs.blanc,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: _connexionEnCours
              ? const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.1,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Couleurs.blanc,
                        ),
                      ),
                    ),
                    SizedBox(width: 10),
                    Text('Connexion en cours…'),
                  ],
                )
              : const Text(
                  'Se connecter',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _construireBoutonMiseAJour() {
    final miseAJour = _miseAJourDisponible;
    if (_erreurVerificationMiseAJour != null && miseAJour == null) {
      return Column(
        children: [
          Text(
            _erreurVerificationMiseAJour!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              color: Couleurs.muted,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 45,
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _verificationMiseAJourEnCours
                  ? null
                  : _chercherMiseAJour,
              icon: const Icon(Icons.refresh),
              label: const Text('Vérifier à nouveau'),
            ),
          ),
        ],
      );
    }
    if (_verificationMiseAJourEnCours && miseAJour == null) {
      return const SizedBox(
        height: 40,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 9),
            Text(
              'Recherche de mises à jour…',
              style: TextStyle(fontFamily: 'Inter', fontSize: 12),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: 49,
      child: OutlinedButton.icon(
        onPressed: _miseAJourEnCours ? null : _installerMiseAJour,
        icon: _miseAJourEnCours
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.system_update_alt),
        label: Text(
          _miseAJourEnCours
              ? 'Téléchargement ${(100 * _progressionMiseAJour).round()} %…'
              : 'Mettre à jour vers ${miseAJour?.version ?? ''}',
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: Couleurs.primaire,
          side: const BorderSide(color: Couleurs.primaire),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  // ============================================================
  // PIED DE FORMULAIRE
  // ============================================================

  Widget _construirePied() {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(child: Divider(color: Couleurs.bordure, height: 1)),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'KirikouBF',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: Couleurs.muted.withValues(alpha: 0.8),
                ),
              ),
            ),

            const Expanded(child: Divider(color: Couleurs.bordure, height: 1)),
          ],
        ),

        const SizedBox(height: 15),

        const Text(
          'Système de gestion',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11.5,
            fontWeight: FontWeight.w400,
            color: Couleurs.muted,
          ),
        ),
      ],
    );
  }

  // ============================================================
  // CHAMP
  // ============================================================

  Widget _construireChamp({
    required String label,
    required String hint,
    required IconData icon,
    required TextEditingController controller,
    required String? Function(String?) validator,
    TextInputType? keyboardType,
    bool obscureText = false,
    Widget? suffixIcon,
    TextInputAction? textInputAction,
    void Function(String)? onFieldSubmitted,
    void Function(String)? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Couleurs.texte,
          ),
        ),

        const SizedBox(height: 8),

        TextFormField(
          controller: controller,
          validator: validator,
          keyboardType: keyboardType,
          obscureText: obscureText,
          textInputAction: textInputAction,
          onFieldSubmitted: onFieldSubmitted,
          onChanged: onChanged,

          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
            color: Couleurs.texte,
          ),

          decoration: InputDecoration(
            hintText: hint,

            hintStyle: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: Couleurs.muted,
            ),

            prefixIcon: Icon(icon, size: 20, color: Couleurs.muted),

            suffixIcon: suffixIcon,

            filled: true,
            fillColor: Couleurs.blanc,

            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),

            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Couleurs.bordure),
            ),

            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Couleurs.bordure),
            ),

            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(
                color: Couleurs.primaire,
                width: 1.5,
              ),
            ),

            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Couleurs.danger),
            ),

            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Couleurs.danger, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
