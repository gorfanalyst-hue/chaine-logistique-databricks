-- ===== CELLULE 1 : taux de change (devise pivot : USD) =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.ref_taux_change AS
SELECT * FROM VALUES ('USD', 1.00), ('CAD', 1.35), ('EUR', 0.92) AS t(devise, unites_par_usd);

-- ===== CELLULE 2 : commandes (dédoublonnage, dates, devises) =====
CREATE OR REPLACE VIEW workspace.projet4_supply_chain.v_po_prep AS
WITH num AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY po_number ORDER BY _ingestion_ts, id) AS rn
  FROM workspace.projet4_supply_chain.bronze_purchase_orders
), d AS (
  SELECT n.*,
    COALESCE(try_to_date(order_date, 'yyyy-MM-dd'), try_to_date(order_date, 'dd/MM/yyyy'), try_to_date(order_date, 'yyyy/MM/dd')) AS order_date_clean,
    COALESCE(try_to_date(expected_date, 'yyyy-MM-dd'), try_to_date(expected_date, 'dd/MM/yyyy'), try_to_date(expected_date, 'yyyy/MM/dd')) AS expected_date_clean,
    t.unites_par_usd,
    to_json(struct(n.id, n.po_number, n.order_date, n.expected_date, n.currency, n.total_amount)) AS ligne_brute
  FROM num n LEFT JOIN workspace.projet4_supply_chain.ref_taux_change t ON n.currency = t.devise
)
SELECT *,
  CASE WHEN rn > 1 THEN 'doublon'
       WHEN order_date_clean IS NULL THEN 'date_commande_illisible'
       WHEN order_date_clean < DATE'2020-01-01' OR order_date_clean > current_date() THEN 'date_commande_aberrante'
       WHEN unites_par_usd IS NULL THEN 'devise_inconnue'
  END AS anomalie
FROM d;

CREATE OR REPLACE TABLE workspace.projet4_supply_chain.silver_purchase_orders AS
SELECT id, company_id, supplier_id, po_number, status,
  order_date_clean AS order_date,
  expected_date_clean AS expected_date,
  (order_date <> CAST(order_date_clean AS STRING)) AS date_commande_corrigee,
  (expected_date_clean IS NULL) AS date_prevue_manquante,
  currency AS devise_origine,
  CAST(total_amount AS DECIMAL(18,2)) AS total_origine,
  CAST(ROUND(CAST(subtotal AS DOUBLE) / unites_par_usd, 2) AS DECIMAL(18,2)) AS subtotal_usd,
  CAST(ROUND(CAST(gst_amount AS DOUBLE) / unites_par_usd, 2) AS DECIMAL(18,2)) AS gst_usd,
  CAST(ROUND(CAST(total_amount AS DOUBLE) / unites_par_usd, 2) AS DECIMAL(18,2)) AS total_usd,
  _ingestion_ts
FROM workspace.projet4_supply_chain.v_po_prep
WHERE anomalie IS NULL;

-- ===== CELLULE 3 : lignes de commande =====
CREATE OR REPLACE VIEW workspace.projet4_supply_chain.v_lines_prep AS
WITH num AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY id ORDER BY _ingestion_ts) AS rn
  FROM workspace.projet4_supply_chain.bronze_purchase_order_lines
)
SELECT n.*, t.unites_par_usd,
  to_json(struct(n.id, n.order_id, n.quantity, n.line_total, n.currency)) AS ligne_brute,
  CASE WHEN rn > 1 THEN 'doublon'
       WHEN t.unites_par_usd IS NULL THEN 'devise_inconnue'
       WHEN p.id IS NULL THEN 'commande_absente_du_silver'
  END AS anomalie
FROM num n
LEFT JOIN workspace.projet4_supply_chain.ref_taux_change t ON n.currency = t.devise
LEFT JOIN workspace.projet4_supply_chain.silver_purchase_orders p ON n.order_id = p.id;

CREATE OR REPLACE TABLE workspace.projet4_supply_chain.silver_purchase_order_lines AS
SELECT id, order_id, product_id, description,
  CAST(quantity AS INT) AS quantity,
  currency AS devise_origine,
  CAST(unit_cost AS DECIMAL(18,2)) AS unit_cost_origine,
  CAST(ROUND(CAST(unit_cost AS DOUBLE) / unites_par_usd, 2) AS DECIMAL(18,2)) AS unit_cost_usd,
  CAST(ROUND(CAST(line_total AS DOUBLE) / unites_par_usd, 2) AS DECIMAL(18,2)) AS line_total_usd,
  _ingestion_ts
FROM workspace.projet4_supply_chain.v_lines_prep
WHERE anomalie IS NULL;

-- ===== CELLULE 4 : réceptions =====
CREATE OR REPLACE VIEW workspace.projet4_supply_chain.v_gr_prep AS
WITH num AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY id ORDER BY _ingestion_ts) AS rn
  FROM workspace.projet4_supply_chain.bronze_goods_receipts
), d AS (
  SELECT n.*,
    COALESCE(try_to_date(receipt_date, 'yyyy-MM-dd'), try_to_date(receipt_date, 'dd/MM/yyyy'), try_to_date(receipt_date, 'yyyy/MM/dd')) AS receipt_date_clean,
    p.order_date AS order_date_po,
    to_json(struct(n.id, n.po_id, n.receipt_date, n.quantity_received)) AS ligne_brute
  FROM num n LEFT JOIN workspace.projet4_supply_chain.silver_purchase_orders p ON n.po_id = p.id
)
SELECT *,
  CASE WHEN rn > 1 THEN 'doublon'
       WHEN receipt_date IS NULL THEN 'date_reception_nulle'
       WHEN receipt_date_clean IS NULL THEN 'date_reception_illisible'
       WHEN receipt_date_clean < DATE'2020-01-01' OR receipt_date_clean > current_date() THEN 'date_reception_aberrante'
       WHEN order_date_po IS NOT NULL AND receipt_date_clean < order_date_po THEN 'reception_avant_commande'
  END AS anomalie
FROM d;

CREATE OR REPLACE TABLE workspace.projet4_supply_chain.silver_goods_receipts AS
SELECT id, po_id,
  receipt_date_clean AS receipt_date,
  (receipt_date <> CAST(receipt_date_clean AS STRING)) AS date_reception_corrigee,
  CAST(quantity_received AS INT) AS quantity_received,
  received_by, _ingestion_ts
FROM workspace.projet4_supply_chain.v_gr_prep
WHERE anomalie IS NULL;

-- ===== CELLULE 5 : table de quarantaine (doublons et lignes critiques) =====
CREATE OR REPLACE TABLE workspace.projet4_supply_chain.anomalies_quarantaine AS
SELECT 'purchase_orders' AS table_source, id, anomalie AS type_anomalie, ligne_brute, current_timestamp() AS date_quarantaine
FROM workspace.projet4_supply_chain.v_po_prep WHERE anomalie IS NOT NULL
UNION ALL
SELECT 'purchase_order_lines', id, anomalie, ligne_brute, current_timestamp()
FROM workspace.projet4_supply_chain.v_lines_prep WHERE anomalie IS NOT NULL
UNION ALL
SELECT 'goods_receipts', id, anomalie, ligne_brute, current_timestamp()
FROM workspace.projet4_supply_chain.v_gr_prep WHERE anomalie IS NOT NULL;
