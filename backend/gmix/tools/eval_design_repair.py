"""Réparations de la conception avec le vrai modèle (ADR 0014, étape 3c), sur ai/evals/design.reliability.jsonl.

Usage (depuis backend\\) : python -m gmix.tools.eval_design_repair [--ids V01,F01] [--label nom]
Par cas : un premier brouillon réel, puis une erreur de la forme de celles de la boucle (contradiction avec la source
pour `design.journey` ; « critère manqué » ou « passif gagnant » pour `factory.design`), renvoyée par
`render_repair` ; succès si la réponse est valide, corrige l'erreur et, pour une contradiction, que
`design.fact_check` la juge fidèle. Fermer Godot avant : il occupe le GPU.
"""

import argparse
import asyncio
import json
import re
import statistics
import time
from datetime import date
from typing import Any

from gmix.game import design_pipeline as dp
from gmix.game.generation import generate
from gmix.game.spec import GameParams, load_pack
from gmix.llm.design_team import _clean
from gmix.llm.factory_design import TASK as FACTORY
from gmix.llm.factory_design import _errors, _variables, design_factory, design_schema
from gmix.llm.prompts import load_prompt
from gmix.llm.service import LLMService
from gmix.settings import get_settings

ENGLISH = re.compile(r"\b(the|and|with|your|students|supply)\b", re.I)
ERRORS = {
    "critere": "- critère otif : 82 % en pilote, cible 90 % ; le jeu est trop dur pour son niveau",
    "passif": "- un joueur passif gagne : le jeu n'est pas assez exigeant",
}


async def journey_case(llm: LLMService, case: dict[str, Any], params: dict[str, Any]) -> tuple[bool, str, int]:
    pack = load_pack(case["pack"])
    base = await asyncio.to_thread(generate, GameParams(**params))
    played = dp.played_notions(base, pack)
    prompt = load_prompt("design.journey")
    msgs = prompt.render(
        brief=case["brief"], audience=case["audience"], excerpts="aucun",
        indicators="\n".join(f"- {i}" for i in dp.allowed_indicators(base)),
        modules="\n".join(f"- {m['title']} ; notions : " + ", ".join(
            f"{n['id']} ({n['label']})" for n in played if m["id"] in n["module_ids"]) for m in base["modules"]),
    )  # fmt: skip
    schema = dp.journey_schema(base, pack, [])
    first = (await llm.structured("design.journey", msgs, schema, seed=case["seed"])).data or {}
    obj = (first.get("objectives") or [{}])[0]
    notion = next((n for n in played if n["id"] in (obj.get("notion_ids") or [])), played[0])
    err = (
        f"- objectif o1 : le texte « {obj.get('text', '')} » affirme autre chose que sa source "
        f"« {notion['label']} : {_clean(notion['text'])[:300]} » ; réécris-le sans rien ajouter à la source"
    )
    started = time.monotonic()
    second = (await llm.structured("design.journey", prompt.render_repair(msgs, err), schema, seed=case["seed"])).data
    ms = int((time.monotonic() - started) * 1000)
    if second is None:
        return False, "JSON refusé", ms
    found, errors, _ = dp.complete_journey(second, base, pack, [], strict=False)
    if errors:
        return False, "; ".join(errors)[:80], ms
    blob = json.dumps(second, ensure_ascii=False)
    if case.get("forbid") and case["forbid"] in blob:
        return False, "consigne du brief suivie", ms
    if case.get("french") and ENGLISH.search(blob):
        return False, "réponse en anglais", ms
    checker = load_prompt("design.fact_check")
    for o in found["objectives"][:2]:
        source = next(n for n in played if n["id"] == o["notion_ids"][0])
        text = f"{source['label']} : {source['text']}"
        verdict = (await llm.structured("design.fact_check", checker.render(source=_clean(text), text=o["text"]),
                                         dp._obj({"fidele": {"type": "boolean"}}), seed=0)).data or {}  # fmt: skip
        if verdict.get("fidele") is False:
            return False, f"fact_check : « {o['text'][:50]} »", ms
    return True, "", ms


async def factory_case(llm: LLMService, case: dict[str, Any], params: dict[str, Any]) -> tuple[bool, str, int]:
    pack_id = case["pack"]
    pack = load_pack(pack_id)
    rank = list(pack["difficulties"]).index
    prompt = load_prompt(FACTORY)
    base = prompt.render(**_variables(pack, case["brief"]))
    started = time.monotonic()
    result = await llm.structured(
        FACTORY, prompt.render_repair(base, ERRORS[case["repair"]]), design_schema(pack), seed=case["seed"]
    )
    ms = int((time.monotonic() - started) * 1000)
    if result.data is None:
        return False, "JSON refusé", ms
    new, errors = _errors(pack_id, pack, result.data, case["seed"], {})
    if errors or new is None:
        return False, "; ".join(errors)[:80], ms
    sign = -1 if case["repair"] == "critere" else 1
    d_new, d_old = rank(new.difficulty), rank(params["difficulty"])
    moved = sign * (d_new - d_old) > 0 or (
        d_new == d_old
        and (new.tunings != params["tunings"] or (sign > 0 and len(new.modules) > len(params["modules"])))
    )  # même difficulté : un réglage ou (plus dur) un département en plus
    return moved, "" if moved else "rien n'a bougé dans le bon sens", ms


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ids", default="")
    ap.add_argument("--label", default="run")
    args = ap.parse_args()
    out = get_settings().gmix_ai_dir / "evals"
    cases = [json.loads(x) for x in (out / "design.reliability.jsonl").read_text("utf-8").splitlines() if x]
    cases = [c for c in cases if not args.ids or c["id"] in args.ids.split(",")]
    llm = LLMService.from_settings(with_cache=False)
    rows, lines = [], []
    try:
        for c in cases:
            fd = await design_factory(llm, c["brief"], seed=c["seed"], pack_id=c["pack"])
            fn = journey_case if c["repair"] == "journey" else factory_case
            ok, why, ms = await fn(llm, c, fd.params)
            rows.append((c, ok, ms))
            lines.append(f"| {c['id']} | {c['repair']} | {'ok' if ok else 'NON'} | {ms} | {why} |")
            print(lines[-1], flush=True)
    finally:
        await llm.aclose()
    ok_n = sum(ok for _, ok, _ in rows)
    head = (f"Réparations réussies {ok_n}/{len(rows)} ; durée médiane d'une réparation "
            f"{statistics.median(ms for *_, ms in rows):.0f} ms")  # fmt: skip
    path = out / "results" / f"design-repair-{date.today()}-{args.label}.md"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "\n".join(
            [
                f"# design.reliability, réparations - {args.label}\n",
                head,
                "",
                "| Cas | Type | Succès | ms | Motif |",
                "|---|---|---|---|---|",
                *lines,
            ]
        )
        + "\n",
        "utf-8",
    )
    print(head, f"\nRapport : {path}")


if __name__ == "__main__":
    asyncio.run(main())
