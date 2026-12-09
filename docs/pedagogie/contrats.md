# Contrats de la couche pédagogique (cahier G-MIX v1.0)

Contrat stabilisé le 08/12/2026, lot L1. Il couvre le code suivant :

- règles : `backend/gmix/game/learning.py` ;
- modèles Pydantic : `backend/gmix/game/spec.py` (`Learning`, `LearningObjective`, `LearningMission`) ;
- routes : `backend/gmix/api/routes/learning.py` ;
- tables : migration `a7d3c1e5f902`.

`spec.learning` absent signifie partie historique : comportement inchangé (DAT-04). `SimSpec.version` reste 2.

## Correspondance avec les noms proposés par le cahier (DAT-01, DAT-02)

| Cahier | Réalisé | Écart |
|---|---|---|
| `learning.objectives[].objective_id` | `learning.objectives[].id` + texte complet (`title`, `verb`, `text`, `question`, `evidence`) | Les parties générées par paramètres n'ont pas de `design`. Le texte vient du catalogue `ai/learning/catalog.yaml`, rédigé et sans chiffre. Pour un jeu conçu par l'IA (L7), il viendra de `design.objectives` |
| `data_sources` libres | Liste fermée `learning.DATA_SOURCES` | Racine `state` (vue publique) ou `spec` (spec publique) |
| `tool_ids` | Registre `learning.BASIC_TOOLS` (`surexel`, `carte`, `recherche`, `documents`) + `spec.tools[].id` | — |
| `lobby.state.learning` | `{attempt_id, attempt, revision, missions[{id, status, since_week}], crises[], history[], replay_requested}` | — |
| `crises[].status` `announced` / `active` / … | `annoncee`, `active`, `en_traitement`, `resolue`, `remplacee` | Libellés français |
| Mission `in_progress` | `a_decouvrir`, `en_travail`, `preuve_deposee`, `evaluee` | Libellés français (PED-03) |

## Vue publique : `GET /lobbies/{id}` → `state.learning` (et `GET /lobbies/{id}/learning`)

```
{ mode: "weekly"|"guided", template, event_policy, attempt_id, attempt, revision,
  week_label, focus: [mission_id],          # calendrier du scénario (SCN-03)
  objectives: [{id, competency, title, verb, text, notion_ids, indicator, action_ids, role_ids, evidence, question}],
  missions: [{id, title, instruction, objective_ids, action_ids, data_sources, tool_ids, constraints, completion,
              status, objectives:[…], sources:[{path, label, root}], tools:[{id, label}]}],
  crises: [{id, template_id, kind:"event"|"emergent", title, description, status, severity:"info"|"warning"|"critical",
            effective_week, activated_week, resolved_week, department_ids, role_ids, action_ids, effects, fact,
            action_refs, acks:[{key, user_id, name, role, decision_ref, note, week}], history:[{week, status, by, note?}],
            closed_reason, durable}],
  history: [{attempt_id, attempt, by, choices, step, bilan}],   # tentatives guidées archivées
  replay_requested: null|"nom" }
```

`GET /learning` ajoute :

- pour tous : `my_evidence`, `my_role` et `is_manager` ;
- pour le formateur : `to_evaluate`.

Une appréciation n'y figure jamais (REC-12).

## Routes

| Route | Qui | Corps | Réponse | Erreurs |
|---|---|---|---|---|
| `POST /lobbies/{id}/actions` (existante) | membre du rôle | `{module, action, values}` ; guidé : `module: "scenario"` | `{state, summary}` | 409 règle, dont « revient au rôle X » |
| `POST /lobbies/{id}/evidence` | membre | `{objective_id, mission_id?, diagnostic≤500, justification≤1000, action_refs:[index du journal], sheet_extract?≤20×6, shared, parent_id?, expected_revision?, idempotency_key}` | 201, la preuve ; rejeu identique : `replayed: true` | 409 : clé réutilisée pour un autre contenu, révision périmée ou parent d'une tentative close ; 422 : référence invalide ou correction qui change d'objectif ou de mission ; 403 : non membre |
| `GET /lobbies/{id}/evidence?objective_id&mission_id&offset&limit` | tous (filtré) | — | `{items:[{…, evaluation?}]}` | — |
| `PUT /lobbies/{id}/evaluations/{evidence_id}` | formateur du lobby, admin | `{diagnostic,analyse,decision,reflexion: 0..2\|null, comment, published, expected_revision}` | appréciation | 403 ; 409 révision |
| `GET /lobbies/{id}/worksheets?attempt_id=`, `GET/PUT …/worksheets/{sheet_id}` | auteur seul (tentative close : lecture) | `{cells≤200×26, mission_id?, expected_revision, idempotency_key}` | `{sheet_id, mission_id, cells, revision, attempt_id, updated_at}` | 409 révision ; 422 taille, sans troncature |
| `POST /lobbies/{id}/crises/{crisis_id}/ack` | rôle de `role_ids`, formateur | `{note≤300, decision_ref?: {week, action, summary}, idempotency_key}` | `{created, state}` | 403 « réservée à … » ; 409 crise close |
| `POST /lobbies/{id}/attempts` | formateur | — | `{state}` | 403 ; 409 hors mode guidé |
| `POST /lobbies/{id}/attempts/request` | membre (guidé) | — | `{state}` | 409 |
| `GET /lobbies/{id}/debrief` (existante) | inchangée | — | + `objectives:[{objective, question, missions, decisions, evidence, notions, caution}]` | — |
| `GET /lobbies/{id}/debrief/export?fmt=json\|csv` | formateur | — | fichier | 403 |
| `GET /groups/{id}/dashboard` | formateur du groupe, admin | — | `{refreshed_at, refresh_s: 5, teams:[{lobby_id, name, status, mode, progress, game_status, participants, kpis\|null, crises_active, crises_critical, evidence, to_evaluate, missions}]}` | 403 |

