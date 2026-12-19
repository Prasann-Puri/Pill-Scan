"""Tests for idempotent CDCI, DDInter, and openFDA SPL dataset importers."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

_BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(_BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(_BACKEND_ROOT))

from app.core.catalog_repository import CatalogRepository
from data.scripts.import_cdci import import_cdci_directory
from data.scripts.import_ddinter import import_ddinter_directory
from data.scripts.import_openfda_labels import import_openfda_labels_file


def test_import_cdci_requires_license_and_is_idempotent(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    cdci_dir = tmp_path / "cdci"
    cdci_dir.mkdir()
    tsv_path = cdci_dir / "cdci_sample.tsv"
    tsv_path.write_text(
        "cdci_id\tbrand_name\tgeneric_name\tdosage_form\tsalts\n"
        "CDCI-1\tCrocin 650\tParacetamol\tTablet\tParacetamol (650 mg)\n"
        "CDCI-2\tAugmentin 625 Duo\tAmoxicillin + Clavulanic Acid\tTablet\tAmoxicillin (500 mg) + Clavulanic Acid (125 mg)\n"
        "CDCI-3\t\tEmpty Brand\tTablet\tParacetamol (500 mg)\n"
        "CDCI-4\tNoSaltsBrand\t\tTablet\t\n",
        encoding="utf-8",
    )

    with pytest.raises(FileNotFoundError):
        import_cdci_directory(repo, cdci_dir)

    (cdci_dir / "License.txt").write_text("NRCeS CDCI Academic Sample License", encoding="utf-8")

    report1 = import_cdci_directory(repo, cdci_dir, version="2026.01", retrieval_date="2026-01-15")
    assert report1.imported_count == 2
    assert report1.skipped_count == 2
    assert len(report1.rejected_rows) == 2

    crocin_1 = repo.search_medicines_by_name("Crocin", limit=5)[0][0]
    # Re-importing preserves stable medicine_id
    report2 = import_cdci_directory(repo, cdci_dir, version="2026.01", retrieval_date="2026-01-15")
    assert report2.imported_count == 2
    crocin_2 = repo.search_medicines_by_name("Crocin", limit=5)[0][0]
    assert crocin_1["medicine_id"] == crocin_2["medicine_id"]
    assert len(crocin_2["salts"]) == 1

    dv = repo.get_dataset_version("nrces_cdci")
    assert dv is not None
    assert dv["version"] == "2026.01"
    assert dv["record_count"] == 2


def test_import_ddinter_exact_alias_resolution_and_rejection(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    paracetamol = repo.create_or_get_salt(normalized_name="paracetamol", display_name="Paracetamol")
    warfarin = repo.create_or_get_salt(normalized_name="warfarin", display_name="Warfarin")
    repo.upsert_salt_alias(
        alias_name="Acetaminophen",
        canonical_salt_id=paracetamol["salt_id"],
        source="WHO INN / RxNorm",
    )

    ddinter_dir = tmp_path / "ddinter"
    ddinter_dir.mkdir()
    (ddinter_dir / "ddinter_sample.csv").write_text(
        "DDInterID_A,Drug_A,DDInterID_B,Drug_B,Level\n"
        "DD1,Acetaminophen,DD2,Warfarin,Moderate\n"
        "DD3,UnknownDrugX,DD2,Warfarin,Major\n"
        "DD1,Acetaminophen,DD4,Paracetamol,Minor\n"
        "DD1,Acetaminophen,DD2,Warfarin,Unknown\n",
        encoding="utf-8",
    )

    report = import_ddinter_directory(repo, ddinter_dir, version="2.0", retrieval_date="2026-02-01")
    assert report.imported_count == 1
    assert report.skipped_count == 3
    reasons = {r["reason"] for r in report.rejected_rows}
    assert "unresolved_salt" in reasons
    assert "self_pair" in reasons
    assert "unsupported_severity:unknown" in reasons

    interaction = repo.get_interaction_by_salt_pair(paracetamol["salt_id"], warfarin["salt_id"])
    assert interaction is not None
    assert interaction["severity"] == "moderate"
    assert interaction["source"] == "DDInter"

    dv = repo.get_dataset_version("ddinter")
    assert dv is not None
    assert "CC BY-NC-SA 4.0" in dv["license_reference"]


def test_import_openfda_labels_adverse_effects_and_timing(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    metformin = repo.create_or_get_salt(normalized_name="metformin", display_name="Metformin")

    spl_path = tmp_path / "openfda_sample.json"
    spl_path.write_text(
        json.dumps(
            {
                "results": [
                    {
                        "openfda": {"substance_name": ["METFORMIN"]},
                        "adverse_reactions": ["Common adverse reactions include nausea, diarrhea, and abdominal discomfort."],
                        "dosage_and_administration": ["Take with meals to reduce gastrointestinal side effects."],
                    },
                    {
                        "openfda": {"generic_name": ["UNMAPPED_DRUG"]},
                        "adverse_reactions": ["Rash"],
                    },
                ]
            }
        ),
        encoding="utf-8",
    )

    report = import_openfda_labels_file(repo, spl_path, version="2026-02", retrieval_date="2026-02-05")
    assert report.adverse_effects_imported == 1
    assert report.timing_guidance_imported == 1
    assert report.skipped_count == 1

    effects = repo.get_adverse_effects_for_salt(metformin["salt_id"])
    assert len(effects) == 1
    assert "nausea" in effects[0]["reaction_text"].lower()
    assert effects[0]["source"] == "openFDA SPL"

    timing = repo.get_timing_guidance_for_salts([metformin["salt_id"]])
    assert len(timing) == 1
    assert timing[0]["food_instruction"] == "after_food"
    assert timing[0]["resolves_interaction"] == 0


def test_import_ddi_batch_atomic_rolls_back_on_error(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    salt_a = repo.create_or_get_salt(normalized_name="drug_a", display_name="Drug A")
    salt_b = repo.create_or_get_salt(normalized_name="drug_b", display_name="Drug B")

    with pytest.raises(ValueError, match="Self-interaction"):
        repo.import_ddi_batch_atomic(
            interactions=[
                {
                    "salt_id_1": salt_a["salt_id"],
                    "salt_id_2": salt_b["salt_id"],
                    "severity": "major",
                    "description": "Valid first item",
                },
                {
                    "salt_id_1": salt_a["salt_id"],
                    "salt_id_2": salt_a["salt_id"],
                    "severity": "major",
                    "description": "Invalid self pair triggers rollback",
                },
            ],
            dataset_id="ddinter",
            version="2.0",
            source="DDInter",
            license_reference="CC BY-NC-SA 4.0",
            retrieval_date="2026-12-10",
            metadata={"kind": "ddi"},
        )

    assert repo.get_interaction_by_salt_pair(salt_a["salt_id"], salt_b["salt_id"]) is None
    assert repo.get_ddi_covered_salt_ids() == set()
    assert repo.get_dataset_version("ddinter") is None


def test_import_ddinter_completeness_gate_and_protection(tmp_path: Path) -> None:
    repo = CatalogRepository(tmp_path / "catalog.db")
    p = repo.create_or_get_salt(normalized_name="paracetamol", display_name="Paracetamol")
    w = repo.create_or_get_salt(normalized_name="warfarin", display_name="Warfarin")
    iso = repo.create_or_get_salt(normalized_name="isolated_salt", display_name="Isolated")

    # 1. Empty directory -> ValueError
    empty_dir = tmp_path / "empty_ddinter"
    empty_dir.mkdir()
    with pytest.raises(ValueError, match="No DDInter CSV"):
        import_ddinter_directory(repo, empty_dir)

    # 2. Missing required CSV -> ValueError
    part_dir = tmp_path / "partial_ddinter"
    part_dir.mkdir()
    (part_dir / "part_a.csv").write_text(
        "DDInterID_A,Drug_A,DDInterID_B,Drug_B,Level\n"
        "DD1,Paracetamol,DD2,Warfarin,Moderate\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="Missing required DDInter CSV"):
        import_ddinter_directory(
            repo,
            part_dir,
            expected_files=["part_a.csv", "part_b.csv"],
            authoritative_complete=True,
        )

    # 3. Empty CSV (headers only, 0 data rows) -> ValueError
    (part_dir / "part_b.csv").write_text(
        "DDInterID_A,Drug_A,DDInterID_B,Drug_B,Level\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="Empty DDInter CSV"):
        import_ddinter_directory(
            repo,
            part_dir,
            expected_files=["part_a.csv", "part_b.csv"],
            authoritative_complete=True,
        )

    # 4. Malformed CSV headers -> ValueError
    (part_dir / "part_b.csv").write_text(
        "BadCol1,BadCol2\nfoo,bar\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="Malformed DDInter CSV"):
        import_ddinter_directory(
            repo,
            part_dir,
            expected_files=["part_a.csv", "part_b.csv"],
            authoritative_complete=True,
        )

    # 5. Complete validated import via manifest -> complete=True, isolated salt stays uncovered
    (part_dir / "part_b.csv").write_text(
        "DDInterID_A,Drug_A,DDInterID_B,Drug_B,Level\n"
        "DD1,Paracetamol,DD2,Warfarin,Major\n",
        encoding="utf-8",
    )
    (part_dir / "manifest.json").write_text(
        json.dumps(
            {
                "expected_files": ["part_a.csv", "part_b.csv"],
                "authoritative_complete": True,
            }
        ),
        encoding="utf-8",
    )
    complete_report = import_ddinter_directory(repo, part_dir, version="2.0", retrieval_date="2026-12-11")
    assert complete_report.is_complete is True
    assert complete_report.dataset_version is not None
    assert complete_report.dataset_version["metadata"]["complete"] is True
    assert iso["salt_id"] not in repo.get_ddi_covered_salt_ids()

    # 6. Re-import of complete dataset succeeds idempotently
    reimport_report = import_ddinter_directory(repo, part_dir, version="2.0", retrieval_date="2026-12-11")
    assert reimport_report.is_complete is True

    # 7. Partial/unverified import cannot overwrite an existing validated complete dataset
    unverified_dir = tmp_path / "unverified_ddinter"
    unverified_dir.mkdir()
    (unverified_dir / "part_a.csv").write_text(
        "DDInterID_A,Drug_A,DDInterID_B,Drug_B,Level\n"
        "DD1,Paracetamol,DD2,Warfarin,Minor\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="Refusing to overwrite"):
        import_ddinter_directory(repo, unverified_dir, authoritative_complete=False)
    # Existing complete major interaction remains intact
    assert repo.get_interaction_by_salt_pair(p["salt_id"], w["salt_id"])["severity"] == "major"
