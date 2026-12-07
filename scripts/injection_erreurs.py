import pandas as pd, numpy as np, os

SRC = "/Volumes/workspace/projet4_supply_chain/raw_supply_chain/source_originale"
DST = "/Volumes/workspace/projet4_supply_chain/raw_supply_chain/source_avec_erreurs"
os.makedirs(DST, exist_ok=True)

TABLES = ["companies", "suppliers", "purchase_orders", "purchase_order_lines",
          "goods_receipts", "supplier_invoices", "supplier_payments"]
t = {n: pd.read_csv(f"{SRC}/{n}.csv", dtype=str) for n in TABLES}
po, lines, gr = t["purchase_orders"], t["purchase_order_lines"], t["goods_receipts"]

rng = np.random.default_rng(42)          # graine fixe : résultats reproductibles
log = []                                 # journal des erreurs injectées
def noter(table, ids, type_erreur, detail=""):
    for i in ids:
        log.append({"table": table, "id": i, "type_erreur": type_erreur, "detail": detail})
def tirer(pool, n):
    choix = list(rng.choice(pool, size=min(n, len(pool)), replace=False))
    for c in choix: pool.remove(c)
    return choix

# 0. Colonnes ajoutées : devise (USD partout au départ) et quantité reçue (absente de la source)
po["currency"] = "USD"
lines["currency"] = "USD"
qte = lines.assign(q=lines["quantity"].astype(int)).groupby("order_id")["q"].sum()
gr["quantity_received"] = gr["po_id"].map(qte).astype(object).map(lambda v: None if pd.isna(v) else str(int(v)))

# 1. Écarts de quantité (livraisons partielles et excédentaires)
pool = list(gr.index)
for i in tirer(pool, 55):
    gr.loc[i, "quantity_received"] = str(max(1, int(round(int(gr.loc[i, "quantity_received"]) * rng.uniform(0.5, 0.9)))))
    noter("goods_receipts", [gr.loc[i, "id"]], "livraison_partielle")
for i in tirer(pool, 25):
    gr.loc[i, "quantity_received"] = str(int(round(int(gr.loc[i, "quantity_received"]) * 1.1)) + 1)
    noter("goods_receipts", [gr.loc[i, "id"]], "livraison_excedentaire")

# 2. Dates incohérentes
ordre = po.set_index("id")["order_date"]
pool = list(gr.index)
for i in tirer(pool, 20):                # réception avant la commande
    d = pd.to_datetime(ordre.get(gr.loc[i, "po_id"])) - pd.Timedelta(days=int(rng.integers(1, 11)))
    gr.loc[i, "receipt_date"] = d.strftime("%Y-%m-%d")
    noter("goods_receipts", [gr.loc[i, "id"]], "date_reception_avant_commande")
for i in tirer(pool, 15):                # format JJ/MM/AAAA
    gr.loc[i, "receipt_date"] = pd.to_datetime(gr.loc[i, "receipt_date"]).strftime("%d/%m/%Y")
    noter("goods_receipts", [gr.loc[i, "id"]], "format_date_JJ/MM/AAAA")
for i in tirer(pool, 10):                # date nulle
    gr.loc[i, "receipt_date"] = np.nan
    noter("goods_receipts", [gr.loc[i, "id"]], "date_reception_nulle")
for i in tirer(pool, 5):                 # date aberrante
    gr.loc[i, "receipt_date"] = "2099-01-01"
    noter("goods_receipts", [gr.loc[i, "id"]], "date_reception_aberrante")
pool = list(po.index)
for i in tirer(pool, 15):
    po.loc[i, "order_date"] = pd.to_datetime(po.loc[i, "order_date"]).strftime("%d/%m/%Y")
    noter("purchase_orders", [po.loc[i, "id"]], "format_date_JJ/MM/AAAA")
for i in tirer(pool, 15):
    po.loc[i, "order_date"] = pd.to_datetime(po.loc[i, "order_date"]).strftime("%Y/%m/%d")
    noter("purchase_orders", [po.loc[i, "id"]], "format_date_AAAA/MM/JJ")
for i in tirer(pool, 10):
    po.loc[i, "expected_date"] = np.nan
    noter("purchase_orders", [po.loc[i, "id"]], "date_prevue_nulle")
for i in tirer(pool, 5):
    po.loc[i, "order_date"] = "1900-01-01"
    noter("purchase_orders", [po.loc[i, "id"]], "date_commande_aberrante")

# 3. Devises mixtes (le montant est exprimé dans la devise de la commande)
TAUX = {"CAD": 1.35, "EUR": 0.92}        # 1 USD = TAUX unités de la devise
pool = list(po.index)
for devise, n in (("CAD", 75), ("EUR", 75)):
    for i in tirer(pool, n):
        oid = po.loc[i, "id"]
        for c in ("subtotal", "gst_amount", "total_amount"):
            po.loc[i, c] = f"{float(po.loc[i, c]) * TAUX[devise]:.2f}"
        po.loc[i, "currency"] = devise
        m = lines["order_id"] == oid
        for c in ("unit_cost", "line_total", "gst_amount"):
            lines.loc[m, c] = (lines.loc[m, c].astype(float) * TAUX[devise]).round(2).astype(str)
        lines.loc[m, "currency"] = devise
        noter("purchase_orders", [oid], "devise_" + devise, f"montants x {TAUX[devise]}")

# 4. Doublons exacts (en dernier, pour copier les lignes déjà modifiées)
dup_po = po.sample(25, random_state=1)
dup_ln = lines[lines["order_id"].isin(dup_po["id"])]
dup_gr = gr.sample(15, random_state=2)
noter("purchase_orders", dup_po["id"], "doublon_exact")
noter("purchase_order_lines", dup_ln["id"], "doublon_exact")
noter("goods_receipts", dup_gr["id"], "doublon_exact")
po = pd.concat([po, dup_po], ignore_index=True)
lines = pd.concat([lines, dup_ln], ignore_index=True)
gr = pd.concat([gr, dup_gr], ignore_index=True)

# Écriture
t["purchase_orders"], t["purchase_order_lines"], t["goods_receipts"] = po, lines, gr
for n in TABLES:
    t[n].to_csv(f"{DST}/{n}.csv", index=False)
j = pd.DataFrame(log)
j.to_csv(f"{DST}/erreurs_injectees.csv", index=False)
print(j.groupby(["table", "type_erreur"]).size())
print({n: len(t[n]) for n in TABLES})
