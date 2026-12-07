/// Période d’affichage et de synchronisation des factures : hier et aujourd’hui.
class PeriodeFactures {
  PeriodeFactures._();

  static ({DateTime debut, DateTime fin}) get bornes {
    final maintenant = DateTime.now();
    return (
      debut: DateTime(maintenant.year, maintenant.month, maintenant.day - 1),
      fin: DateTime(maintenant.year, maintenant.month, maintenant.day + 1),
    );
  }

  static bool contient(
    DateTime? date, {
    ({DateTime debut, DateTime fin})? periode,
  }) {
    if (date == null) return false;

    final bornesJour = periode ?? bornes;
    final dateLocale = date.toLocal();
    return !dateLocale.isBefore(bornesJour.debut) &&
        dateLocale.isBefore(bornesJour.fin);
  }
}
