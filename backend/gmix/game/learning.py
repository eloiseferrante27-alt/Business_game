"""Couche pédagogique facultative d'une partie (cahier d'exigences G-MIX v1.0 : PED, SCN, CRI, DAT, MOD) : objectifs
observables, missions, progression partagée et cycle de vie des crises. Fonctions pures, appelées par le moteur sous
le verrou du lobby ; elles ne calculent aucun KPI et ne modifient ni stock, ni coût, ni effet : elles lisent l'état
du moteur et tiennent `state["learning"]`.

`spec["learning"]` absent (anciens jeux) : aucun de ces blocs, comportement historique inchangé (DAT-04).
Catalogue : ai/learning/catalog.yaml. Contrat : SimSpec.learning (spec.py), docs/pedagogie/contrats.md.
"""

import copy
import functools
import uuid
from typing import Any

import yaml

from gmix.settings import get_settings

MISSION_STATUSES = ("a_decouvrir", "en_travail", "preuve_deposee", "evaluee")
CRISIS_STATUSES = ("annoncee", "active", "en_traitement", "resolue", "remplacee")
# Outils de base de la tablette (registre distinct de spec.tools, DAT-01).
BASIC_TOOLS = {"surexel": "SurExel", "carte": "Carte schématique", "recherche": "Recherche", "documents": "Documents"}
# Chemins de données qu'une mission peut citer : état public (`state.`) ou spec publique (`spec.`) ; liste fermée.
DATA_SOURCES = {
    "factory.stocks.mp": ("state", "Stock matière, en route et point de commande"),
    "factory.stocks.pf": ("state", "Stock de produits finis et capacité"),
    "factory.stocks.spares": ("state", "Pièces de rechange"),
    "factory.lines": ("state", "Lignes : goulot, débits attendu et réel, encours"),
    "factory.machines": ("state", "Machines : état, pannes, arrêts"),
    "factory.orders": ("state", "Ordres de fabrication et commandes clients"),
    "pending": ("state", "Commandes de matière en route"),
    "history": ("state", "Historique des semaines calculées"),
    "kpis": ("state", "Indicateurs de la dernière semaine calculée"),
    "offers": ("spec", "Offres fournisseurs : prix, délai, fiabilité, minimum"),
    "scenario.documents": ("state", "Documents de l'étape du scénario guidé"),
}
SCENARIO_ACTIONS = frozenset({"commencer", "choisir", "valider"})
# Crises émergentes (CRI-01) : situations mesurées par le moteur sur la dernière semaine calculée.
EMERGENT = {
    "rupture": ("Rupture de matière", "stock_mp", "critical"),
    "panne_goulot": ("Panne au goulot", "production", "critical"),
    "attente_piece": ("Attente de pièce de rechange", "maintenance", "warning"),
    "saturation_pf": ("Magasin de produits finis saturé", "entrepot_pf", "warning"),
    "tresorerie_negative": ("Trésorerie négative", "pilotage", "critical"),
}
# Service touché par un aléa du pack et actions qui y répondent (page 7 du cahier).
EVENT_SCOPE = {
    "retard_transport": ("stock_mp", ["commander_mp"]),
    "hausse_matieres": ("pilotage", ["commander_mp", "lancer_of"]),
    "commande_exceptionnelle": ("production", ["lancer_of", "proteger_goulot"]),
    "creux_de_demande": ("pilotage", ["lancer_of", "commander_mp"]),
    "lot_mp_non_conforme": ("reception", ["commander_mp"]),
    "vague_de_chaleur": ("maintenance", ["preventif", "pieces_rechange", "priorite_reparation"]),
}
EMERGENT_ACTIONS = {
    "rupture": ["commander_mp"],
    "panne_goulot": ["preventif", "proteger_goulot"],
    "attente_piece": ["pieces_rechange"],
    "saturation_pf": ["lancer_of"],
    "tresorerie_negative": ["commander_mp"],
}


