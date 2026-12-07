-- ===== CELLULE 1 : réconciliation commandes <-> réceptions =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.gold_reconciliation_commandes_livraisons AS
WITH rec AS (
  SELECT po_id, SUM(quantity_received) AS quantite_recue, MAX(receipt_date) AS date_reception
  FROM workspace.projet4_supply_chain.silver_goods_receipts
  GROUP BY po_id
), q AS (
  SELECT DISTINCT po_id FROM workspace.projet4_supply_chain.v_gr_prep
  WHERE anomalie IS NOT NULL AND anomalie <> 'doublon'
), ref AS (
  SELECT GREATEST(MAX(order_date), (SELECT MAX(receipt_date) FROM workspace.projet4_supply_chain.silver_goods_receipts)) AS date_reference
  FROM workspace.projet4_supply_chain.silver_purchase_orders
), base AS (
  SELECT p.id AS po_id, p.po_number, p.supplier_id, s.name AS fournisseur,
    l.product_id, l.description AS article, p.order_date,
    COALESCE(p.expected_date, date_add(p.order_date, CAST(s.lead_time_days AS INT))) AS date_prevue,
    p.date_prevue_manquante AS date_prevue_estimee,
    l.quantity AS quantite_commandee,
    COALESCE(r.quantite_recue, 0) AS quantite_recue,
    r.date_reception, l.unit_cost_usd, p.devise_origine,
    (r.po_id IS NOT NULL) AS a_une_reception,
    (r.po_id IS NULL AND q.po_id IS NOT NULL) AS reception_en_quarantaine,
    ref.date_reference
  FROM workspace.projet4_supply_chain.silver_purchase_orders p
  JOIN workspace.projet4_supply_chain.silver_purchase_order_lines l ON l.order_id = p.id
  LEFT JOIN workspace.projet4_supply_chain.bronze_suppliers s ON s.id = p.supplier_id
  LEFT JOIN rec r ON r.po_id = p.id
  LEFT JOIN q ON q.po_id = p.id
  CROSS JOIN ref
)
SELECT *,
  CASE WHEN reception_en_quarantaine THEN NULL ELSE quantite_recue - quantite_commandee END AS ecart_quantite,
  CASE WHEN reception_en_quarantaine THEN NULL ELSE GREATEST(quantite_commandee - quantite_recue, 0) END AS reliquat,
  CASE WHEN reception_en_quarantaine THEN NULL ELSE ROUND((quantite_recue - quantite_commandee) * unit_cost_usd, 2) END AS valeur_ecart_usd,
  DATEDIFF(date_prevue, date_reference) AS jours_avant_echeance,
  DATEDIFF(date_prevue, order_date) AS delai_prevu_jours,
  DATEDIFF(date_reception, order_date) AS delai_reel_jours,
  DATEDIFF(date_reception, date_prevue) AS retard_jours,
  CASE WHEN reception_en_quarantaine THEN 'RECEPTION_EN_QUARANTAINE'
       WHEN NOT a_une_reception THEN 'NON_RECUE'
       WHEN quantite_recue < quantite_commandee THEN 'PARTIELLE'
       WHEN quantite_recue > quantite_commandee THEN 'EXCEDENTAIRE'
       ELSE 'COMPLETE' END AS statut_livraison,
  CASE WHEN reception_en_quarantaine THEN 'A_VERIFIER'
       WHEN NOT a_une_reception AND date_prevue < date_reference THEN 'RUPTURE'
       WHEN NOT a_une_reception AND DATEDIFF(date_prevue, date_reference) <= 7 THEN 'RISQUE_RUPTURE'
       WHEN NOT a_une_reception THEN 'EN_ATTENTE'
       WHEN quantite_recue < quantite_commandee THEN 'CRITIQUE'
       WHEN date_reception > date_prevue THEN 'SURVEILLANCE'
       ELSE 'OK' END AS niveau_risque
FROM base;

