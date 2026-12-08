"""Comptes jetables de l'outil demo_run (formateur et quatre joueurs, noms lisibles à l'écran).

python demo_accounts.py   (depuis backend, PYTHONPATH=backend) : crée les comptes, sortie : une ligne JSON
{"ids": [...], "env": {variable: jeton}}. Le préfixe `flowtest_` fait accepter ces comptes par
`python -m gmix.tools.ui_accounts cleanup <id>...` (qui supprime aussi leurs jeux et lobbies).
"""

import asyncio
import json
import secrets

from gmix.api.auth import create_access_token
from gmix.db.models import UserRole
from gmix.tools.create_user import create_user

ACCOUNTS = [
    ("GMIX_DEMO_TRAINER_TOKEN", "formateur", UserRole.TRAINER, "Marc Formateur"),
    ("GMIX_DEMO_PLAYER1_TOKEN", "joueur1", UserRole.PLAYER, "Camille Achats"),
    ("GMIX_DEMO_PLAYER2_TOKEN", "joueur2", UserRole.PLAYER, "Théo Ordonnancement"),
    ("GMIX_DEMO_PLAYER3_TOKEN", "joueur3", UserRole.PLAYER, "Sacha Ligne"),
    ("GMIX_DEMO_PLAYER4_TOKEN", "joueur4", UserRole.PLAYER, "Yanis Maintenance"),
]


async def create() -> dict:
    tag = secrets.token_hex(3)
    ids, env = [], {}
    for variable, suffix, role, name in ACCOUNTS:
        username, password = f"flowtest_demo{suffix}_{tag}", secrets.token_urlsafe(18)
        user = await create_user(username, password, role, name)
        ids.append(str(user.id))
        env[variable] = create_access_token(user)
        if role == UserRole.TRAINER:  # saisis à l'écran de connexion par la séquence « Tour de l'application »
            env["GMIX_DEMO_TRAINER_USER"], env["GMIX_DEMO_TRAINER_PASSWORD"] = username, password
    return {"ids": ids, "env": env}


if __name__ == "__main__":
    print(json.dumps(asyncio.run(create())))