@functools.lru_cache
def catalog() -> dict[str, Any]:
    path = get_settings().gmix_ai_dir / "learning" / "catalog.yaml"
    return yaml.safe_load(path.read_text(encoding="utf-8"))


# --- contrat ----------------------------------------------------------------------------------------------------


def spec_actions(spec: dict[str, Any]) -> set[str]:
    actions = {a["id"] for m in spec.get("modules", []) for a in m["actions"]}
    return actions | (SCENARIO_ACTIONS if spec.get("scenario") else set())


def role_actions(spec: dict[str, Any], role_id: str) -> set[str]:
    role = next((r for r in spec.get("roles", []) if r["id"] == role_id), None)
    if role is None:
        return set()
    if role.get("actions"):
        return set(role["actions"])
    module = next((m for m in spec["modules"] if m["id"] == role["module_id"]), None)
    return {a["id"] for a in module["actions"]} if module else set()


def objective_errors(spec: dict[str, Any], objective: dict[str, Any], mode: str = "weekly") -> list[str]:
    """Raisons pour lesquelles un objectif n'est pas travaillable dans cette partie (vide : compatible). En mode guidé,
    seules les actions du scénario sont jouables (MOD-01)."""
    oid, errors = objective["id"], []
    actions = SCENARIO_ACTIONS & spec_actions(spec) if mode == "guided" else spec_actions(spec)
    playable = [a for a in objective["action_ids"] if a in actions]
    if not playable:
        errors.append(f"objectif {oid} : aucune action jouable ({', '.join(objective['action_ids'])})")
    notions = {n["id"] for n in spec.get("notions", [])}
    errors += [f"objectif {oid} : notion inconnue {n}" for n in objective.get("notion_ids", []) if n not in notions]
    indicators = {c["id"] for c in spec.get("criteria", [])} | set(spec.get("targets", {})) | {"good_share"}
    if spec.get("scenario"):
        indicators |= {"score", "otif_scenario"}
    if objective.get("indicator") and objective["indicator"] not in indicators:
        errors.append(f"objectif {oid} : indicateur indisponible {objective['indicator']}")
    for role_id in objective.get("role_ids", []):
        if not role_actions(spec, role_id) & set(playable):
            errors.append(f"objectif {oid} : le rôle {role_id} n'a aucune de ses actions")
    return errors


def check(spec: dict[str, Any]) -> list[str]:
    """Références du bloc `learning` contre la partie réelle (DAT-01) ; listes autorisées, aucune référence libre."""
    learning = spec.get("learning")
    if not learning:
        return []
    errors: list[str] = []
    objectives = {o["id"]: o for o in learning["objectives"]}
    for objective in learning["objectives"]:
        errors += objective_errors(spec, objective, learning["mode"])
    tools = set(BASIC_TOOLS) | {t["id"] for t in spec.get("tools", [])}
    actions = spec_actions(spec)
    for mission in learning["missions"]:
        mid = mission["id"]
        errors += [f"mission {mid} : objectif inconnu {o}" for o in mission["objective_ids"] if o not in objectives]
        errors += [f"mission {mid} : outil inconnu {t}" for t in mission["tool_ids"] if t not in tools]
        errors += [f"mission {mid} : source inconnue {d}" for d in mission["data_sources"] if d not in DATA_SOURCES]
        errors += [f"mission {mid} : action absente {a}" for a in mission["action_ids"] if a not in actions]
    if learning["mode"] == "guided" and not spec.get("scenario"):
        errors.append("mode guided : la partie doit porter un scénario (spec.scenario)")
    plan = spec.get("params", {}).get("event_plan") or []
    if learning.get("event_policy") == "planned_only" and spec.get("params", {}).get("events") == "aucun" and plan:
        errors.append("event_policy planned_only : events « aucun » et un plan d'aléas ne se combinent pas")
    return errors


