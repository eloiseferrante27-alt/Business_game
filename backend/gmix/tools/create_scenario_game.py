"""Crée un business game prêt (`ready`) depuis un scénario du catalogue pédagogique (ai/learning/catalog.yaml) :
`modulia` (mode guidé, MOD-01) par défaut, ou `tenir_service` (simulation hebdomadaire pilote, SCN-03).

python -m gmix.tools.create_scenario_game --username <formateur>                     (MODULIA, guidé)
python -m gmix.tools.create_scenario_game --username <formateur> --scenario tenir_service

Le formateur le retrouve dans « Mes jeux » et crée un lobby (ou un groupe d'équipes) comme pour tout jeu publié.
"""

import argparse
import asyncio
import sys

from sqlalchemy import func, select

from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import BusinessGame, GameStatus, User
from gmix.game.generation import autopilot_check
from gmix.game.learning import catalog, template_spec
from gmix.game.spec import load_pack


def scenario_spec(scenario_id: str) -> dict:
    """Spec validée du scénario (compatibilité : nom historique de la fonction)."""
    return template_spec(scenario_id)[0]


async def _run(username: str, scenario_id: str) -> tuple[str, list[str]]:
    try:
        spec, warnings = template_spec(scenario_id)
        guided = spec["learning"]["mode"] == "guided"
        async with get_sessionmaker()() as session:
            user = await session.scalar(select(User).where(func.lower(User.username) == username.lower()))
            if user is None:
                raise ValueError(f"Compte introuvable : {username}")
            game = BusinessGame(
                domain_slug=load_pack(spec["params"]["pack"]).get("domain", "supply-chain"), created_by=user.id,
                title=spec["meta"]["title"][:200], brief=catalog()["scenarios"][scenario_id]["description"].strip(),
                status=GameStatus.READY, spec=spec, spec_version=1, params=spec["params"],
                review={"autopilot": None if guided else autopilot_check(spec), "scenario": scenario_id,
                        "warnings": warnings},
            )  # fmt: skip
            session.add(game)
            await session.commit()
            return str(game.id), warnings
    finally:
        await get_engine().dispose()


def main() -> int:
    parser = argparse.ArgumentParser(description="Crée un jeu prêt depuis un scénario du catalogue pédagogique.")
    parser.add_argument("--username", required=True, help="formateur ou admin propriétaire du jeu")
    parser.add_argument("--scenario", default="modulia", choices=sorted(catalog()["scenarios"]))
    args = parser.parse_args()
    try:
        game_id, warnings = asyncio.run(_run(args.username, args.scenario))
    except ValueError as exc:
        print(exc, file=sys.stderr)
        return 1
    for warning in warnings:
        print("avertissement :", warning)
    print(f"Jeu prêt : {game_id} (« Mes jeux » de {args.username})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
