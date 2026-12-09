"""Crée le jeu READY sauver_livraisons pour admin2 (sinon admin).
Usage: .venv/bin/python create_sauver.py
"""
import asyncio, sys
sys.path.insert(0, ".")

from sqlalchemy import func, select
from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import User
from gmix.game.learning import catalog
from gmix.game.generation import autopilot_check
from gmix.game.learning import template_spec
from gmix.game.spec import load_pack
from gmix.db.models import BusinessGame, GameStatus


async def main():
    try:
        async with get_sessionmaker()() as session:
            # Chercher admin2 puis admin
            user = await session.scalar(
                select(User).where(func.lower(User.username) == "admin2")
            )
            if user is None:
                user = await session.scalar(
                    select(User).where(func.lower(User.username) == "admin")
                )
            if user is None:
                # lister les premiers comptes disponibles
                users = await session.scalars(select(User).limit(5))
                names = [u.username for u in users]
                print(f"Ni admin2 ni admin trouvés. Comptes disponibles: {names}", file=sys.stderr)
                return 1

            print(f"Propriétaire : {user.username} (id={user.id})")

            spec, warnings = template_spec("sauver_livraisons")
            sc = catalog()["scenarios"]["sauver_livraisons"]
            pack = load_pack(spec["params"]["pack"])

            game = BusinessGame(
                domain_slug=pack.get("domain", "supply-chain"),
                created_by=user.id,
                title=spec["meta"]["title"][:200],
                brief=sc["description"].strip(),
                status=GameStatus.READY,
                spec=spec,
                spec_version=1,
                params=spec["params"],
                review={
                    "autopilot": autopilot_check(spec),
                    "scenario": "sauver_livraisons",
                    "warnings": warnings,
                },
            )
            session.add(game)
            await session.commit()
            print(f"Jeu créé : {game.id}")
            for w in warnings:
                print(f"  avertissement: {w}")
            return 0
    finally:
        await get_engine().dispose()


sys.exit(asyncio.run(main()))
