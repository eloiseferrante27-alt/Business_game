"""Le .env se lit à un chemin absolu (racine du dépôt), pas depuis le dossier courant."""

from gmix import settings


def test_env_file_is_absolute_and_independent_of_cwd(tmp_path, monkeypatch):
    env_file = settings.Settings.model_config["env_file"]
    assert env_file.is_absolute() and env_file == settings.REPO_ROOT / ".env"

    # Un .env factice dans le dossier courant ne doit pas être lu ; celui visé est remplacé par un temporaire.
    (tmp_path / ".env").write_text("POSTGRES_DB=mauvaise_base\n", encoding="utf-8")
    fake_root = tmp_path / "repo"
    fake_root.mkdir()
    (fake_root / ".env").write_text("POSTGRES_DB=base_du_depot\n", encoding="utf-8")
    monkeypatch.delenv("POSTGRES_DB", raising=False)
    monkeypatch.chdir(tmp_path)
    monkeypatch.setitem(settings.Settings.model_config, "env_file", fake_root / ".env")
    assert settings.Settings().postgres_db == "base_du_depot"
    monkeypatch.setenv("POSTGRES_DB", "depuis_environnement")
    assert settings.Settings().postgres_db == "depuis_environnement"
