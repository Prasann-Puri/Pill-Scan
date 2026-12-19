"""NRCeS CDCI TSV importer for PillSafe.

Parses official NRCeS CDCI TSV files into the normalized SQLite catalog
without inventing missing brand or salt records.
"""

from __future__ import annotations

import csv
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from app.core.catalog_repository import CatalogRepository

_SALT_TOKEN_RE = re.compile(r"^\s*([^()]+?)(?:\s*\(([^)]+)\))?\s*$")


@dataclass(slots=True)
class ImportReport:
    dataset_id: str
    imported_count: int = 0
    skipped_count: int = 0
    rejected_rows: list[dict[str, Any]] = field(default_factory=list)
    license_reference: str = ""
    dataset_version: dict[str, Any] | None = None


def _parse_salts_field(raw_salts: str, raw_strength: str | None = None) -> list[dict[str, Any]]:
    """Parse '+' or ';' delimited salt specifications into CatalogRepository salt dicts."""
    if not raw_salts or not raw_salts.strip():
        return []
    parts = [p.strip() for p in re.split(r"\s*[+;]\s*", raw_salts) if p.strip()]
    parsed: list[dict[str, Any]] = []
    for idx, part in enumerate(parts):
        match = _SALT_TOKEN_RE.match(part)
        if not match:
            continue
        name = re.sub(r"\s+", " ", match.group(1)).strip()
        if not name:
            continue
        strength = match.group(2).strip() if match.group(2) else None
        if strength is None and idx == 0 and len(parts) == 1 and raw_strength:
            strength = raw_strength.strip() or None
        parsed.append({"normalized_name": name.lower(), "display_name": name, "strength_text": strength})
    return parsed


def import_cdci_directory(
    repo: CatalogRepository,
    cdci_dir: Path,
    *,
    version: str = "unknown",
    retrieval_date: str | None = None,
    require_license: bool = True,
) -> ImportReport:
    """Import all CDCI TSV files under [cdci_dir] into [repo]."""
    if not cdci_dir.exists() or not cdci_dir.is_dir():
        raise FileNotFoundError(f"CDCI directory not found: {cdci_dir}")

    license_file = cdci_dir / "License.txt"
    if not license_file.exists():
        license_file = cdci_dir / "LICENSE.txt"
    if require_license and not license_file.exists():
        raise FileNotFoundError(
            f"NRCeS CDCI License.txt not found in {cdci_dir}; refusing unverified import."
        )

    license_ref = (
        f"NRCeS CDCI ({license_file.name})"
        if license_file.exists()
        else "NRCeS CDCI (License.txt not verified)"
    )

    tsv_files = sorted(cdci_dir.glob("*.tsv"))
    report = ImportReport(dataset_id="nrces_cdci", license_reference=license_ref)
    if not tsv_files:
        return report

    for tsv_path in tsv_files:
        with tsv_path.open("r", encoding="utf-8-sig", newline="") as handle:
            reader = csv.DictReader(handle, delimiter="\t")
            for row_num, row in enumerate(reader, start=2):
                brand = (
                    row.get("brand_name")
                    or row.get("Brand Name")
                    or row.get("product_name")
                    or row.get("TERM")
                    or ""
                ).strip()
                raw_salts = (
                    row.get("salts")
                    or row.get("Salts")
                    or row.get("substance")
                    or row.get("active_ingredients")
                    or ""
                ).strip()
                raw_strength = (row.get("strength") or row.get("strength_text") or "").strip() or None
                generic_name = (row.get("generic_name") or "").strip() or None
                dosage_form = (row.get("dosage_form") or row.get("dose_form") or "").strip() or None
                external_id = (
                    row.get("cdci_id")
                    or row.get("external_id")
                    or row.get("ID")
                    or f"{tsv_path.stem}:{row_num}"
                ).strip()

                if not brand:
                    report.skipped_count += 1
                    report.rejected_rows.append(
                        {"file": tsv_path.name, "row": row_num, "reason": "missing_brand_name"}
                    )
                    continue

                salts = _parse_salts_field(raw_salts, raw_strength)
                if not salts:
                    report.skipped_count += 1
                    report.rejected_rows.append(
                        {
                            "file": tsv_path.name,
                            "row": row_num,
                            "brand_name": brand,
                            "reason": "missing_salts",
                        }
                    )
                    continue

                repo.upsert_medicine(
                    brand_name=brand,
                    source="NRCeS CDCI",
                    generic_name=generic_name,
                    dosage_form=dosage_form,
                    external_source="nrces_cdci",
                    external_id=external_id,
                    source_date=retrieval_date,
                    salts=salts,
                )
                report.imported_count += 1

    report.dataset_version = repo.upsert_dataset_version(
        dataset_id="nrces_cdci",
        version=version,
        source="NRCeS CDCI",
        license_reference=license_ref,
        retrieval_date=retrieval_date,
        record_count=report.imported_count,
        metadata={
            "tsv_files": [p.name for p in tsv_files],
            "skipped_count": report.skipped_count,
        },
    )
    return report
