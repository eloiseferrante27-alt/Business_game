"""Module finance du moteur d'usine (ADR 0013, tranche D2 ; annexe 0013 §4 et §4 bis, étape 4).

Fonctions pures : l'état entre, un nouvel état sort (copie profonde), le hasard vient de `random.Random` dérivé de la
graine de la spec, de la semaine et de l'id de la créance. `factory_game` (étape 5) les branche dans `advance`.
Conventions de calcul (D1) : jours calendaires (365), hors taxe, taux nominal proportionnel `rate_year / 52`.

L'état de la partie porte `cash`, `week` et `finance` ({receivables, payables, loans, investments, agios, penalties,
finance_cost}) ; `penalties` = pénalités et indemnités reçues moins payées ; `finance_cost` = agios + intérêts +
coût des cessions + escomptes accordés + pénalités payées - escomptes obtenus - pénalités reçues, relances exclues.
`borrowed` : capital emprunté depuis le début, par offre (plafond du prêt d'équipement) ; une créance escomptée porte
`prepaid` : payée la semaine suivante, sans tirage de retard.
"""

import copy
import math
import random
from typing import Any

WEEKS_PER_YEAR = 52
DAYS_PER_YEAR = 365


def npv(capex: float, annual_cash_flow: float, life_years: int, rate_year: float, residual_value: float = 0) -> float:
    """VAN = -capex + somme(flux / (1 + r)^t, t = 1..n) + valeur résiduelle / (1 + r)^n (annexe 0013 §4.4)."""
    pv = sum(annual_cash_flow / (1 + rate_year) ** t for t in range(1, life_years + 1))
    return -capex + pv + residual_value / (1 + rate_year) ** life_years


def initial() -> dict[str, Any]:
    return {"receivables": [], "payables": [], "loans": [], "investments": [], "borrowed": {}, "agios": 0.0,
            "penalties": 0.0, "finance_cost": 0.0}  # fmt: skip


def terms_week(week: int, terms_days: int) -> int:
    """Semaine d'échéance : semaine de la vente ou de la livraison + délai en jours arrondi aux semaines au-dessus."""
    return week + math.ceil(terms_days / 7)


def days_late(week: int, due: dict[str, Any]) -> int:
    return 7 * max(0, week - due["terms_week"])


def late_charges(spec: dict[str, Any], week: int, due: dict[str, Any]) -> float:
    """Pénalités (montant x taux annuel x jours de retard / 365) plus indemnité forfaitaire, 0 si la facture n'est
    pas en retard."""
    fin = spec["finance"]
    if not due["late"]:
        return 0.0
    return (
        round(due["amount"] * fin["late_penalty_rate_year"] * days_late(week, due) / DAYS_PER_YEAR, 2)
        + fin["recovery_fee"]
    )


def _due(prefix: str, week: int, n: int, counterparty: str, amount: float, terms_days: int) -> dict[str, Any]:
    due = terms_week(week, terms_days)
    return {"id": f"{prefix}{week}-{n}", "counterparty": counterparty, "amount": round(amount, 2), "due_week": due,
            "terms_week": due, "late": False}  # fmt: skip


def is_late(spec: dict[str, Any], week: int, due_id: str, bonus: float = 0.0) -> bool:
    """Tirage de retard d'une créance à son échéance : graine de la spec, semaine, id (même résultat à chaque rejeu)."""
    share = min(1.0, spec["finance"]["customer_late_share"] + bonus)
    return random.Random(f"{spec['seed']}:{week}:{due_id}").random() < share