def build(
    spec: dict[str, Any],
    objective_ids: list[str],
    mission_ids: list[str] | None = None,
    *,
    mode: str = "weekly",
    template: str | None = None,
    event_policy: str = "random",
) -> tuple[dict, list[str]]:
    """Bloc `learning` depuis le catalogue pour cette partie. Un objectif impossible est retiré et remplacé par un
    objectif compatible du catalogue (PED-01) ; les remplacements sont rendus comme avertissements."""
    cat, warnings, kept = catalog(), [], []
    actions = spec_actions(spec)
    for oid in objective_ids:
        errors = objective_errors(spec, _objective(spec, oid, cat["objectives"][oid]), mode)
        if errors:
            warnings.append(f"{cat['objectives'][oid]['title']} : non travaillable ici ({errors[0]})")
        else:
            kept.append(oid)
    for oid in cat["objectives"]:  # remplacements, dans l'ordre du catalogue
        if len(kept) >= max(2, min(4, len(objective_ids))):
            break
        if oid not in kept and not objective_errors(spec, _objective(spec, oid, cat["objectives"][oid]), mode):
            kept.append(oid)
            warnings.append(f"remplacé par : {cat['objectives'][oid]['title']}")
    objectives = [_objective(spec, oid, cat["objectives"][oid]) for oid in kept]
    wanted = mission_ids or [m for m, d in cat["missions"].items() if set(d["objective_ids"]) & set(kept)]
    missions = []
    for mid in wanted:
        data = cat["missions"][mid]
        if not set(data["objective_ids"]) <= set(kept):
            continue
        missions.append(
            {
                "id": mid,
                **{
                    k: data[k]
                    for k in (
                        "objective_ids",
                        "title",
                        "instruction",
                        "data_sources",
                        "tool_ids",
                        "constraints",
                        "completion",
                    )
                },
                "action_ids": [a for a in data["action_ids"] if a in actions],
                "step": data.get("step"),
            }
        )
    learning = {
        "version": 1,
        "mode": mode,
        "mission_template": template,
        "event_policy": event_policy,
        "objectives": objectives,
        "missions": missions,
    }
    return learning, warnings


def _objective(spec: dict[str, Any], oid: str, data: dict[str, Any]) -> dict[str, Any]:
    playable = [a for a in data["action_ids"] if a in spec_actions(spec)]
    roles = [r["id"] for r in spec.get("roles", []) if role_actions(spec, r["id"]) & set(playable)]
    return {
        "id": oid,
        "competency": data["competency"],
        "title": data["title"],
        "verb": data["verb"],
        "text": data["text"],
        "notion_ids": data["notion_ids"],
        "indicator": data["indicator"],
        "action_ids": data["action_ids"],
        "role_ids": roles,
        "evidence_kind": "diagnostic_decision",
        "evidence": data["evidence"],
        "question": data["question"],
    }


# --- crises compatibles (SCN-04, CRI) ---------------------------------------------------------------------------


def event_responses(spec: dict[str, Any], event_id: str) -> list[str]:
    """Actions jouables dans cette partie qui répondent à l'aléa (vide : crise sans réponse accessible)."""
    return [a for a in EVENT_SCOPE.get(event_id, ("", []))[1] if a in spec_actions(spec)]


def covered_events(spec: dict[str, Any]) -> list[dict[str, Any]]:
    """Aléas du pack qui ont un effet réel ET au moins une réponse jouable ici (catalogue des crises scénarisables)."""
    return [
        {
            "event_id": e["id"],
            "title": e["title"],
            "effects": e.get("effects", {}),
            "responses": event_responses(spec, e["id"]),
        }
        for e in spec.get("events", [])
        if e.get("effects") and event_responses(spec, e["id"])
    ]


