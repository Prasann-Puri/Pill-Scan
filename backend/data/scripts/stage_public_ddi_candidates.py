"""Phase 2 DDI evidence staging script (unverified candidates only).

Stages:
1. Salt-variant aliases into core.ingredient_aliases with verification_status='needs_clinical_review'.
2. ONC_HP_DDI candidate pairs into core.production_interaction_pairs and
   core.production_interaction_evidence with is_verified=FALSE.
3. FDA CYP/Label candidate pairs remain in the validated JSON staging manifest
   until an FDA DDI consensus source is registered/approved by pillsafe_source_admin.

Never promotes any candidate to verified production status.
"""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

import psycopg2
import psycopg2.extensions


def stage_candidates(database_url: str, dataset_path: Path) -> dict[str, Any]:
    raw_bytes = dataset_path.read_bytes()
    dataset_sha256 = hashlib.sha256(raw_bytes).hexdigest()
    data = json.loads(raw_bytes.decode("utf-8"))

    conn = psycopg2.connect(database_url)
    conn.set_session(
        isolation_level=psycopg2.extensions.ISOLATION_LEVEL_REPEATABLE_READ,
        autocommit=False,
    )
    try:
        cur = conn.cursor()
        cur.execute("SET LOCAL ROLE pillsafe_etl_ingestor")

        # 1. Record collection run for ONC_HP_DDI candidate staging (source_id=7)
        cur.execute(
            "SELECT run_id FROM staging.collection_runs WHERE source_id = 7 AND run_tag = 'onc_hp_ddi_candidates_v1'"
        )
        existing_run = cur.fetchone()
        if existing_run is not None:
            run_id = int(existing_run[0])
        else:
            cur.execute(
                """
                INSERT INTO staging.collection_runs (
                    source_id, run_tag, source_version, completeness_status,
                    records_available, records_collected, manifest_sha256, config_json
                )
                VALUES (
                    7, 'onc_hp_ddi_candidates_v1', '2012.1', 'partial',
                    %s, %s, %s, %s::jsonb
                )
                RETURNING run_id
                """,
                (
                    len(data["candidates"]),
                    sum(1 for c in data["candidates"] if c["source_code"] == "ONC_HP_DDI"),
                    dataset_sha256,
                    json.dumps({"dataset_id": data["dataset_id"], "staged_unverified": True}),
                ),
            )
            run_id = int(cur.fetchone()[0])

        # Load verified ingredients
        cur.execute("SELECT ingredient_id, normalized_name FROM core.v_api_ingredients")
        ing_by_name = {r[1].lower(): int(r[0]) for r in cur.fetchall()}

        # 2. Stage salt_variant aliases as needs_clinical_review (under source_id=3 CDCI)
        aliases_staged = 0
        aliases_skipped_existing = 0
        for al in data["salt_variant_aliases"]:
            alias_norm = al["alias_normalized"].lower().strip()
            target_id = ing_by_name.get(al["target_ingredient_normalized"].lower().strip())
            if target_id is None:
                continue
            cur.execute(
                "SELECT alias_id FROM core.ingredient_aliases WHERE alias_normalized = %s AND is_active = TRUE",
                (alias_norm,),
            )
            if cur.fetchone() is not None:
                aliases_skipped_existing += 1
                continue
            cur.execute(
                """
                INSERT INTO core.ingredient_aliases (
                    alias_normalized, ingredient_id, source_id, alias_type,
                    verification_status, is_active
                )
                VALUES (%s, %s, 3, %s, 'needs_clinical_review', TRUE)
                """,
                (alias_norm, target_id, al["alias_type"]),
            )
            aliases_staged += 1

        # 3. Stage ONC_HP_DDI candidate pairs with is_verified=FALSE
        pairs_staged = 0
        pairs_existing = 0
        fda_deferred = 0
        for cand in data["candidates"]:
            if cand["source_code"] != "ONC_HP_DDI":
                fda_deferred += 1
                continue
            id_a = ing_by_name.get(cand["ingredient_a"].lower().strip())
            id_b = ing_by_name.get(cand["ingredient_b"].lower().strip())
            if id_a is None or id_b is None or id_a == id_b:
                continue
            lo, hi = (id_a, id_b) if id_a < id_b else (id_b, id_a)

            cur.execute(
                """
                SELECT interaction_id FROM core.production_interaction_pairs
                WHERE ingredient_a_id = %s AND ingredient_b_id = %s AND source_id = 7
                """,
                (lo, hi),
            )
            existing = cur.fetchone()
            if existing is not None:
                pairs_existing += 1
                continue

            cur.execute(
                """
                INSERT INTO core.production_interaction_pairs (
                    ingredient_a_id, ingredient_b_id, severity, description,
                    source_id, is_verified
                )
                VALUES (%s, %s, %s, %s, 7, FALSE)
                RETURNING interaction_id
                """,
                (lo, hi, cand["severity"], cand["description"]),
            )
            interaction_id = int(cur.fetchone()[0])

            cur.execute(
                """
                INSERT INTO core.production_interaction_evidence (
                    interaction_id, run_id, source_id, severity, description,
                    source_reference, is_verified
                )
                VALUES (%s, %s, 7, %s, %s, %s, FALSE)
                """,
                (interaction_id, run_id, cand["severity"], cand["description"], cand["source_reference"]),
            )
            pairs_staged += 1

        conn.commit()
        return {
            "dataset_sha256": dataset_sha256,
            "run_id": run_id,
            "aliases_staged_pending_review": aliases_staged,
            "aliases_skipped_existing": aliases_skipped_existing,
            "onc_pairs_staged_unverified": pairs_staged,
            "onc_pairs_already_present": pairs_existing,
            "fda_candidates_held_in_manifest": fda_deferred,
        }
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


if __name__ == "__main__":
    env = dict(
        line.split("=", 1)
        for line in Path("backend/.env").read_text().splitlines()
        if "=" in line and not line.strip().startswith("#")
    )
    res = stage_candidates(
        env["DATABASE_URL"],
        Path("backend/data/ddi_candidates/public_ddi_candidates_v1.json"),
    )
    print(json.dumps(res, indent=2))