def week_close(
    spec: dict[str, Any], state: dict[str, Any], sales: list[tuple[str, float]], purchases: list[tuple[str, float]],
    late_bonus: float = 0.0,
) -> dict[str, Any]:  # fmt: skip
    """Règlements de la semaine `state["week"]`, dans l'ordre de l'annexe §4.3 : créances et dettes nées des ventes
    et des achats (`sales`, `purchases` : [(contrepartie, montant)]), créances échues (encaissées ou en retard),
    dettes échues tant que le découvert le permet, intérêts et amortissement des prêts, agios. `state["cash"]`
    porte déjà les flux payés comptant ; `late_bonus` : points de l'aléa `late_share`."""
    fin, new = spec["finance"], copy.deepcopy(state)
    f, week = new["finance"], new["week"]
    for prefix, rows, items, days in (("r", sales, f["receivables"], fin["customer_terms_days"]),
                                      ("p", purchases, f["payables"], fin["supplier_terms_days"])):  # fmt: skip
        items += [
            _due(prefix, week, n, who, amount, days) for n, (who, amount) in enumerate(rows, start=1) if amount > 0
        ]
    for r in sorted((r for r in f["receivables"] if r["due_week"] <= week), key=lambda r: (r["due_week"], r["id"])):
        if not r["late"] and not r.get("prepaid") and is_late(spec, week, r["id"], late_bonus):
            r["late"], r["due_week"] = True, week + max(1, fin["customer_late_weeks"])
            continue
        extra = late_charges(spec, week, r)
        new["cash"] += r["amount"] + extra
        f["penalties"] += extra
        f["finance_cost"] -= extra
        f["receivables"].remove(r)
    for p in sorted((p for p in f["payables"] if p["due_week"] <= week), key=lambda p: (p["due_week"], p["id"])):
        extra = late_charges(spec, week, p)
        if new["cash"] - p["amount"] - extra < -fin["overdraft_limit"]:
            p["late"], p["due_week"] = True, week + 1
            continue
        new["cash"] -= p["amount"] + extra
        f["penalties"] -= extra
        f["finance_cost"] += extra
        f["payables"].remove(p)
    kinds = {o["id"]: o["kind"] for o in fin["loan_offers"]}
    for loan in list(f["loans"]):
        interest = round(loan["principal"] * loan["rate_week"], 2)
        new["cash"] -= interest
        f["finance_cost"] += interest
        if kinds[loan["offer_id"]] == "emprunt":
            repaid = round(loan["principal"] / loan["weeks_left"], 2)
        else:
            repaid = loan["principal"] if loan["weeks_left"] <= 1 else 0.0
        new["cash"] -= repaid
        loan["principal"] = round(loan["principal"] - repaid, 2)
        loan["weeks_left"] -= 1
        if loan["weeks_left"] <= 0 or loan["principal"] <= 0:
            f["loans"].remove(loan)
    agios = round(max(0.0, -new["cash"]) * spec["economy"]["interest_rate_week"], 2)
    new["cash"] = round(new["cash"] - agios, 2)
    f["agios"] = round(f["agios"] + agios, 2)
    f["finance_cost"] = round(f["finance_cost"] + agios, 2)
    f["penalties"] = round(f["penalties"], 2)
    return new


def forecast_cash(spec: dict[str, Any], state: dict[str, Any], weeks_ahead: int, weekly_costs: float) -> float:
    """Trésorerie prévue dans `weeks_ahead` semaines (annexe §4 bis) : trésorerie + créances non en retard échues d'ici
    là - dettes et remboursements échus d'ici là - `weeks_ahead` x coûts payés comptant d'une semaine."""
    f, last = state["finance"], state["week"] + weeks_ahead - 1
    kinds = {o["id"]: o["kind"] for o in spec["finance"]["loan_offers"]}
    due_in = sum(r["amount"] for r in f["receivables"] if not r["late"] and r["due_week"] <= last)
    due_out = sum(p["amount"] for p in f["payables"] if p["due_week"] <= last)
    repay = sum(
        loan["principal"] if kinds[loan["offer_id"]] == "credit_court_terme" and loan["weeks_left"] <= weeks_ahead
        else loan["principal"] / loan["weeks_left"] * min(weeks_ahead, loan["weeks_left"])
        if kinds[loan["offer_id"]] == "emprunt" else 0.0
        for loan in f["loans"]
    )  # fmt: skip
    return state["cash"] + due_in - due_out - repay - weeks_ahead * weekly_costs