def compatible_plan(spec: dict[str, Any], plan: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], list[str]]:
    """Garde les aléas planifiés qui ont une réponse jouable ; les autres sont listés « non couverts »."""
    covered = {e["event_id"] for e in covered_events(spec)}
    kept = [p for p in plan if p["event_id"] in covered]
    dropped = [
        f"crise {p['event_id']} (S{p['week']}) non couverte : aucune réponse jouable dans ce jeu"
        for p in plan
        if p["event_id"] not in covered
    ]
    return kept, dropped


# --- état partagé (DAT-02) --------------------------------------------------------------------------------------


def initial_state(spec: dict[str, Any]) -> dict[str, Any]:
    return {
        "attempt_id": uuid.uuid4().hex[:12],
        "attempt": 1,
        "revision": 1,
        "missions": [
            {"id": m["id"], "status": "a_decouvrir", "since_week": None} for m in spec["learning"]["missions"]
        ],
        "crises": [],
        "history": [],
        "replay_requested": None,
    }


def _bump(learning: dict[str, Any]) -> None:
    learning["revision"] = learning.get("revision", 0) + 1


def set_mission(learning: dict[str, Any], mission_id: str, status: str, week: int | None) -> bool:
    """Avance une mission (jamais de retour en arrière) ; vrai si l'état change."""
    for mission in learning["missions"]:
        if mission["id"] == mission_id and MISSION_STATUSES.index(status) > MISSION_STATUSES.index(mission["status"]):
            mission["status"], mission["since_week"] = status, week
            _bump(learning)
            return True
    return False


def on_action(spec: dict[str, Any], state: dict[str, Any], action_id: str) -> None:
    """Une décision réelle met « en travail » les missions qui la citent (pas de preuve automatique, PED-04)."""
    learning = state.get("learning")
    if not learning:
        return
    for mission in spec["learning"]["missions"]:
        if action_id in mission["action_ids"]:
            set_mission(learning, mission["id"], "en_travail", state.get("week"))


# --- crises (CRI-03 à CRI-07) -----------------------------------------------------------------------------------


def _occurrence(template_id: str, week: int, kind: str) -> str:
    return f"{template_id}@s{week}" if kind == "event" else f"{template_id}@s{week}e"


class StaleRevision(ValueError):
    """Révision optimiste périmée (409)."""


def _log(crisis: dict[str, Any], entry: dict[str, Any]) -> None:
    """Historique d'une crise ; chaque changement fait monter sa révision (contrôle optimiste des prises en charge)."""
    crisis["history"].append(entry)
    crisis["revision"] = crisis.get("revision", 1) + 1


def _find(learning: dict[str, Any], crisis_id: str) -> dict[str, Any] | None:
    return next((c for c in learning["crises"] if c["id"] == crisis_id), None)


def announce(spec: dict[str, Any], state: dict[str, Any], *, actor: str = "moteur") -> None:
    """L'aléa tiré pour la semaine en cours (state.event, appliqué à la prochaine avance) devient une crise annoncée ;
    un aléa remplacé avant application passe en `remplacee` (CRI-02). Idempotent : rappeler ne duplique rien."""
    learning = state.get("learning")
    if not learning or state.get("status") != "running":
        return
    week, event_id = state["week"], state.get("event")
    for crisis in learning["crises"]:
        if (
            crisis["kind"] == "event"
            and crisis["status"] == "annoncee"
            and crisis["effective_week"] == week
            and crisis["template_id"] != event_id
        ):
            crisis["status"], crisis["closed_reason"] = (
                "remplacee",
                f"remplacé par {event_id or 'aucun aléa'} ({actor})",
            )
            _log(crisis, {"week": week, "status": "remplacee", "by": actor})
            _bump(learning)
    if not event_id:
        return
    crisis_id = _occurrence(event_id, week, "event")
    current = _find(learning, crisis_id)
    if current is not None and current["status"] != "remplacee":
        return
    event = next((e for e in spec["events"] if e["id"] == event_id), None)
    if event is None:
        return
    department, actions = EVENT_SCOPE.get(event_id, ("pilotage", []))
    if current is not None:  # réannoncé après un remplacement : nouvelle instance distincte
        crisis_id = f"{crisis_id}r{sum(c['template_id'] == event_id for c in learning['crises'])}"
    learning["crises"].append(
        {
            "id": crisis_id,
            "template_id": event_id,
            "kind": "event",
            "title": event["title"],
            "description": event["description"],
            "status": "annoncee",
            "severity": "warning",
            "effective_week": week,
            "activated_week": None,
            "resolved_week": None,
            "department_ids": [department],
            "role_ids": _roles_for(spec, actions),
            "action_ids": [a for a in actions if a in spec_actions(spec)],
            "effects": event.get("effects", {}),
            "fact": None,
            "action_refs": [],
            "acks": [],
            "history": [{"week": week, "status": "annoncee", "by": actor}],
            "closed_reason": None,
            "revision": 1,
            "durable": "hausse" in event_id,  # cost_index : l'effet sur les coûts reste après la semaine
        }
    )
    _bump(learning)


