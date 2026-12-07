class DesktopPermissions {
  final Map<String, bool> valeurs;

  const DesktopPermissions(this.valeurs);

  factory DesktopPermissions.fromJson(Map<String, dynamic> json) {
    final source = json['permissions'] is Map
        ? Map<String, dynamic>.from(json['permissions'] as Map)
        : json;
    const champs = [
      'dashboard', 'caisse', 'factures', 'produit',
      'inventaire', 'transfert', 'approvision',
    ];
    return DesktopPermissions({
      for (final champ in champs) champ: source[champ] == true,
    });
  }

  bool autorise(String champ) => valeurs[champ] ?? false;
  bool get aUnAcces => valeurs.values.any((autorise) => autorise);
  bool get peutSynchroniserCatalogue =>
      const ['caisse', 'factures', 'produit', 'inventaire', 'transfert', 'approvision']
          .any(autorise);

  List<int> get indicesAutorises => [
    if (autorise('dashboard')) 0,
    if (autorise('caisse')) 1,
    if (autorise('factures')) 2,
    if (autorise('produit')) 3,
    if (autorise('inventaire')) 4,
    if (autorise('transfert')) 5,
    if (autorise('approvision')) 6,
  ];

  Map<String, bool> toJson() => valeurs;
}
