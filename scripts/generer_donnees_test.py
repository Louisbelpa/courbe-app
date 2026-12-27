#!/usr/bin/env python3
"""Génère le jeu de données des tests : tout est inventé, rien ne vient d'une vraie sauvegarde.

Usage : python3 scripts/generer_donnees_test.py
Le résultat est toujours le même (tirage fixe), pour des tests stables.
"""

import json
import random
import uuid
from datetime import date, timedelta
from pathlib import Path

SORTIE = Path(__file__).resolve().parent.parent / "BanquePersoTests/Fixtures/donnees_inventees.json"
DEBUT, FIN = date(2025, 1, 1), date(2026, 3, 31)

CATEGORIES = [
    ("Courses", "cart.fill", "#4CAF50"), ("Logement", "house.fill", "#3F51B5"),
    ("Transport", "car.fill", "#FF9800"), ("Loisirs", "gamecontroller.fill", "#9C27B0"),
    ("Santé", "cross.case.fill", "#F44336"), ("Restaurant", "fork.knife", "#795548"),
    ("Abonnements", "repeat", "#009688"), ("Épargne", "banknote.fill", "#607D8B"),
]
# Marchand, catégorie, montant minimum, montant maximum.
MARCHANDS = [
    ("Supermarché Alpha", "Courses", 12, 140), ("Boulangerie Centrale", "Courses", 2, 15),
    ("Station Essence Nord", "Transport", 30, 80), ("Transport Express", "Transport", 2, 45),
    ("Cinéma Lumière", "Loisirs", 9, 30), ("Librairie Papier", "Loisirs", 8, 50),
    ("Pharmacie du Centre", "Santé", 5, 60), ("Pizzeria Roma", "Restaurant", 11, 55),
]
# Marchand, catégorie, montant, jour du mois.
CHARGES = [
    ("Loyer Mensuel", "Logement", 800, 5), ("Électricité Réseau", "Logement", 60, 12),
    ("Internet Fibre", "Abonnements", 30, 8), ("Téléphonie Mobile", "Abonnements", 10, 20),
    ("Assurance Habitation", "Logement", 15, 15),
]

hasard = random.Random(20260101)


def identifiant() -> str:
    return str(uuid.UUID(int=hasard.getrandbits(128), version=4)).upper()


def horodatage(jour: date) -> str:
    return f"{jour.isoformat()}T10:00:00Z"


def profil(nom: str, salaire: float, par_mois: int) -> tuple[dict, dict]:
    id_profil, compte, livret = identifiant(), identifiant(), identifiant()
    banque = identifiant().lower()
    categories = {nom_categorie: identifiant() for nom_categorie, _, _ in CATEGORIES}
    operations = []

    def operation(jour: date, montant: float, marchand: str, categorie: str | None = None, **champs) -> None:
        ligne = {
            "id": identifiant(), "accountId": compte, "amount": round(float(montant), 2), "date": horodatage(jour),
            "merchant": marchand, "note": "", "type": "expense", "isRecurrent": False, "isHidden": False,
            "splitItems": [], "finaryTransactionId": f"eb_{banque}_test{len(operations):05d}",
        }
        if categorie:
            ligne["categoryId"] = categories[categorie]
        operations.append(ligne | champs)

    mois = DEBUT
    while mois <= FIN:
        suivant = (mois + timedelta(days=32)).replace(day=1)
        operation(mois, salaire, "Salaire Mensuel", type="income", incomeSource="salary")
        operation(mois + timedelta(days=9), 25, "Remboursement Frais", type="income", incomeSource="refund")
        for marchand, categorie, montant, jour in CHARGES:
            # Seule la première échéance porte la récurrence, comme dans l'app.
            serie = {"isRecurrent": True, "recurrenceFrequencyRaw": "monthly"} if mois == DEBUT else {}
            operation(mois.replace(day=jour), montant, marchand, categorie, **serie)
        for _ in range(par_mois):
            marchand, categorie, mini, maxi = hasard.choice(MARCHANDS)
            jour = mois + timedelta(days=hasard.randrange((suivant - mois).days))
            operation(jour, hasard.uniform(mini, maxi), marchand, categorie)
        mois = suivant

    vide = {"isHidden": False, "isSavings": False, "showInEpargneSection": False}
    store = {
        "version": 1,
        "exportDate": horodatage(FIN),
        "accounts": [
            vide | {"id": compte, "name": "Compte Courant", "balance": 1500.0, "finaryAccountId": banque,
                    "iconName": "building.columns.fill", "sortOrder": 0},
            vide | {"id": livret, "name": "Livret", "balance": 3000.0, "iconName": "banknote.fill",
                    "isSavings": True, "showInEpargneSection": True, "sortOrder": 1},
        ],
        "categories": [
            {"id": categories[n], "name": n, "icon": icone, "colorHex": couleur, "isDefault": True, "sortOrder": rang}
            for rang, (n, icone, couleur) in enumerate(CATEGORIES)
        ],
        "autoRules": [
            {"id": identifiant(), "categoryId": categories["Courses"], "keyword": "supermarche", "isActive": True, "sortOrder": 0},
        ],
        "transactions": operations,
        "finaryAccounts": [
            {"id": identifiant().lower(), "name": "Portefeuille ETF", "bankName": "Banque Alpha", "accountType": "pea",
             "balance": 1000.0, "buyingValue": 900.0, "upnl": 100.0, "currencyCode": "EUR", "isHidden": False,
             "lastSyncedAt": horodatage(FIN)},
        ],
        "portfolioSnapshots": [
            {"date": horodatage(FIN - timedelta(days=j)), "finaryTotal": 1000.0 - j, "powensTotal": 0.0} for j in range(12)
        ],
        "manualInvestmentAccounts": [],
        "savingsGoals": [],
    }
    infos = {
        "id": id_profil, "name": nom, "icon": "person.fill", "colorHex": "#1F7A55", "savingsGoalPercent": 20,
        "showBourse": True, "showEpargne": True, "storeRelativePath": f"BanquePerso_{id_profil}.store",
    }
    return infos, {"profileId": id_profil, "store": store}


profils = [profil("Profil 1", 2000, 20), profil("Profil 2", 1000, 8)]
sauvegarde = {
    "version": 2,
    "exportDate": horodatage(FIN),
    "activeProfileId": profils[0][0]["id"],
    "profiles": [infos for infos, _ in profils],
    "profileStores": [store for _, store in profils],
}
SORTIE.write_text(json.dumps(sauvegarde, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{SORTIE.name} : {sum(len(s['store']['transactions']) for _, s in profils)} opérations")