**Mode guidé :**

- `/advance` et `/ready` répondent 409, de même qu'une action d'usine, `/event` et `npcs/talk` (dialogue IA désactivé) ;
- à la dernière validation : `state.status = finished` et lobby `closed` (`lobbies.sync_status`).

**Événements diffusés :** seulement `engine.public_state`, c'est-à-dire progression et statuts, sans contenu de preuve ni appréciation.

## Clés d'idempotence

Elles sont générées par le client :

- format : 8 à 64 caractères `[A-Za-z0-9_.:-]` ;
- une clé par intention de l'utilisateur ;
- un renvoi après une erreur réseau garde la même clé.

## Métadonnées des KPI (KPI-01)

`GET /lobbies/{id}` porte `kpi_meta` au premier niveau : `[{id, label, unit, period, direction, target, partial, formula}]`. Il ne fait pas partie de `state`, pour garder intacte l'empreinte du contrat T7.

- **Définitions** : il en existe une table par moteur (usine, atelier).
- **Avant la première semaine** : les KPI de l'usine valent `null`, jamais 0.
- **Dashboard** : chaque équipe porte en plus `kpis.stockouts_total`, la somme des jours-ligne de la partie, et `updated_at`.

## Ajouts du 09/12 (priorités 1 à 4)

| Route | Qui | Corps | Réponse | Erreurs |
|---|---|---|---|---|
| `GET /lobbies/{id}/factory` | formateur | — | `{week, weeks, status, day, current:{mp, pf, quarantine, spares, pending_orders, production_orders, customer_orders, settings}, last_week:{measured, report, services:[{id,label,inputs,outputs}], edges, lines:[ligne + bottleneck + machines], kpis}, kpi_meta}` | 403 joueur ; 404 sans usine |
| `GET /lobbies/{id}/evaluation-grid` | tous | — | `{revision, axes:[{id,label,levels:[…]}]}` (par défaut : 4 axes du cahier, `revision` 0) | — |
| `PUT /lobbies/{id}/evaluation-grid` | formateur | `{axes (1 à 8, 2 à 5 niveaux), expected_revision}` | grille | 403 ; 409 révision ; 422 identifiants en double |
| `PUT /lobbies/{id}/evaluations/{eid}` | formateur | + `scores:{axe: niveau\|null}` | + `scores`, `grid_revision` | 422 axe ou niveau hors grille |
| `GET /lobbies/{id}/drafts` | auteur seul (formateur compris : rien) | — | `[{draft_key, content, revision, attempt_id, updated_at}]` | — |
| `PUT /lobbies/{id}/drafts/{key}` | membre | `{objective_id, mission_id?, diagnostic, justification, action_refs, shared, expected_revision, idempotency_key}` | brouillon | 409 révision ou clé réutilisée pour un autre contenu |
| `DELETE /lobbies/{id}/drafts/{key}` | auteur | — | 204 | — |
| `POST /lobbies/{id}/evidence` | membre | + `draft_key?` (brouillon supprimé au dépôt) | — | — |
| `POST /lobbies/{id}/crises/{cid}/ack` | rôle habilité | + `expected_revision?` (= `crises[].revision` lue) | — | 409 si la crise a changé |
| `GET /groups/{id}/dashboard` | formateur | — | + `kpi_meta`, `comparison:{mode: direct\|ecarts_a_la_reference, ranking_allowed, reason}` ; par équipe : `conditions:{seed, difficulty, weeks, events, event_plan, event_policy, forced_events, pilot_actions, player_actions, signature}`, `reference:{otif, trs, cash, stockout_weeks}` (pilote sur la même spec), `gaps:{otif, trs}` (moyennes de partie moins la référence) | — |

**Visibilité :** les notes de prise en charge (`crises[].acks[].note`) sont lues par toute l'équipe, comme le veut la décision pédagogique du 09/12. Le client doit l'indiquer avant l'envoi. Les brouillons et les appréciations non publiées ne sont jamais dans l'état public ni dans les événements diffusés.

**Crises :** chaque crise porte `revision`, qui augmente à chaque changement (statut ou prise en charge).
