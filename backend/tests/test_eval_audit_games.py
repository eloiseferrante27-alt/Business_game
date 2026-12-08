"""Outil d'audit des jeux IA (gmix.tools.eval_audit_games) avec un modèle simulé : fichiers, contrôles, régénération."""

import json
from pathlib import Path

from gmix.llm.catalog import load_catalog
from gmix.llm.service import LLMService
from gmix.tools.eval_audit_games import NOT_FOUND, load_entries, run_game, summary, trace_numbers

from .test_factory_design import GOOD, ScriptedOllama


async def test_two_games_are_written_with_checks(tmp_path: Path) -> None:
    entries = {e["id"]: e for e in load_entries()}
    assert len(entries) == 10
    llm = LLMService(
        load_catalog(), ScriptedOllama([GOOD, GOOD | {"event_plan": [{"week": 7, "event_id": "vague_de_chaleur"}]}])
    )  # type: ignore[arg-type]
    done = {}
    done["J02"] = await run_game(llm, entries["J02"], done, tmp_path / "J02")
    done["J08"] = await run_game(llm, entries["J08"], done, tmp_path / "J08")
    for game in ("J02", "J08"):
        names = {f.name for f in (tmp_path / game).iterdir()}
        assert {
            "entree.json",
            "design.json",
            "spec.json",
            "textes.md",
            "briefings-alea.json",
            "controles.json",
        } <= names
    ctl = json.loads((tmp_path / "J02" / "controles.json").read_text("utf-8"))
    assert {"C1", "C2", "C3", "C5", "C7", "C8", "C9", "echecs"} <= ctl.keys() and ctl["C8"]["ok"]
    assert "keep_envoye" in json.loads((tmp_path / "J08" / "entree.json").read_text("utf-8"))
    assert "J08" in summary(list(done.values()))


def test_trace_numbers_skips_notes_and_finds_week_report() -> None:
    sources = {
        "spec": {"placement_rules": [{"note": 4}], "limits": {"weeks": [30, 40]}},
        "rapport": [None, {"packed": {"cases": 124}}],
    }
    lines = ["Durée : 30 semaines.", "Semaine passée : 124 cartons.", "Coût 137 900 €, TRS 13,7 %.", "Écart de 4,25 %."]
    found, missing, _ = trace_numbers(lines, sources, {"text": "Cible 137 900 €."})
    by = {r["nombre"]: r for r in found}
    assert by["30"]["chemin"] == "spec.limits.weeks[0]" and by["30"]["candidats"] == ["spec.limits.weeks[0]"]
    assert by["124"]["chemin"] == "rapport[1].packed.cases"
    assert by["137900"]["texte_libre"] and {r["nombre"] for r in missing} == {"13.7", "4.25"}
    assert all(r["chemin"] == NOT_FOUND for r in missing)


def test_trace_numbers_reads_french_decimal_in_debrief_and_wear() -> None:
    sources = {"debrief": {"preventive": {"avoided_cost": 3107.5}}, "vue_alea": {"usure": [{"expected": 2.6}]}}
    found, missing, _ = trace_numbers(["2,6 attendue(s)", "évités : environ 3 108 €"], sources)
    assert not missing and {r["nombre"]: r["chemin"] for r in found} == {
        "2.6": "vue_alea.usure[0].expected",
        "3108": "debrief.preventive.avoided_cost",
    }


def test_trace_numbers_d3_9_sum_of_a_series_and_negative_sign() -> None:
    lines = ["Les 3 lignes ont été arrêtées 143 minutes au total.", "Trésorerie : -37 500 €."]
    stops = {"lines": {"A": {"stockout_min": 100.0}, "B": {"stockout_min": 42.86}, "C": {"stockout_min": 0}}}
    found, missing, _ = trace_numbers(lines, {"rapport": [stops], "etat": {"cash": -37500}})
    by = {r["nombre"]: r["chemin"] for r in found}
    assert not missing and by["143"] == "somme(rapport[0].lines.*.stockout_min)" and by["37500"] == "etat.cash"


def test_trace_numbers_d8_no_coincidence() -> None:
    sources = {
        "spec": {"world": {"objects": [{"cell": [18, 7]}]}, "version": 30, "meta": {"players": 50}, "rate": 0.3},
        "etat": {"timeline": {"frames": [{"x": 77}]}},
        "preventive_balance": {"cost": 1800},
    }
    lines = ["Préventif : 1 800 €.", "Taux 30 %.", "Version 30.", "50 joueurs.", "77 colis.", "Au jour 18 et 7."]
    found, missing, small = trace_numbers(lines, sources)
    by = {r["nombre"]: r["chemin"] for r in found}
    assert by == {"1800": "preventive_balance.cost", "30": "spec.rate"}
    assert {r["nombre"] for r in missing} == {"50", "77"}
    assert {r["nombre"] for r in small} == {"18", "7"}


def test_trace_numbers_d3_12_sum_of_different_series_same_week() -> None:
    sources = {"vue": {"factory": {"by_product": [{"quantity": 125}], "lines": [{"wip": 48}, {"wip": 50}]}}}
    found, missing, _ = trace_numbers(["Stock fini et en-cours à 223.", "Écart de 224."], sources)
    assert [r["nombre"] for r in found] == ["223"] and found[0]["chemin"].startswith("somme(vue.factory")
    assert [r["nombre"] for r in missing] == ["224"]
