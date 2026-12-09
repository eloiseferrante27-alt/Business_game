"""Actualise exclusivement le jeu READY créé pendant ce chantier, sans modifier les séances."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'backend'))
import asyncio
from uuid import UUID
from sqlalchemy import select
from gmix.db import get_engine, get_sessionmaker
from gmix.db.models import BusinessGame, GameStatus, User
from gmix.game.learning import template_spec
from gmix.game.spec import SimSpec, load_pack
from gmix.game.layout import check_placement
from gmix.game.generation import autopilot_check

GAME = UUID('fe15f9bc-dd89-4123-a028-9c7186f079d6')

async def main():
    try:
        spec, warnings = template_spec('sauver_livraisons')
        SimSpec.model_validate(spec)
        assert not warnings and not check_placement(spec, load_pack('usine'))
        review = autopilot_check(spec)
        async with get_sessionmaker()() as session:
            game = await session.scalar(select(BusinessGame).where(BusinessGame.id == GAME).with_for_update())
            assert game is not None and game.status == GameStatus.READY, 'Jeu absent ou déjà modifié : arrêt sans écriture'
            assert (game.review or {}).get('scenario') == 'sauver_livraisons'
            owner = await session.get(User, game.created_by)
            assert owner.username == 'admin2'
            game.spec = spec
            game.params = spec['params']
            game.spec_version += 1
            game.review = dict(game.review or {}) | {'autopilot': review, 'warnings': warnings}
            await session.commit()
            print(f'Jeu actualisé : {game.id} · {game.title} · propriétaire {owner.username} · version {game.spec_version}')
            print(f"Monde : {len(spec['world']['objects'])} objets · {len({o['asset'] for o in spec['world']['objects']})} types d'assets")
    finally:
        await get_engine().dispose()

if __name__ == '__main__':
    asyncio.run(main())