def _roles_for(spec: dict[str, Any], actions: list[str]) -> list[str]:
    return [r["id"] for r in spec.get("roles", []) if role_actions(spec, r["id"]) & set(actions)]


def after_week(spec: dict[str, Any], before: dict[str, Any], state: dict[str, Any], pf: dict | None = None) -> None:
    """Après la simulation de la semaine `before["week"]` : l'aléa annoncé devient actif (effet appliqué) puis se clôt
    comme événement ponctuel ; les situations mesurées (EMERGENT) s'ouvrent ou se résolvent selon le dernier rapport.
    Une prise en charge n'est jamais une résolution : seule la condition mesurée clôt une crise émergente."""
    learning = state.get("learning")
    if not learning or not state.get("history"):
        return
    week = before["week"]
    last = state["history"][-1]
    for crisis in learning["crises"]:
        if (
            crisis["kind"] == "event"
            and crisis["effective_week"] == week
            and crisis["status"] in ("annoncee", "en_traitement")
        ):
            crisis["activated_week"] = week
            crisis["fact"] = f"Effet appliqué en semaine {week} : " + ", ".join(
                f"{k} {v}" for k, v in crisis["effects"].items()
            )
            _log(crisis, {"week": week, "status": "active", "by": "moteur"})
            crisis["status"], crisis["resolved_week"] = "resolue", week  # ponctuel : la semaine d'effet est passée
            _log(
                crisis,
                {
                    "week": week,
                    "status": "resolue",
                    "by": "moteur",
                    "note": "effet durable sur les coûts" if crisis["durable"] else None,
                },
            )
            _bump(learning)
    measured = _measured(state, last, pf)
    for template_id, (title, department, severity) in EMERGENT.items():
        open_one = next(
            (
                c
                for c in learning["crises"]
                if c["template_id"] == template_id and c["status"] in ("active", "en_traitement")
            ),
            None,
        )
        fact = measured.get(template_id)
        if fact and open_one is None:
            actions = EMERGENT_ACTIONS[template_id]
            learning["crises"].append(
                {
                    "id": _occurrence(template_id, week, "emergent"),
                    "template_id": template_id,
                    "kind": "emergent",
                    "title": title,
                    "description": fact,
                    "status": "active",
                    "severity": severity,
                    "effective_week": week,
                    "activated_week": week,
                    "resolved_week": None,
                    "department_ids": [department],
                    "role_ids": _roles_for(spec, actions),
                    "action_ids": [a for a in actions if a in spec_actions(spec)],
                    "effects": {},
                    "fact": fact,
                    "action_refs": [],
                    "acks": [],
                    "history": [{"week": week, "status": "active", "by": "moteur"}],
                    "closed_reason": None,
                    "revision": 1,
                    "durable": False,
                }
            )
            _bump(learning)
        elif fact and open_one is not None:
            open_one["fact"] = fact  # même occurrence : le fait mesuré est mis à jour, pas de doublon
        elif not fact and open_one is not None:
            open_one["status"], open_one["resolved_week"] = "resolue", week
            _log(open_one, {"week": week, "status": "resolue", "by": "moteur", "note": "condition mesurée terminée"})
            _bump(learning)


