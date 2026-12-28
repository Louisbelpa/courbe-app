# Tests unitaires BanquePerso

254 tests, lancés à chaque compilation par GitHub Actions. Contenu détaillé : [docs/TESTING.md](../docs/TESTING.md).

La cible `BanquePersoTests` est déjà dans le projet. Un nouveau fichier de test doit être ajouté à cette cible.

## Recréer la cible de test (seulement si elle a disparu)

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

## Exemples (`BanquePersoTests.swift`)

- **SalaryDetection**, **Date (SalaryPeriod)**, **Double (CurrencyFormatter)**
- **Cohérence** : début de période < fin de période
