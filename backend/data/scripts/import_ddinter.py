"""DDInter 2.0 CSV importer for PillSafe.

Parses DDInter CSV files (DDInterID_A, Drug_A, DDInterID_B, Drug_B, Level),
resolves active ingredients ONLY via exact normalized name or verified salt
aliases (never fuzzy matching), and records CC BY-NC-SA 4.0 provenance.
"""

from __future__ import annotations

import csv
import json
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from app.core.catalog_repository import CatalogRepository

_REQUIRED_HEADERS = {"DDInterID_A", "Drug_A", "DDInterID_B", "Drug_B", "Level"}

_SEVERITY_MAP = {
    "major": "major",
    "moderate": "moderate",
    "minor": "minor",
}

_DDINTER_LICENSE = "CC BY-NC-SA 4.0 (DDInter 2.0 — academic/non-commercial use only)"


@dataclass(slots=True)
class DdinterImportReport:
    dataset_id: str = "ddinter"
    imported_count: int = 0
    skipped_count: int = 0
    rejected_rows: list[dict[str, Any]] = field(default_factory=list)
    license_reference: str = _DDINTER_LICENSE
    is_complete: bool = False
    dataset_version: dict[str, Any] | None = None


def import_ddinter_directory(
    repo: CatalogRepository,
    ddinter_dir: Path,
    *,
    version: str = "2.0",
    retrieval_date: str | None = None,
    expected_files: Sequence[str] | None = None,
    authoritative_complete: bool = False,
) -> DdinterImportReport:
    """Import DDInter CSV files under [ddinter_dir] into [repo] with fail-closed completeness."""
    if not ddinter_dir.exists() or not ddinter_dir.is_dir():
        raise FileNotFoundError(f"DDInter directory not found: {ddinter_dir}")

    # Optional manifest.json in ddinter_dir if expected_files was not passed explicitly.
    manifest_path = ddinter_dir / "manifest.json"
    if expected_files is None and manifest_path.exists():
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        raw_expected = manifest.get("expected_files")
        if isinstance(raw_expected, list) and all(isinstance(f, str) for f in raw_expected):
            expected_files = raw_expected
        if isinstance(manifest.get("authoritative_complete"), bool):
            authoritative_complete = authoritative_complete or bool(manifest["authoritative_complete"])

    csv_files = sorted(ddinter_dir.glob("*.csv"))
    if not csv_files:
        raise ValueError(f"No DDInter CSV files found in {ddinter_dir}")

    if expected_files is not None:
        expected_list = [f.strip() for f in expected_files if f.strip()]
        if not expected_list:
            raise ValueError("expected_files must not be empty when provided.")
        actual_names = {p.name for p in csv_files}
        missing = [name for name in expected_list if name not in actual_names]
        if missing:
            raise ValueError(f"Missing required DDInter CSV file(s): {', '.join(missing)}")
        csv_files = [ddinter_dir / name for name in expected_list]

    is_complete = bool(expected_files is not None and authoritative_complete)

    # Guard: never overwrite an existing validated complete dataset with an incomplete import.
    existing_dv = repo.get_dataset_version("ddinter")
    if (
        existing_dv is not None
        and (existing_dv.get("metadata") or {}).get("complete") is True
        and not is_complete
    ):
        raise ValueError(
            "Refusing to overwrite a previously validated complete DDI dataset with an unverified or partial import."
        )

    report = DdinterImportReport(is_complete=is_complete)
    pending_interactions: list[dict[str, Any]] = []

    for csv_path in csv_files:
        with csv_path.open("r", encoding="utf-8-sig", newline="") as handle:
            reader = csv.DictReader(handle)
            fieldnames = set(reader.fieldnames or [])
            if not _REQUIRED_HEADERS.issubset(fieldnames):
                missing_cols = sorted(_REQUIRED_HEADERS - fieldnames)
                raise ValueError(
                    f"Malformed DDInter CSV '{csv_path.name}': missing columns {', '.join(missing_cols)}"
                )
            row_count = 0
            for row_num, row in enumerate(reader, start=2):
                row_count += 1
                drug_a = (row.get("Drug_A") or "").strip()
                drug_b = (row.get("Drug_B") or "").strip()
                ddinter_id_a = (row.get("DDInterID_A") or "").strip()
                ddinter_id_b = (row.get("DDInterID_B") or "").strip()
                raw_level = (row.get("Level") or "").strip().lower()

                severity = _SEVERITY_MAP.get(raw_level)
                if severity is None:
                    report.skipped_count += 1
                    report.rejected_rows.append(
                        {
                            "file": csv_path.name,
                            "row": row_num,
                            "drug_a": drug_a,
                            "drug_b": drug_b,
                            "reason": f"unsupported_severity:{raw_level or 'empty'}",
                        }
                    )
                    continue

                salt_a = repo.resolve_salt_by_name_or_alias(drug_a)
                salt_b = repo.resolve_salt_by_name_or_alias(drug_b)
                if salt_a is None or salt_b is None:
                    report.skipped_count += 1
                    report.rejected_rows.append(
                        {
                            "file": csv_path.name,
                            "row": row_num,
                            "drug_a": drug_a,
                            "drug_b": drug_b,
                            "reason": "unresolved_salt",
                        }
                    )
                    continue

                if salt_a["salt_id"] == salt_b["salt_id"]:
                    report.skipped_count += 1
                    report.rejected_rows.append(
                        {
                            "file": csv_path.name,
                            "row": row_num,
                            "drug_a": drug_a,
                            "drug_b": drug_b,
                            "reason": "self_pair",
                        }
                    )
                    continue

                description = (
                    (row.get("Description") or "").strip()
                    or f"Documented {severity} interaction between {salt_a['display_name']} and {salt_b['display_name']} (DDInter {version})."
                )

                pending_interactions.append(
                    {
                        "salt_id_1": int(salt_a["salt_id"]),
                        "salt_id_2": int(salt_b["salt_id"]),
                        "severity": severity,
                        "description": description,
                        "verification_metadata": {
                            "ddinter_id_a": ddinter_id_a,
                            "ddinter_id_b": ddinter_id_b,
                            "raw_drug_a": drug_a,
                            "raw_drug_b": drug_b,
                            "license": _DDINTER_LICENSE,
                        },
                    }
                )
            if row_count == 0:
                raise ValueError(f"Empty DDInter CSV file: {csv_path.name}")

    report.dataset_version = repo.import_ddi_batch_atomic(
        interactions=pending_interactions,
        dataset_id="ddinter",
        version=version,
        source="DDInter",
        license_reference=_DDINTER_LICENSE,
        retrieval_date=retrieval_date,
        metadata={
            "kind": "ddi",
            "complete": is_complete,
            "authoritative_complete": authoritative_complete,
            "expected_files": list(expected_files) if expected_files else [],
            "csv_files": [p.name for p in csv_files],
            "skipped_count": report.skipped_count,
            "non_commercial_only": True,
        },
    )
    report.imported_count = len(pending_interactions)
    return report