def _measured(state: dict[str, Any], last: dict[str, Any], pf: dict | None) -> dict[str, str]:
    """Faits de la dernière semaine calculée, tels que le moteur les a mesurés (aucune estimation ici)."""
    facts: dict[str, str] = {}
    if last.get("stockouts"):  # jours-ligne arrêtés faute de matière PENDANT la semaine (valeur hebdomadaire)
        facts["rupture"] = f"{last['stockouts']} jour(s)-ligne arrêté(s) faute de matière cette semaine."
    failures = sum(w.get("failures", 0) for w in (last.get("wear") or {}).values())
    if failures:
        facts["panne_goulot"] = f"{failures} panne(s) au goulot cette semaine."
    if (last.get("spares") or {}).get("missing"):
        facts["attente_piece"] = f"{last['spares']['missing']} réparation(s) en attente de pièce."
    if pf and pf.get("capacity_pallets") and pf.get("pallets", 0) >= pf["capacity_pallets"]:  # vue publique factory
        facts["saturation_pf"] = "Le magasin de produits finis est plein."
    if (last.get("cash") or 0) < 0:
        facts["tresorerie_negative"] = "La trésorerie est passée sous zéro."
    return facts


def ack(
    spec: dict[str, Any],
    state: dict[str, Any],
    crisis_id: str,
    *,
    user_id: str,
    name: str,
    role: str | None,
    decision_ref: str | None,
    note: str,
    key: str,
    expected_revision: int | None = None,
) -> tuple[dict, bool]:
    """Prise en charge d'une crise (CRI-04) : statut `en_traitement`, aucun effet physique. Idempotente par `key` ;
    `expected_revision` périmée (la crise a changé depuis sa lecture) : StaleRevision. Renvoie (nouvel état, créé ?)."""
    learning = state.get("learning")
    if not learning:
        raise ValueError("Cette partie n'a pas de suivi des crises")
    crisis = _find(learning, crisis_id)
    if crisis is None:
        raise LookupError("Crise introuvable")
    if any(a["key"] == key for a in crisis["acks"]):
        return state, False
    if crisis["status"] in ("resolue", "remplacee"):
        raise ValueError("Crise déjà close")
    if expected_revision is not None and expected_revision != crisis.get("revision", 1):
        raise StaleRevision(f"La crise a changé depuis votre lecture (révision {crisis.get('revision', 1)})")
    new = copy.deepcopy(state)
    crisis = _find(new["learning"], crisis_id)
    crisis["acks"].append(
        {
            "key": key,
            "user_id": user_id,
            "name": name,
            "role": role,
            "decision_ref": decision_ref,
            "note": note,
            "week": state.get("week"),
        }
    )
    if decision_ref:
        crisis["action_refs"].append(decision_ref)
    crisis["revision"] = crisis.get("revision", 1) + 1  # toute prise en charge change la crise
    if crisis["status"] in ("annoncee", "active"):
        crisis["status"] = "en_traitement"
        _log(crisis, {"week": state.get("week"), "status": "en_traitement", "by": name})
    _bump(new["learning"])
    return new, True


# --- grille d'appréciation (EVA-03) ----------------------------------------------------------------------------

