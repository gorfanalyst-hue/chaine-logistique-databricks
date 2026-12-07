# Projet 4 – Chaîne logistique et réconciliation (Databricks)

Cours 030522 – Base de données massives avancées (La Cité).

Pipeline Databricks en architecture médaillon sur la source Hugging Face `mindweave/purchasing-procurement-us`.

## Contenu
- `scripts/injection_erreurs.py` : injection reproductible d'erreurs (graine 42) + journal `erreurs_injectees.csv`.
- `sql/silver.sql` : nettoyage, dédoublonnage, conversion des devises et des dates, quarantaine des anomalies.
- `sql/gold.sql` : réconciliation commandes/livraisons, niveaux de risque, suivi des ruptures, KPI, qualité des données.
- `presentation/` : diaporama du projet.

## Architecture
Source HF -> Volume `raw_supply_chain` -> Bronze -> Silver -> Gold -> tableau de bord AI/BI.
Schéma Unity Catalog : `workspace.projet4_supply_chain`.

## Notes
- Les quantités reçues, livraisons partielles et excédentaires sont simulées (la source n'a pas de quantité reçue).
- Date de référence = date maximale des données (2025-12-30).
- Format de dates ambigu supposé JJ/MM/AAAA.
