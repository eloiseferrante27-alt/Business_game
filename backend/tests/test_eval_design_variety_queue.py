"""File de la série V (ai/evals/design.variete.jsonl) : chargement et forme."""

import json
from pathlib import Path

QUEUE = Path(__file__).resolve().parents[2] / "ai" / "evals" / "design.variete.jsonl"


def test_variety_queue_shape() -> None:
    rows = [json.loads(line) for line in QUEUE.read_text("utf-8").splitlines() if line.strip()]
    ids = [r["id"] for r in rows]
    assert ids == [f"V{i:02d}" for i in range(1, 13)] + [f"F{i:02d}" for i in range(1, 5)]
    for r in rows:
        assert set(r) == {"id", "seed", "audience", "brief", "packs"}
        assert isinstance(r["seed"], int) and r["brief"] and set(r["packs"]) == {"usine", "finance_entreprise"}
