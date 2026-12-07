# Projet 4 – Chaîne logistique et réconciliation (Databricks)

Cours 030522 – Base de données massives avancées (La Cité).

Pipeline Databricks en architecture médaillon sur la source Hugging Face `mindweave/purchasing-procurement-us`.

## Contenu
- `notebooks/00_source_et_erreurs.ipynb` : chargement de la source, Volume, injection reproductible d'erreurs (graine 42) et journal `erreurs_injectees.csv`.
- `notebooks/01_bronze.ipynb` : couche Bronze.
- `notebooks/02_silver.ipynb` : nettoyage, dédoublonnage, devises, dates, quarantaine.
- `notebooks/03_gold.ipynb` : réconciliation commandes/livraisons, niveaux de risque, ruptures, KPI, qualité.
- `sql/` : copie des requêtes Silver et Gold, testées en local.
- `presentation/` : diaporama du projet.

## Architecture
Source HF -> Volume `raw_supply_chain` -> Bronze -> Silver -> Gold -> tableau de bord AI/BI.
Schéma Unity Catalog : `workspace.projet4_supply_chain`.

## Notes
- Les quantités reçues, livraisons partielles et excédentaires sont simulées (la source n'a pas de quantité reçue).
- Date de référence = date maximale des données (2025-12-30).
- Format de dates ambigu supposé JJ/MM/AAAA.