-- ===== CELLULE 2 : suivi des ruptures de stock par article et fournisseur =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.gold_suivi_ruptures_stock AS
SELECT product_id, article, fournisseur,
  COUNT(*) AS nb_commandes,
  SUM(CASE WHEN niveau_risque = 'RUPTURE' THEN 1 ELSE 0 END) AS nb_ruptures,
  SUM(CASE WHEN niveau_risque = 'RISQUE_RUPTURE' THEN 1 ELSE 0 END) AS nb_risque_rupture,
  SUM(CASE WHEN niveau_risque = 'CRITIQUE' THEN 1 ELSE 0 END) AS nb_critiques,
  SUM(CASE WHEN niveau_risque = 'SURVEILLANCE' THEN 1 ELSE 0 END) AS nb_retards,
  COALESCE(SUM(reliquat), 0) AS reliquat_total,
  ROUND(SUM(CASE WHEN niveau_risque IN ('RUPTURE', 'CRITIQUE') THEN reliquat * unit_cost_usd ELSE 0 END), 2) AS valeur_reliquat_usd,
  ROUND(AVG(retard_jours), 1) AS retard_moyen_jours,
  CASE WHEN SUM(CASE WHEN niveau_risque = 'RUPTURE' THEN 1 ELSE 0 END) > 0 THEN 'RUPTURE'
       WHEN SUM(CASE WHEN niveau_risque = 'RISQUE_RUPTURE' THEN 1 ELSE 0 END) > 0 THEN 'RISQUE_RUPTURE'
       WHEN SUM(CASE WHEN niveau_risque = 'CRITIQUE' THEN 1 ELSE 0 END) > 0 THEN 'CRITIQUE'
       WHEN SUM(CASE WHEN niveau_risque = 'SURVEILLANCE' THEN 1 ELSE 0 END) > 0 THEN 'SURVEILLANCE'
       ELSE 'OK' END AS risque_max
FROM workspace.projet4_supply_chain.gold_reconciliation_commandes_livraisons
GROUP BY product_id, article, fournisseur;

-- ===== CELLULE 3 : KPI par fournisseur =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.gold_kpi_logistique AS
SELECT fournisseur, supplier_id,
  COUNT(*) AS nb_commandes,
  ROUND(100 * AVG(CASE WHEN statut_livraison = 'COMPLETE' THEN 1.0 ELSE 0 END), 1) AS pct_livraison_complete,
  ROUND(100 * AVG(CASE WHEN statut_livraison = 'PARTIELLE' THEN 1.0 ELSE 0 END), 1) AS pct_partielle,
  ROUND(100 * AVG(CASE WHEN statut_livraison = 'EXCEDENTAIRE' THEN 1.0 ELSE 0 END), 1) AS pct_excedentaire,
  ROUND(100 * AVG(CASE WHEN date_reception IS NULL THEN NULL WHEN retard_jours > 0 THEN 1.0 ELSE 0 END), 1) AS pct_en_retard,
  ROUND(AVG(retard_jours), 1) AS retard_moyen_jours,
  COALESCE(SUM(reliquat), 0) AS reliquat_total,
  ROUND(SUM(valeur_ecart_usd), 2) AS valeur_ecart_net_usd,
  ROUND(SUM(ABS(valeur_ecart_usd)), 2) AS valeur_ecart_absolue_usd,
  SUM(CASE WHEN niveau_risque = 'RUPTURE' THEN 1 ELSE 0 END) AS nb_ruptures
FROM workspace.projet4_supply_chain.gold_reconciliation_commandes_livraisons
GROUP BY fournisseur, supplier_id;

-- ===== CELLULE 4 : qualité des données (synthèse des anomalies) =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.gold_qualite_donnees AS
WITH tot AS (
  SELECT 'purchase_orders' AS table_source, COUNT(*) AS nb_bronze FROM workspace.projet4_supply_chain.bronze_purchase_orders
  UNION ALL SELECT 'purchase_order_lines', COUNT(*) FROM workspace.projet4_supply_chain.bronze_purchase_order_lines
  UNION ALL SELECT 'goods_receipts', COUNT(*) FROM workspace.projet4_supply_chain.bronze_goods_receipts
), ev AS (
  SELECT table_source, type_anomalie, 'mise_en_quarantaine' AS traitement, COUNT(*) AS nb_lignes
  FROM workspace.projet4_supply_chain.anomalies_quarantaine GROUP BY table_source, type_anomalie
  UNION ALL SELECT 'purchase_orders', 'date_au_mauvais_format', 'corrigee', COUNT(*)
    FROM workspace.projet4_supply_chain.silver_purchase_orders WHERE date_commande_corrigee
  UNION ALL SELECT 'goods_receipts', 'date_au_mauvais_format', 'corrigee', COUNT(*)
    FROM workspace.projet4_supply_chain.silver_goods_receipts WHERE date_reception_corrigee
  UNION ALL SELECT 'purchase_orders', 'devise_convertie_en_usd', 'corrigee', COUNT(*)
    FROM workspace.projet4_supply_chain.silver_purchase_orders WHERE devise_origine <> 'USD'
  UNION ALL SELECT 'purchase_orders', 'date_prevue_manquante', 'estimee_avec_delai_fournisseur', COUNT(*)
    FROM workspace.projet4_supply_chain.silver_purchase_orders WHERE date_prevue_manquante
)
SELECT ev.*, tot.nb_bronze, ROUND(100.0 * ev.nb_lignes / tot.nb_bronze, 2) AS taux_pct
FROM ev JOIN tot ON ev.table_source = tot.table_source;