DEFAULT_GRID = {
    "revision": 0,
    "axes": [
        {
            "id": "diagnostic",
            "label": "Diagnostic",
            "levels": ["Absent ou incohérent", "Partiellement étayé", "Faits pertinents et problème identifié"],
        },
        {
            "id": "analyse",
            "label": "Analyse",
            "levels": [
                "Aucun calcul exploitable",
                "Calcul incomplet ou limite ignorée",
                "Calcul cohérent et hypothèses explicites",
            ],
        },
        {
            "id": "decision",
            "label": "Décision",
            "levels": [
                "Sans lien avec le problème",
                "Réponse plausible peu justifiée",
                "Arbitrage compatible avec contraintes et rôle",
            ],
        },
        {
            "id": "reflexion",
            "label": "Réflexion",
            "levels": ["Aucune explication", "Conséquence décrite", "Conséquences et alternative discutées"],
        },
    ],
}


def grid(settings: dict[str, Any] | None) -> dict[str, Any]:
    """Grille en vigueur du lobby (réglée par le formateur), sinon la grille proposée par le cahier."""
    return (settings or {}).get("evaluation_grid") or DEFAULT_GRID


# --- vues --------------------------------------------------------------------------------------------------------


def public_view(spec: dict[str, Any], state: dict[str, Any]) -> dict[str, Any] | None:
    """Missions, progression et crises : rien de privé ici (preuves et appréciations sont en base, routes filtrées)."""
    learning = spec.get("learning")
    if not learning:
        return None
    progress = state.get("learning") or {}
    status = {m["id"]: m for m in progress.get("missions", [])}
    objectives = {o["id"]: o for o in learning["objectives"]}
    week = state.get("week")
    calendar = catalog()["scenarios"].get(learning.get("mission_template") or "", {}).get("calendar") or {}
    focus = (calendar.get(week) or {}) if isinstance(week, int) else {}
    return {
        "mode": learning["mode"],
        "template": learning.get("mission_template"),
        "event_policy": learning["event_policy"],
        "attempt_id": progress.get("attempt_id"),
        "attempt": progress.get("attempt", 1),
        "revision": progress.get("revision"),
        "week_label": focus.get("label"),
        "focus": focus.get("missions", []),
        "objectives": learning["objectives"],
        "missions": [
            m
            | {
                "status": status.get(m["id"], {}).get("status", "a_decouvrir"),
                "objectives": [objectives[o] for o in m["objective_ids"] if o in objectives],
                "sources": [
                    {"path": d, "label": DATA_SOURCES[d][1], "root": DATA_SOURCES[d][0]} for d in m["data_sources"]
                ],
                "tools": [{"id": t, "label": BASIC_TOOLS.get(t, t)} for t in m["tool_ids"]],
            }
            for m in learning["missions"]
        ],
        "crises": progress.get("crises", []),
        "crisis_catalog": covered_events(spec),
        "history": progress.get("history", []),
        "replay_requested": progress.get("replay_requested"),
    }


# --- parties depuis un scénario du catalogue (SCN-03, MOD-01) ----------------------------------------------------


def template_spec(template_id: str) -> tuple[dict[str, Any], list[str]]:
    """Spec validée d'un scénario du catalogue : `weekly` (paramètres du pack, politique d'aléas, missions) ou
    `guided` (usine de référence en observation + scénario à décisions). Renvoie (spec, avertissements PED-01)."""
    from gmix.game.generation import generate  # import tardif : generation importe le moteur
    from gmix.game.scenario import load_scenario
    from gmix.game.spec import GameParams, SimSpec

    tpl = catalog()["scenarios"][template_id]
    dropped: list[str] = []
    if tpl["mode"] == "guided":
        spec = generate(GameParams(pack="usine", theme="industrie", modules=["pilotage", "production", "maintenance"],
                                   weeks=4, seed=1, events="aucun"))  # fmt: skip  # usine en observation
        sc = load_scenario(template_id)
        spec["scenario"] = {"id": template_id}
        spec["meta"] |= {"title": sc["title"], "company": sc["company"]}
    else:
        params = dict(tpl["params"])
        probe = generate(GameParams(**params | {"event_plan": []}))
        params["event_plan"], dropped = compatible_plan(probe, params.get("event_plan") or [])
        spec = generate(GameParams(**params))
        spec["meta"]["title"] = tpl["title"]
    block, warnings = build(
        spec,
        tpl["objectives"],
        tpl["missions"],
        mode=tpl["mode"],
        template=template_id,
        event_policy=tpl.get("event_policy", "random"),
    )
    if tpl["mode"] == "guided":
        block["npc_dialogue"] = False  # pilote sans IA en partie (MOD-02)
    spec["learning"] = block
    if tpl.get("role_plans"):
        spec["role_plans"] = tpl["role_plans"]
    return SimSpec.model_validate(spec).model_dump(mode="json"), dropped + warnings