def pilot(
    spec: dict[str, Any], state: dict[str, Any], played: set[str], weekly_costs: float, mp: float = 0.0
) -> list[dict[str, Any]]:  # fmt: skip
    """Décisions du pilote de la finance au début de la semaine w, sur l'état d'avant la simulation (règle du pack
    finance_entreprise, au-dessus de `pilote_automatique`) ; `weekly_costs` = C coûts payés comptant et `mp` = M matière
    de la semaine w - 1. Relance des retards (X = gain net), encaisse de sécurité S = C + M, crédit court terme
    max(S - P, G) à partir de la semaine 2 (P = pire point sur 12 semaines, G = manque sur 4), puis escompte (échéance
    au-delà de w + 3) ou affacturage tant que G > 0. Format des actions : {"action", "values"}."""
    fin, week, f = spec["finance"], state["week"], state["finance"]
    left = spec["meta"]["weeks"] - week + 1
    out: list[dict[str, Any]] = []
    dun = [r for r in f["receivables"] if r["late"] and r["due_week"] > week] if "relancer_client" not in played else []
    out += [{"action": "relancer_client", "values": {"receivable": r["id"]}} for r in dun]
    x = sum(r["amount"] - fin["dunning_cost"] for r in dun)
    safety = weekly_costs + mp
    tc, ts = math.ceil(fin["customer_terms_days"] / 7), math.ceil(fin["supplier_terms_days"] / 7)
    rev = sum(p["demand"] * p["price"] for p in spec["products"]) * (1 - fin["customer_late_share"])
    cash = [forecast_cash(spec, state, h, weekly_costs) for h in range(1, min(12, left) + 1)]
    worst = min(c + rev * max(0, h - tc) - mp * max(0, h - ts) + x for h, c in enumerate(cash, start=1))
    gap = safety - min(cash[:4]) - x
    need = max(safety - worst, gap)
    offer = next(o for o in fin["loan_offers"] if o["kind"] == "credit_court_terme")
    running = {loan["offer_id"] for loan in f["loans"]}
    if need > 0 and week >= 2 and "emprunter" not in played and offer["id"] not in running:
        amount = min(offer["max_principal"], math.ceil(need / 1000) * 1000)
        out.append({"action": "emprunter", "values": {"offer": offer["id"], "amount": amount}})
        gap -= amount
    for r in sorted((r for r in f["receivables"] if not r["late"]), key=lambda r: -r["due_week"]):
        if gap <= 0:
            break
        if r["due_week"] > week + 3 and cash[0] + x >= safety and "proposer_escompte" not in played:
            out.append({"action": "proposer_escompte", "values": {"receivable": r["id"]}})
            gap -= r["amount"] * (1 - fin["discount_rate"])
        elif "affacturer" not in played:
            out.append({"action": "affacturer", "values": {"receivable": r["id"]}})
            gap -= r["amount"] * (1 - fin["factoring_fee_rate"])
    return out


def indicators(
    spec: dict[str, Any], state: dict[str, Any], weeks: int, revenue: float, purchases: float, stock_value: float
) -> dict[str, float]:  # fmt: skip
    """FINANCE_INDICATORS de la fin de la semaine `weeks` : `revenue` et `purchases` cumulés de la partie, `stock_value`
    = stocks valorisés au coût. Jours calendaires ; 0 si le dénominateur est nul (annexe §4.5)."""
    f = state["finance"]
    kinds = {o["id"]: o["kind"] for o in spec["finance"]["loan_offers"]}
    receivables = sum(r["amount"] for r in f["receivables"])
    payables = sum(p["amount"] for p in f["payables"])
    short_debt = sum(loan["principal"] for loan in f["loans"] if kinds[loan["offer_id"]] == "credit_court_terme")
    sales_day = revenue / (7 * weeks) if weeks else 0.0
    purchases_day = purchases / (7 * weeks) if weeks else 0.0
    # fiche bfr-tresorerie-nette-insee : trésorerie diminuée des dettes financières à court terme ; `cash` est déjà
    # net du découvert (négatif), le crédit court terme est retranché ici
    return {
        "net_cash": round(state["cash"] - short_debt),
        "wcr_days": round((stock_value + receivables - payables) / sales_day, 1) if sales_day else 0.0,
        "dso": round(receivables / sales_day, 1) if sales_day else 0.0,
        "dpo": round(payables / purchases_day, 1) if purchases_day else 0.0,
        "agios": round(f["agios"]), "finance_cost": round(f["finance_cost"]),
    }  # fmt: skip
