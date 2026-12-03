
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/commande.dart';
import '../models/session.dart';

/// ============================================================
/// CONFIGURATION DE LA FACTURE
/// ============================================================

class ConfigurationFacture {
  ConfigurationFacture._();

  // ----------------------------------------------------------
  // POLICES
  // ----------------------------------------------------------

  static const String policeNormale = 'assets/fonts/arial.ttf';
  static const String policeGrasse = 'assets/fonts/arialbd.ttf';

  // ----------------------------------------------------------
  // TAILLES DES TEXTES
  // ----------------------------------------------------------

  static const double tailleDate = 9;
  static const double tailleTitre = 19;

  // Boutique et client
  static const double tailleTitreInformation = 8;
  static const double tailleInformation = 7;

  // Tableau
  static const double tailleEnteteTableau = 8;
  static const double tailleDesignation = 8;

  // Montants
  static const double tailleMontant = 9;
  static const double tailleRemise = 9;
  static const double tailleLivraison = 9;
  static const double tailleTotal = 13;

  // Pied de facture
  static const double tailleAssistance = 7;
  static const double tailleRetours = 7;
  static const double tailleAuRevoir = 8;
  static const double tailleCopyright = 6;

  // ----------------------------------------------------------
  // ESPACEMENTS PRINCIPAUX
  // ----------------------------------------------------------

  static const double espaceApresDate = 6;
  static const double espaceApresTitre = 6;
  static const double espaceApresInformations = 6;

  static const double espaceAvantTableau = 0;
  static const double espaceApresTableau = 6;

  static const double espaceAvantMontants = 0;
  static const double espaceEntreMontantRemise = 0;
  static const double espaceEntreLignesMontant = 4;

  static const double espaceAvantTotal = 5;
  static const double espaceApresTotal = 5;

  // ----------------------------------------------------------
  // INFORMATIONS BOUTIQUE ET CLIENT
  // ----------------------------------------------------------

  static const double espaceTitreInformation = 3;
  static const double espaceEntreInformations = 2;
  static const double espaceEntreColonnes = 5;

  // ----------------------------------------------------------
  // TABLEAU
  // ----------------------------------------------------------

  static const double margeVerticaleEntete = 4;
  static const double margeVerticaleCellule = 4;

  static const double margeHorizontaleCellule = 2;

  static const double largeurDesignation = 4.0;
  static const double largeurQuantite = 1.0;
  static const double largeurMontantTableau = 3.0;

  static const double epaisseurLigneTableau = 0.5;

  // ----------------------------------------------------------
  // PIED DE FACTURE
  // ----------------------------------------------------------

  static const double espaceAvantPied = 3;

  static const double espaceEntreAssistance = 5;
  static const double espaceEntreRetours = 5;
  static const double espaceAvantCopyright = 6;

  static const double interligneAssistance = 1;
  static const double interligneRetours = 1;
  static const double interligneAuRevoir = 1;
  static const double interligneCopyright = 1;

  // ----------------------------------------------------------
  // FORMAT DU TICKET
  // ----------------------------------------------------------

  static const double largeurPapier = 72;

  static const double margeHorizontale = 2.5;
  static const double margeVerticale = 3;

  // Hauteur minimale du ticket en points PDF.
  static const double hauteurInitiale = 430;

  // Hauteur estimée pour chaque article.
  static const double hauteurBaseArticle = 38;

  // Hauteur supplémentaire par ligne de désignation.
  static const double hauteurLigneDesignation = 12;

  static const int caracteresParLigne = 24;
  static const int nombreMaximumLignes = 5;
}

/// ============================================================
/// DONNÉES D'UN ARTICLE À IMPRIMER
/// ============================================================

class LigneFactureImpression {
  final String designation;
  final String couleur;
  final String pointure;
  final int quantite;
  final num montant;

  const LigneFactureImpression({
    required this.designation,
    required this.couleur,
    required this.pointure,
    required this.quantite,
    required this.montant,
  });
}

/// ============================================================
/// SERVICE D'IMPRESSION
/// ============================================================

class ImpressionFactureService {
  ImpressionFactureService._();

  static pw.Font? _policeNormale;
  static pw.Font? _policeGrasse;

  // ----------------------------------------------------------
  // CHARGEMENT DES POLICES
  // ----------------------------------------------------------