# --- jeux conçus par l'IA (L7, SCN-04/05, PED-01) ---------------------------------------------------------------


def from_design(spec: dict[str, Any]) -> tuple[dict[str, Any] | None, list[str]]:
    """Bloc `learning` d'un jeu conçu par l'IA, à partir de SES objectifs (`design.objectives`, source du texte :
    aucune copie divergente). Chaque objectif est rattaché à la compétence du catalogue dont une action est jouable
    dans ses modules ; sinon il est listé « non couvert », jamais annoncé jouable. Missions : celles du catalogue de
    la compétence retenue, réécrites sur l'id de l'objectif. None si aucun objectif n'est travaillable."""
    design = spec.get("design") or {}
    cat, warnings = catalog(), []
    questions = {q["objective_id"]: q["text"] for q in design.get("debrief", [])}
    objectives: list[dict[str, Any]] = []
    missions: list[dict[str, Any]] = []
    used: set[str] = set()
    for obj in design.get("objectives", []):
        modules = set(obj["module_ids"])
        actions = {a["id"] for m in spec.get("modules", []) if m["id"] in modules for a in m["actions"]}
        weekly = [(cid, c) for cid, c in cat["objectives"].items() if SCENARIO_ACTIONS.isdisjoint(c["action_ids"])]
        ranked = sorted(weekly, key=lambda item: (item[0] in used, item[1]["indicator"] != obj["indicator"]))
        match = next(((cid, c) for cid, c in ranked if set(c["action_ids"]) & actions), None)
        if match is None:
            warnings.append(
                f"objectif {obj['id']} non couvert : aucune action jouable dans {', '.join(sorted(modules))}"
            )
            continue
        cid, data = match
        used.add(cid)
        playable = [a for a in data["action_ids"] if a in actions]
        candidate = {
            "id": obj["id"],
            "competency": data["competency"],
            "title": data["title"],
            "verb": obj["verb"],
            "text": obj["text"],
            "notion_ids": obj["notion_ids"],
            "indicator": obj["indicator"],
            "action_ids": playable,
            "role_ids": _roles_for(spec, playable),
            "evidence_kind": "diagnostic_decision",
            "evidence": data["evidence"],
            "question": questions.get(obj["id"], data["question"]),
        }
        if errors := objective_errors(spec, candidate):
            warnings.append(f"objectif {obj['id']} non couvert : {errors[0]}")
            continue
        objectives.append(candidate)
        for mid, m in cat["missions"].items():
            if cid in m["objective_ids"] and SCENARIO_ACTIONS.isdisjoint(m["action_ids"]):
                acts = [a for a in m["action_ids"] if a in playable]
                if acts:
                    missions.append(
                        {
                            "id": f"{mid}_{obj['id']}"[:30],
                            "objective_ids": [obj["id"]],
                            "title": m["title"],
                            "instruction": m["instruction"],
                            "data_sources": m["data_sources"],
                            "tool_ids": m["tool_ids"],
                            "action_ids": acts,
                            "constraints": m["constraints"],
                            "completion": m["completion"],
                        }
                    )
    if not objectives:
        return None, warnings
    block = {
        "version": 1,
        "mode": "weekly",
        "mission_template": None,
        "event_policy": "random",
        "objectives": objectives,
        "missions": missions,
    }
    return block, warnings
