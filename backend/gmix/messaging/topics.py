"""Catalogue des topics Kafka : source unique de vérité (créés par `python -m gmix.bootstrap`).

Convention : gmix.<contexte>.<commands|events|…>. Clé de partition = lobby_id (ou correlation_id)
pour garantir l'ordre des messages d'une même partie / d'une même génération.
Le temps réel 3D (positions des joueurs) ne passe PAS par Kafka : voir docs/architecture.md.
"""

from dataclasses import dataclass

HOUR_MS = 3_600_000
DAY_MS = 24 * HOUR_MS


@dataclass(frozen=True, slots=True)
class Topic:
    name: str
    partitions: int
    retention_ms: int
    doc: str


SYSTEM_PING = Topic("gmix.system.ping", 1, HOUR_MS, "Diagnostic : requête de test du pipeline (API -> worker)")
SYSTEM_PONG = Topic("gmix.system.pong", 1, HOUR_MS, "Diagnostic : réponse du worker (worker -> API -> WebSocket)")
# Événement `lobby.members` (join, PUT /role, start ; annexe 0013 §3 ter) : payload {members, seats} avec
# members = [{user_id, display_name, game_role}] et seats = {players, roles, owners} : players = membres hors
# formateur (suivi jusqu'au lancement, puis figé), roles = plan de rôles [id], owners = {action_id: role_id}.
GAME_EVENTS = Topic(
    "gmix.game.events", 3, 30 * DAY_MS, "Actions des joueurs et semaines simulées (état public diffusé au lobby)"
)
NPC_TRANSCRIPTS = Topic(
    "gmix.npc.transcripts", 3, 30 * DAY_MS, "Dialogues PNJ terminés (évaluation pédagogique, analytics)"
)
RAG_COMMANDS = Topic("gmix.rag.commands", 1, 7 * DAY_MS, "Ingestion / réindexation de documents de connaissance")
RAG_EVENTS = Topic("gmix.rag.events", 1, 7 * DAY_MS, "Résultats d'ingestion RAG")
GENERATION_COMMANDS = Topic(
    "gmix.generation.commands",
    1,
    7 * DAY_MS,
    "Conception d'un business game par l'IA : demandes (API -> worker generation)",
)
# Événements de conception (ADR 0014 d.5, détail dans docs/kafka.md) : generation.progress {draft, round,
# elapsed_s, budget_s}, generation.completed {level, verification (spec.Verification)}, generation.cancelled
# {job_id, game_id, by} ; generation.failed seulement si R4 échoue, sur exception imprévue ou après 2 reprises.
GENERATION_EVENTS = Topic(
    "gmix.generation.events",
    1,
    7 * DAY_MS,
    "Progression et résultat des conceptions (émis par le worker, relayé au WebSocket du demandeur)",
)
AUDIT = Topic("gmix.audit", 1, 90 * DAY_MS, "Journal d'audit des actions formateur / admin")
DLQ = Topic("gmix.dlq", 1, 30 * DAY_MS, "Messages en échec (dead letter queue) avec l'erreur")

ALL_TOPICS: tuple[Topic, ...] = (
    SYSTEM_PING,
    SYSTEM_PONG,
    GAME_EVENTS,
    NPC_TRANSCRIPTS,
    RAG_COMMANDS,
    RAG_EVENTS,
    GENERATION_COMMANDS,
    GENERATION_EVENTS,
    AUDIT,
    DLQ,
)