  static Future<void> _chargerPolices() async {
    if (_policeNormale != null && _policeGrasse != null) {
      return;
    }

    final policeNormaleData = await rootBundle.load(
      ConfigurationFacture.policeNormale,
    );

    final policeGrasseData = await rootBundle.load(
      ConfigurationFacture.policeGrasse,
    );

    _policeNormale = pw.Font.ttf(policeNormaleData);
    _policeGrasse = pw.Font.ttf(policeGrasseData);
  }

  // ----------------------------------------------------------
  // IMPRESSION
  // ----------------------------------------------------------

  static Future<bool> imprimer({
    required Session session,
    required Commande commande,
    required List<LigneFactureImpression> lignes,
    required num montant,
    required num remise,
    required num livraison,
    required num total,
  }) async {
    await _chargerPolices();

    final imprimantes = await Printing.listPrinters();

    if (imprimantes.isEmpty) {
      throw Exception(
        'Aucune imprimante détectée par Windows. '
        'Vérifie le branchement USB et le pilote.',
      );
    }

    Printer? imprimante;

    for (final printer in imprimantes) {
      final nom = printer.name.toLowerCase();

      final correspond = nom.contains('xp-80ts') ||
          nom.contains('xp 80ts') ||
          nom.contains('xprinter');

      if (correspond && printer.isAvailable) {
        imprimante = printer;
        break;
      }
    }

    if (imprimante == null) {
      final noms = imprimantes
          .map(
            (printer) =>
                '${printer.name}${printer.isAvailable ? '' : ' (indisponible)'}',
          )
          .join(', ');

      throw Exception(
        'Xprinter XP-80TS introuvable parmi les imprimantes disponibles. '
        'Imprimantes détectées : $noms',
      );
    }

    final document = pw.Document(
      theme: pw.ThemeData.withFont(
        base: _policeNormale!,
        bold: _policeGrasse!,
      ),
    );

    final format = PdfPageFormat(
      ConfigurationFacture.largeurPapier * PdfPageFormat.mm,
      _calculerHauteur(lignes),
      marginAll: 0,
    );

    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.symmetric(
          horizontal:
              ConfigurationFacture.margeHorizontale * PdfPageFormat.mm,
          vertical:
              ConfigurationFacture.margeVerticale * PdfPageFormat.mm,
        ),
        build: (context) => _construireTicket(
          session: session,
          commande: commande,
          lignes: lignes,
          montant: montant,
          remise: remise,
          livraison: livraison,
          total: total,
        ),
      ),
    );

    return Printing.directPrintPdf(
      printer: imprimante,
      name: 'Facture ${commande.idLocal}',
      format: format,
      usePrinterSettings: true,
      forceCustomPrintPaper: true,
      onLayout: (pageFormat) async => document.save(),
    );
  }

  // ----------------------------------------------------------
  // CALCUL DE LA HAUTEUR DU TICKET
  // ----------------------------------------------------------

  static double _calculerHauteur(
    List<LigneFactureImpression> lignes,
  ) {
    double hauteur = ConfigurationFacture.hauteurInitiale;

    for (final ligne in lignes) {
      final longueur = ligne.designation.length;

      final lignesDesignation = (longueur /
              ConfigurationFacture.caracteresParLigne)
          .ceil()
          .clamp(
            1,
            ConfigurationFacture.nombreMaximumLignes,
          );

      hauteur += ConfigurationFacture.hauteurBaseArticle +
          (lignesDesignation *
              ConfigurationFacture.hauteurLigneDesignation);
    }

    return hauteur;
  }

  // ----------------------------------------------------------
  // CONSTRUCTION DU TICKET
  // ----------------------------------------------------------

  static pw.Widget _construireTicket({
    required Session session,
    required Commande commande,
    required List<LigneFactureImpression> lignes,
    required num montant,
    required num remise,
    required num livraison,
    required num total,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        // DATE

        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            _formaterDate(commande.dateCreation),
            style: pw.TextStyle(
              font: _policeNormale,
              fontSize: ConfigurationFacture.tailleDate,
            ),
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceApresDate,
        ),

        // TITRE

        pw.Center(
          child: pw.Text(
            'Facture',
            style: pw.TextStyle(
              font: _policeGrasse,
              fontSize: ConfigurationFacture.tailleTitre,
            ),
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceApresTitre,
        ),

        // BOUTIQUE ET CLIENT

        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: _construireColonneInformation(
                titre: 'Boutique',
                lignes: [
                  session.ville,
                  session.quartier,
                  session.pointVenteTelephone,
                ],
              ),
            ),

            pw.SizedBox(
              width: ConfigurationFacture.espaceEntreColonnes,
            ),

            pw.Expanded(
              child: _construireColonneInformation(
                titre: 'Client',
                lignes: [
                  commande.nom,
                  commande.telephone,
                ],
              ),
            ),
          ],
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceApresInformations,
        ),

        pw.Divider(
          color: PdfColors.grey600,
          thickness: 0.7,
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceAvantTableau,
        ),

        // TABLEAU DES ARTICLES

        pw.Table(
          columnWidths: {
            0: const pw.FlexColumnWidth(
              ConfigurationFacture.largeurDesignation,
            ),
            1: const pw.FlexColumnWidth(
              ConfigurationFacture.largeurQuantite,
            ),
            2: const pw.FlexColumnWidth(
              ConfigurationFacture.largeurMontantTableau,
            ),
          },
          border: pw.TableBorder.all(
            color: PdfColors.grey600,
            width: ConfigurationFacture.epaisseurLigneTableau,
          ),
          children: [
            pw.TableRow(
              children: [
                _celluleEntete('Désignation'),
                _celluleEntete('Qté'),
                _celluleEntete('Montant'),
              ],
            ),
            ...lignes.map(
              (ligne) => pw.TableRow(
                children: [
                  _cellule(ligne.designation),
                  _cellule(
                    ligne.quantite.toString(),
                    alignement: pw.TextAlign.center,
                  ),
                  // FCFA supprimé uniquement dans le tableau.
                  _cellule(
                    _formaterMontant(ligne.montant),
                    alignement: pw.TextAlign.right,
                  ),
                ],
              ),
            ),
          ],
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceApresTableau,
        ),

        // MONTANT ET REMISE SUR LA MÊME LIGNE

        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Text(
                'Montant : ${_formaterMontant(montant)} FCFA',
                textAlign: pw.TextAlign.left,
                style: pw.TextStyle(
                  font: _policeNormale,
                  fontSize: ConfigurationFacture.tailleMontant,
                ),
              ),
            ),
            pw.SizedBox(width: 4),
            pw.Expanded(
              child: pw.Text(
                'Remise : ${_formaterMontant(remise)} FCFA',
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  font: _policeNormale,
                  fontSize: ConfigurationFacture.tailleRemise,
                ),
              ),
            ),
          ],
        ),

        // LIVRAISON : AFFICHÉE UNIQUEMENT SI SUPÉRIEURE À 0

        if (livraison > 0) ...[
          pw.SizedBox(
            height: ConfigurationFacture.espaceEntreLignesMontant,
          ),
          _ligneMontant(
            'Livraison',
            livraison,
            ConfigurationFacture.tailleLivraison,
          ),
        ],

        pw.SizedBox(
          height: ConfigurationFacture.espaceAvantTotal,
        ),

        pw.Divider(
          color: PdfColors.grey600,
          thickness: 0.7,
        ),

        // TOTAL

        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total : ${_formaterMontant(total)} FCFA',
            style: pw.TextStyle(
              font: _policeGrasse,
              fontSize: ConfigurationFacture.tailleTotal,
            ),
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceApresTotal,
        ),

        pw.Divider(
          color: PdfColors.grey400,
          thickness: 0.5,
        ),

        // PIED DE FACTURE

        pw.SizedBox(
          height: ConfigurationFacture.espaceAvantPied,
        ),

        // ASSISTANCE

        pw.Text(
          "Merci d'avoir choisi Kirikoubf ! "
          "Pour toute question, n'hésitez pas à contacter "
          "notre assistance au +226 60.20.26.38 "
          "ou notre administrateur au +226 56.95.89.68.",
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: _policeNormale,
            fontSize: ConfigurationFacture.tailleAssistance,
            lineSpacing: ConfigurationFacture.interligneAssistance,
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceEntreAssistance,
        ),

        // RETOURS ET ÉCHANGES

        pw.Text(
          'Les retours et échanges sont acceptés dans un délai '
          'de 24 heures après la réception du colis, '
          'sous réserve que l’article soit en parfait état !',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: _policeNormale,
            fontSize: ConfigurationFacture.tailleRetours,
            lineSpacing: ConfigurationFacture.interligneRetours,
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceEntreRetours,
        ),

        // AU REVOIR

        pw.Center(
          child: pw.Text(
            'Au revoir et à bientôt !',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: _policeNormale,
              fontSize: ConfigurationFacture.tailleAuRevoir,
              lineSpacing: ConfigurationFacture.interligneAuRevoir,
            ),
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceAvantCopyright,
        ),

        // COPYRIGHT

        pw.Center(
          child: pw.Text(
            '©2025 Kirikoubf. Tous droits réservés.',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              font: _policeNormale,
              fontSize: ConfigurationFacture.tailleCopyright,
              lineSpacing: ConfigurationFacture.interligneCopyright,
            ),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------
  // COLONNES D'INFORMATIONS
  // ----------------------------------------------------------

  static pw.Widget _construireColonneInformation({
    required String titre,
    required List<String> lignes,
  }) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Text(
          titre,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
            font: _policeGrasse,
            fontSize: ConfigurationFacture.tailleTitreInformation,
          ),
        ),

        pw.SizedBox(
          height: ConfigurationFacture.espaceTitreInformation,
        ),

        ...lignes
            .where((ligne) => ligne.trim().isNotEmpty)
            .map(
              (ligne) => pw.Padding(
                padding: const pw.EdgeInsets.only(
                  bottom: ConfigurationFacture.espaceEntreInformations,
                ),
                child: pw.Text(
                  ligne,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(
                    font: _policeNormale,
                    fontSize: ConfigurationFacture.tailleInformation,
                  ),
                ),
              ),
            ),
      ],
    );
  }

  // ----------------------------------------------------------
  // CELLULE D'EN-TÊTE DU TABLEAU
  // ----------------------------------------------------------

  static pw.Widget _celluleEntete(String texte) {
    return pw.Container(
      decoration: const pw.BoxDecoration(
        color: PdfColors.black,
      ),
      padding: const pw.EdgeInsets.symmetric(
        vertical: ConfigurationFacture.margeVerticaleEntete,
        horizontal: ConfigurationFacture.margeHorizontaleCellule,
      ),
      child: pw.Text(
        texte,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(
          font: _policeGrasse,
          fontSize: ConfigurationFacture.tailleEnteteTableau,
          color: PdfColors.white,
        ),
      ),
    );
  }

  // ----------------------------------------------------------
  // CELLULE NORMALE DU TABLEAU
  // ----------------------------------------------------------

  static pw.Widget _cellule(
    String texte, {
    pw.TextAlign alignement = pw.TextAlign.left,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(
        vertical: ConfigurationFacture.margeVerticaleCellule,
        horizontal: ConfigurationFacture.margeHorizontaleCellule,
      ),
      child: pw.Text(
        texte.isEmpty ? '-' : texte,
        textAlign: alignement,
        style: pw.TextStyle(
          font: _policeNormale,
          fontSize: ConfigurationFacture.tailleDesignation,
        ),
      ),
    );
  }

  // ----------------------------------------------------------
  // LIGNE DES MONTANTS
  // ----------------------------------------------------------

  static pw.Widget _ligneMontant(
    String libelle,
    num valeur,
    double taille,
  ) {
    return pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text(
        '$libelle : ${_formaterMontant(valeur)} FCFA',
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          font: _policeNormale,
          fontSize: taille,
        ),
      ),
    );
  }

  // ----------------------------------------------------------
  // FORMATAGE DES MONTANTS
  // ----------------------------------------------------------

  static String _formaterMontant(num montant) {
    final valeur = montant.round().toString();
    final resultat = StringBuffer();

    for (var i = 0; i < valeur.length; i++) {
      resultat.write(valeur[i]);

      final chiffresRestants = valeur.length - i - 1;

      if (chiffresRestants > 0 && chiffresRestants % 3 == 0) {
        resultat.write(' ');
      }
    }

    return resultat.toString();
  }

  // ----------------------------------------------------------
  // FORMATAGE DE LA DATE
  // ----------------------------------------------------------

  static String _formaterDate(DateTime date) {
    final jour = date.day.toString().padLeft(2, '0');
    final mois = date.month.toString().padLeft(2, '0');
    final annee = date.year.toString();

    final heure = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');

    return '$jour/$mois/$annee à $heure:$minute';
  }
}
