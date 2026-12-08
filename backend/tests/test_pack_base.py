"""Héritage de pack `base: usine` dans `spec.load_pack` (annexe 0013 §4 bis, point 7) : packs enfants temporaires."""

import copy
from typing import Any

import pytest
import yaml

from gmix.game.spec import load_pack
from gmix.settings import get_settings

from .test_spec_contract import PACK, usine_pack  # noqa: F401

FINANCE_FICHE = "bfr-tresorerie-nette-insee"  # fiche de knowledge/finance-entreprise


def child(base: dict[str, Any] | None = None, **own: Any) -> dict[str, Any]:
    """Écrit packs/enfant.yaml dans le dossier ai/ temporaire (fixture usine_pack) et le charge."""
    raw = {"version": 1, "id": "enfant", "domain": "finance-entreprise", "engine": "factory",
           "base": {"pack": "usine"} | (base or {})} | own  # fmt: skip
    (get_settings().gmix_ai_dir / "packs" / "enfant.yaml").write_text(yaml.safe_dump(raw, allow_unicode=True), "utf-8")
    load_pack.cache_clear()
    return load_pack("enfant")


def test_child_inherits_everything_and_leaves_the_base_untouched(usine_pack) -> None:  # noqa: F811
    before = copy.deepcopy(load_pack("usine"))
    pack = child()
    assert {k: v for k, v in pack.items() if k not in ("id", "domain", "base")} == {
        k: v for k, v in before.items() if k not in ("id", "domain")
    }
    pack["notions"]["goulot"]["title"] = "modifié"  # copie profonde : la base ne bouge pas
    assert load_pack("usine") == before


def test_replace_replaces_and_append_concatenates(usine_pack) -> None:  # noqa: F811
    pack = child(
        {"replace": ["modules", "limits", "tutorial"], "append": ["departments"]},
        modules={"finance": {"stations": [], "actions": [{"id": "commander_mp"}]}},
        limits={"weeks": [8, 12, 10]},
        tutorial=[],
        departments=[{"id": "compta", "stations": []}],
    )
    assert list(pack["modules"]) == ["finance"] and pack["limits"] == {"weeks": [8, 12, 10]}
    assert [d["id"] for d in pack["departments"]] == ["production", "compta"]  # base d'abord


def test_other_keys_are_deep_merged_and_lists_replace(usine_pack) -> None:  # noqa: F811
    pack = child(
        themes={"banque": {"label": "Banque"}},
        notions={"vna": {"title": "VAN", "text": "...", "source": FINANCE_FICHE}},
        extra_agents={"client": {"role": "x"}},
        panels=[*PACK["panels"], {"id": "p2", "type": "kpis", "title": "P", "placement": "bandeau", "source": "kpis"}],
    )
    assert set(pack["themes"]) == {"industrie", "banque"}
    assert {"goulot", "weibull", "vna"} <= set(pack["notions"])
    assert pack["extra_agents"]["client"] == {"role": "x"} and [p["id"] for p in pack["panels"]] == ["otif", "p2"]


def test_only_the_child_notions_are_cited_with_its_domain(usine_pack) -> None:  # noqa: F811
    base_citation = load_pack("usine")["notions"]["goulot"]["citation"]
    pack = child(notions={"vna": {"title": "VAN", "text": "...", "source": FINANCE_FICHE}})
    assert pack["notions"]["goulot"]["citation"] == base_citation  # non recalculée avec le domaine finance
    assert pack["notions"]["vna"]["citation"]  # lue dans knowledge/finance-entreprise
    assert "citation" not in pack["notions"]["weibull"]  # « à sourcer » reste tel quel


def test_the_merged_pack_is_checked(usine_pack) -> None:  # noqa: F811
    with pytest.raises(ValueError, match="pack enfant : limits.weeks"):
        child(limits={"weeks": [8, 12, 20]})


@pytest.mark.parametrize(
    ("base", "own", "words"),
    [
        ({"pack": "inconnu"}, {}, "pack enfant : base inconnue : inconnu"),
        ({}, {"engine": "weekly"}, "pack enfant : base usine : moteur différent"),
        ({"replace": ["modules"], "append": ["modules"]}, {}, "replace et append : modules"),
        ({"append": ["themes"]}, {"themes": {"b": {}}}, "append sur une non-liste : themes"),
        ({"append": ["departments"]}, {"departments": [{"id": "production", "stations": []}]},
         "département en double : production"),
    ],
)  # fmt: skip
def test_base_errors(usine_pack, base, own, words) -> None:  # noqa: F811
    with pytest.raises(ValueError, match=words):
        child(base, **own)


def test_base_cannot_have_a_base_itself(usine_pack) -> None:  # noqa: F811
    child()
    with pytest.raises(ValueError, match="pack petite : base enfant a elle-même une base"):
        raw = {"version": 1, "id": "petite", "engine": "factory", "base": {"pack": "enfant"}}
        (get_settings().gmix_ai_dir / "packs" / "petite.yaml").write_text(yaml.safe_dump(raw), "utf-8")
        load_pack("petite")


def test_real_usine_has_no_base_and_is_unchanged() -> None:
    load_pack.cache_clear()
    assert "base" not in load_pack("usine")
    assert PACK["id"] == "usine"
