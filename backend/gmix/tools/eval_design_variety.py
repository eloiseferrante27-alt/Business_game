"""Série V (T9.5) : variété et durée de `run_design` avec le vrai modèle (ai/evals/design.variete.jsonl).

Usage (depuis backend\\) : python -m gmix.tools.eval_design_variety [--only V01,V02] [--label v1]
Les cas joués s'ajoutent à ai/evals/results/design-variete-<date>/<label>.json (un cas rejoué remplace l'ancien) ;
le rapport <label>.md est refait sur l'ensemble. Critères (annexe 0013 §5 ter) : 8 empreintes distinctes sur les 12
cas V, finance 4 sur 4, usine 12 sur 12, durée médiane < 180 s et max < 600 s, spec avec placement sans écart.
Fermer Godot avant (GPU)."""

import argparse
import asyncio
import json
import statistics
from datetime import date

from gmix.game.design_pipeline import structure_fingerprint
from gmix.game.layout import check_placement
from gmix.game.spec import load_pack
from gmix.llm.design_team import DesignInput, run_design
from gmix.llm.service import LLMService
from gmix.settings import get_settings


async def _noop(*_a: object) -> None:
    return None


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--label", default="v1")
    args = ap.parse_args()
    settings = get_settings()
    jeu = settings.gmix_ai_dir / "evals" / "design.variete.jsonl"
    cases = [json.loads(x) for x in jeu.read_text("utf-8").splitlines() if x]
    only = {s for s in args.only.split(",") if s}
    out = settings.gmix_ai_dir / "evals" / "results" / f"design-variete-{date.today()}"
    out.mkdir(parents=True, exist_ok=True)
    store = out / f"{args.label}.json"
    rows: dict[str, dict] = {r["id"]: r for r in json.loads(store.read_text("utf-8"))} if store.exists() else {}
    llm = LLMService.from_settings(with_cache=False)
    try:
        for c in cases:
            if only and c["id"] not in only:
                continue
            inp = DesignInput(brief=c["brief"], audience=c["audience"], keep={}, pack="usine", packs=c["packs"],
                              excerpts=[], seed=c["seed"])  # fmt: skip
            res = await run_design(llm, inp, progress=_noop)
            w = res.spec["params"].get("world_plan") or []
            rows[c["id"]] = {
                "id": c["id"], "pack": res.pack, "fp": structure_fingerprint(res.spec), "s": res.duration_ms / 1000,
                "sections": res.sections, "stages_ms": res.stages_ms, "attempts": res.attempts, "model": res.model,
                "placement": check_placement(res.spec, load_pack(res.pack)), "reasons": res.reasons,
                "buildings": [[b["archetype"], b["department_ids"]] for b in w],
                "counts": [len(res.spec[k]) for k in ("products", "lines", "suppliers")],
                "clients": len((res.spec.get("factory") or {}).get("clients", [])),
                "title": res.spec["meta"]["title"], "unmet": res.unmet,
            }  # fmt: skip
            store.write_text(json.dumps(list(rows.values()), ensure_ascii=False, indent=1), encoding="utf-8")
            print(c["id"], rows[c["id"]]["pack"], rows[c["id"]]["fp"], f"{rows[c['id']]['s']:.0f}s", flush=True)
    finally:
        await llm.aclose()
    v = [r for r in rows.values() if r["id"].startswith("V")]
    f = [r for r in rows.values() if r["id"].startswith("F")]
    d = sorted(r["s"] for r in rows.values())
    repli = {}
    for r in rows.values():
        for k, m in r["sections"].items():
            repli[k] = repli.get(k, 0) + (m == "repli")
    lines = [
        f"# Série V - {args.label} - {date.today()}\n",
        f"- Structures distinctes : {len({r['fp'] for r in v})}/{len(v)} (cible 8 sur 12)",
        f"- Finance choisie : {sum(r['pack'] == 'finance_entreprise' for r in f)}/{len(f)} ; usine choisie sur V : "
        f"{sum(r['pack'] == 'usine' for r in v)}/{len(v)}",
        f"- Durée : médiane {statistics.median(d):.0f} s, max {d[-1]:.0f} s ({len(d)} cas)",
        f"- Écarts de placement : {sum(bool(r['placement']) for r in rows.values())} ; replis par étape : {repli}\n",
        "| Cas | Pack | Empreinte | s | prod/lignes/fourn/clients | Bâtiments | Replis |",
        "|---|---|---|---|---|---|---|",
    ]
    for r in rows.values():
        b = " + ".join(f"{a}({len(ds)})" for a, ds in r["buildings"]) or "ref"
        lines.append(f"| {r['id']} | {r['pack']} | {r['fp']} | {r['s']:.0f} | {r['counts']}/{r['clients']} | {b} | "
                     f"{','.join(k for k, m in r['sections'].items() if m == 'repli') or '-'} |")  # fmt: skip
    (out / f"{args.label}.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))


if __name__ == "__main__":
    asyncio.run(main())
