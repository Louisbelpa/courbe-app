# Tests unitaires BanquePerso

## Ajouter la cible de test dans Xcode

1. **Ouvrir le projet** dans Xcode.
2. **File → New → Target…**
3. Choisir **iOS → Unit Testing Bundle**, Next.
4. **Product Name** : `BanquePersoTests`  
   **Team** : comme l’app.  
   **Project** : BanquePerso.  
   **Target to be Tested** : BanquePerso.  
   Finish.
5. **Supprimer** le fichier `BanquePersoTests.swift` que Xcode a créé dans le groupe du target (s’il en crée un).
6. **Ajouter le fichier existant** : clic droit sur le groupe `BanquePersoTests` → **Add Files to "BanquePerso"…** → sélectionner `BanquePersoTests/BanquePersoTests.swift` (cocher la cible **BanquePersoTests**).
7. Vérifier que le **scheme** inclut les tests : **Product → Scheme → Edit Scheme…** → onglet **Test** → cocher **BanquePersoTests**.

## Lancer les tests en Release

1. **Product → Scheme → Edit Scheme…**
2. Onglet **Test** → **Info**.
3. **Build Configuration** : passer à **Release** (pour exécuter les tests sur l’app compilée en Release).
4. Fermer puis **Product → Test** (⌘U).

## Lancer les tests (Debug)

- **Product → Test** (⌘U) ou le bouton ▶️ à côté d’une méthode de test.

## Contenu des tests

- **SalaryDetection** : `looksLikeSalary`, `isLikelySalary`
- **Date (SalaryPeriod)** : `startOfSalaryPeriod`, `endOfSalaryPeriod` (jour 1 et 25)
- **Double (CurrencyFormatter)** : `currencyFormatted`, `compactChartCurrency`
- **Cohérence** : début de période < fin de période
