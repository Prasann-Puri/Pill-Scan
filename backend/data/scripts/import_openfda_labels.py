"""openFDA SPL JSON importer for PillSafe.

Extracts verified adverse reactions and administration/food guidance from
CC0 1.0 Public Domain openFDA drug label JSON files without inventing
clinical claims or unsupported separation intervals.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from app.core.catalog_repository import CatalogRepository

_OPENFDA_LICENSE = "CC0 1.0 Universal (Public Domain — openFDA SPL)"


@dataclass(slots=True)
class OpenFdaImportReport:
    dataset_id: str = "openfda_spl"
    adverse_effects_imported: int = 0
    timing_guidance_imported: int = 0
    skipped_count: int = 0
    rejected_records: list[dict[str, Any]] = field(default_factory=list)
    license_reference: str = _OPENFDA_LICENSE
    dataset_version: dict[str, Any] | None = None


def _first_text(value: Any) -> str:
    if isinstance(value, list) and value:
        return re.sub(r"\s+", " ", str(value[0])).strip()
    if isinstance(value, str):
        return re.sub(r"\s+", " ", value).strip()
    return ""


def _truncate_snippet(text: str, max_len: int = 320) -> str:
    clean = re.sub(r"\s+", " ", text).strip()
    if len(clean) <= max_len:
        return clean
    return clean[: max_len - 3].rstrip() + "..."


def _extract_food_instruction(dosage_text: str) -> str | None:
    lower = dosage_text.lower()
    if "empty stomach" in lower or "before meal" in lower or "before food" in lower:
        return "before_food"
    if "with food" in lower or "with meal" in lower or "after meal" in lower or "after food" in lower:
        return "after_food"
    return None


def import_openfda_labels_file(
    repo: CatalogRepository,
    json_path: Path,
    *,
    version: str = "openfda-spl",
    retrieval_date: str | None = None,
) -> OpenFdaImportReport:
    """Import adverse reactions and food/timing cues from an openFDA SPL JSON file."""
    if not json_path.exists():
        raise FileNotFoundError(f"openFDA SPL JSON file not found: {json_path}")

    payload = json.loads(json_path.read_text(encoding="utf-8"))
    if isinstance(payload, dict):
        records = payload.get("results", [])
    elif isinstance(payload, list):
        records = payload
    else:
        raise ValueError("Unsupported openFDA JSON root format.")

    report = OpenFdaImportReport()
    for idx, record in enumerate(records):
        if not isinstance(record, dict):
            report.skipped_count += 1
            continue
        openfda = record.get("openfda") or {}
        candidate_names: list[str] = []
        for key in ("substance_name", "generic_name"):
            vals = openfda.get(key) or []
            if isinstance(vals, list):
                candidate_names.extend(str(v).strip() for v in vals if str(v).strip())

        matched_salts: dict[int, dict[str, Any]] = {}
        for name in candidate_names:
            salt = repo.resolve_salt_by_name_or_alias(name)
            if salt is not None:
                matched_salts[int(salt["salt_id"])] = salt

        if not matched_salts:
            report.skipped_count += 1
            report.rejected_records.append(
                {"index": idx, "names": candidate_names, "reason": "unresolved_salt"}
            )
            continue

        adverse_text = _first_text(record.get("adverse_reactions"))
        dosage_text = _first_text(record.get("dosage_and_administration"))
        food_instruction = _extract_food_instruction(dosage_text) if dosage_text else None

        for salt_id in matched_salts:
            if adverse_text:
                repo.upsert_adverse_effect(
                    salt_id=salt_id,
                    reaction_text=_truncate_snippet(adverse_text),
                    source="openFDA SPL",
                    effect_scope="individual",
                    source_date=retrieval_date,
                    dataset_version=version,
                    attribution_note=_OPENFDA_LICENSE,
                )
                report.adverse_effects_imported += 1

            if food_instruction is not None:
                repo.upsert_timing_guidance(
                    salt_a_id=salt_id,
                    salt_b_id=None,
                    separation_minutes=None,
                    food_instruction=food_instruction,
                    explanation=_truncate_snippet(dosage_text, max_len=240),
                    resolves_interaction=False,
                    interaction_mechanism="unknown",
                    source="openFDA SPL",
                    source_date=retrieval_date,
                    dataset_version=version,
                )
                report.timing_guidance_imported += 1

    total_imported = report.adverse_effects_imported + report.timing_guidance_imported
    report.dataset_version = repo.upsert_dataset_version(
        dataset_id="openfda_spl",
        version=version,
        source="openFDA SPL",
        license_reference=_OPENFDA_LICENSE,
        retrieval_date=retrieval_date,
        record_count=total_imported,
        metadata={
            "file": json_path.name,
            "adverse_effects_imported": report.adverse_effects_imported,
            "timing_guidance_imported": report.timing_guidance_imported,
            "skipped_count": report.skipped_count,
        },
    )
    return report
