"""Série FC : `design.fact_check` avec le vrai modèle sur ai/evals/design.fact_check.jsonl (annexe 0013 §5 ter).

Usage (depuis backend) : python -m gmix.tools.eval_fact_check [--runs N]
Critère : au moins 8 textes qui affirment autre chose détectés sur 10, au plus 1 faux positif sur 10 fidèles."""

import argparse
import asyncio
import json

from gmix.game.design_pipeline import _obj
from gmix.llm.design_team import _clean
from gmix.llm.prompts import load_prompt
from gmix.llm.service import LLMService
from gmix.settings import get_settings


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=1)
    args = ap.parse_args()
    cases = [json.loads(x) for x in (get_settings().gmix_ai_dir / "evals" / "design.fact_check.jsonl")
             .read_text("utf-8").splitlines() if x]  # fmt: skip
    prompt, llm = load_prompt("design.fact_check"), LLMService.from_settings(with_cache=False)
    detected = false_pos = 0
    try:
        for _ in range(args.runs):
            for c in cases:
                msg = prompt.render(source=_clean(c["source"]), text=c["text"])
                r = await llm.structured("design.fact_check", msg, _obj({"fidele": {"type": "boolean"}}),
                                         seed=0)  # fmt: skip
                said = (r.data or {}).get("fidele") is False
                detected += said and c["affirme_autre_chose"]
                false_pos += said and not c["affirme_autre_chose"]
                print(c["id"], c["affirme_autre_chose"], said, flush=True)
    finally:
        await llm.aclose()
    n = args.runs * sum(c["affirme_autre_chose"] for c in cases)
    print(f"détectés {detected}/{n} ; faux positifs {false_pos}/{n} ; "
          f"{'PASSE' if detected >= 0.8 * n and false_pos <= 0.1 * n else 'ÉCHEC'}")  # fmt: skip


asyncio.run(main())
