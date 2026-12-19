"""Offline unit tests for the deterministic CDCI GenericMaster strength parser."""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from data.scripts.cdci_strength_parser import SubstanceInput, parse_generic_strengths


def test_dolo_650_and_crocin_500() -> None:
    dolo = parse_generic_strengths(
        "Acetaminophen 650 mg oral tablet",
        [SubstanceInput("387517004", "Acetaminophen")],
    )
    assert dolo.overall_status == "source_matched"
    assert len(dolo.ingredients) == 1
    assert dolo.ingredients[0].strength_text == "650 mg"
    assert dolo.ingredients[0].match_type == "exact"

    crocin = parse_generic_strengths(
        "Acetaminophen 500 mg oral tablet",
        [SubstanceInput("387517004", "Acetaminophen")],
    )
    assert crocin.overall_status == "source_matched"
    assert crocin.ingredients[0].strength_text == "500 mg"


def test_flucret_preserves_generic_clause_order_not_substance_id_order() -> None:
    # SubstanceMaster order in CDCI: Caffeine, Chlorpheniramine maleate, Acetaminophen, Phenylephrine hydrochloride
    # Generic Name order: Acetaminophen 500 mg, caffeine 30 mg, chlorpheniramine maleate 4 mg, phenylephrine hydrochloride 10 mg
    res = parse_generic_strengths(
        "Acetaminophen 500 mg and caffeine 30 mg and chlorpheniramine maleate 4 mg and phenylephrine hydrochloride 10 mg oral tablet",
        [
            ("255641001", "Caffeine"),
            ("85737002", "Chlorpheniramine maleate"),
            ("387517004", "Acetaminophen"),
            ("73946006", "Phenylephrine hydrochloride"),
        ],
    )
    assert res.overall_status == "source_matched"
    assert [(i.substance_name, i.strength_text, i.generic_clause_order) for i in res.ingredients] == [
        ("Acetaminophen", "500 mg", 1),
        ("Caffeine", "30 mg", 2),
        ("Chlorpheniramine maleate", "4 mg", 3),
        ("Phenylephrine hydrochloride", "10 mg", 4),
    ]


def test_phase_2_2a_combination_examples() -> None:
    cases = [
        (
            "Aceclofenac 100 mg and acetaminophen 325 mg and chlorzoxazone 250 mg oral tablet",
            [("391703003", "Aceclofenac"), ("44908000", "Chlorzoxazone"), ("387517004", "Acetaminophen")],
            [("Aceclofenac", "100 mg"), ("Acetaminophen", "325 mg"), ("Chlorzoxazone", "250 mg")],
        ),
        (
            "Ambroxol hydrochloride 15 mg/5 mL and guaifenesin 50 mg/5 mL and menthol 2.5 mg/5 mL and terbutaline sulfate 1.25 mg/5 mL oral syrup",
            [("703352000", "Ambroxol hydrochloride"), ("87174009", "Guaifenesin"), ("387414008", "Menthol"), ("24583009", "Terbutaline sulfate")],
            [("Ambroxol hydrochloride", "15 mg/5 mL"), ("Guaifenesin", "50 mg/5 mL"), ("Menthol", "2.5 mg/5 mL"), ("Terbutaline sulfate", "1.25 mg/5 mL")],
        ),
        (
            "Aceclofenac 100 mg/1 each and drotaverine hydrochloride 80 mg/1 each oral tablet",
            [("1173005008", "Drotaverine hydrochloride"), ("391703003", "Aceclofenac")],
            [("Aceclofenac", "100 mg/1 each"), ("Drotaverine hydrochloride", "80 mg/1 each")],
        ),
        (
            "Ceftriaxone (as ceftriaxone sodium) 1 g and sulbactam (as sulbactam sodium) 500 mg powder for solution for injection vial",
            [("1", "Sulbactam sodium"), ("2", "Ceftriaxone sodium")],
            [("Ceftriaxone sodium", "1 g (as ceftriaxone sodium)"), ("Sulbactam sodium", "500 mg (as sulbactam sodium)")],
        ),
        (
            "Amoxicillin 400 mg/5 mL and clavulanic acid 57 mg/5 mL powder for oral suspension",
            [("372687004", "Amoxicillin"), ("395939008", "Clavulanic acid")],
            [("Amoxicillin", "400 mg/5 mL"), ("Clavulanic acid", "57 mg/5 mL")],
        ),
        (
            "Acetaminophen 500 mg and nimesulide 100 mg oral tablet",
            [("703479000", "Nimesulide"), ("387517004", "Acetaminophen")],
            [("Acetaminophen", "500 mg"), ("Nimesulide", "100 mg")],
        ),
        (
            "Hydrochlorothiazide 12.5 mg and olmesartan medoxomil 40 mg oral tablet",
            [("412260006", "Olmesartan medoxomil"), ("387525002", "Hydrochlorothiazide")],
            [("Hydrochlorothiazide", "12.5 mg"), ("Olmesartan medoxomil", "40 mg")],
        ),
        (
            "Hydrochlorothiazide 12.5 mg and telmisartan 40 mg oral tablet",
            [("387525002", "Hydrochlorothiazide"), ("387069000", "Telmisartan")],
            [("Hydrochlorothiazide", "12.5 mg"), ("Telmisartan", "40 mg")],
        ),
        (
            "Mecobalamin 1500 mcg/1 each and nortriptyline (as nortriptyline hydrochloride) 10 mg/1 each and pregabalin 75 mg/1 each oral tablet",
            [("29666006", "Nortriptyline hydrochloride"), ("259512006", "Mecobalamin"), ("415160008", "Pregabalin")],
            [("Mecobalamin", "1500 mcg/1 each"), ("Nortriptyline hydrochloride", "10 mg/1 each (as nortriptyline hydrochloride)"), ("Pregabalin", "75 mg/1 each")],
        ),
        (
            "Ceftazidime anhydrous (as ceftazidime) 1 g and tazobactam (as tazobactam sodium) 125 mg powder for solution for injection vial",
            [("387200005", "Ceftazidime"), ("427652008", "Tazobactam sodium")],
            [("Ceftazidime", "1 g (as ceftazidime)"), ("Tazobactam sodium", "125 mg (as tazobactam sodium)")],
        ),
        (
            "Acetaminophen 50 mg/5 mL and mefenamic acid 125 mg/5 mL oral suspension",
            [("387517004", "Acetaminophen"), ("387185008", "Mefenamic acid")],
            [("Acetaminophen", "50 mg/5 mL"), ("Mefenamic acid", "125 mg/5 mL")],
        ),
    ]
    for gname, subs, expected in cases:
        res = parse_generic_strengths(gname, subs)
        assert res.overall_status == "source_matched", f"Failed on {gname}: {res}"
        actual = [(i.substance_name, i.strength_text) for i in res.ingredients]
        assert actual == expected


def test_parenthetical_salt_base_preserves_qualifier_without_conversion() -> None:
    res = parse_generic_strengths(
        "Amlodipine (as amlodipine besylate) 5 mg and telmisartan 40 mg oral tablet",
        [("1", "Amlodipine besylate"), ("2", "Telmisartan")],
    )
    assert res.overall_status == "source_matched"
    assert res.ingredients[0].strength_text == "5 mg (as amlodipine besylate)"
    assert res.ingredients[0].match_type == "parenthetical_as"
    assert res.ingredients[1].strength_text == "40 mg"


def test_overlapping_ingredient_names_do_not_cross_match() -> None:
    res = parse_generic_strengths(
        "Amoxicillin sodium 500 mg powder for solution for injection",
        [("1", "Amoxicillin")],
    )
    # Must NOT match "Amoxicillin" to "Amoxicillin sodium"
    assert res.overall_status == "unsupported"
    assert res.ingredients[0].strength_text is None
    assert res.ingredients[0].reason == "unmatched_ingredient_clause"


def test_repeated_ingredient_and_dual_release_return_null_ambiguous() -> None:
    res = parse_generic_strengths(
        "Acetaminophen 325 mg and acetaminophen 325 mg conventional release and prolonged-release oral tablet",
        [("387517004", "Acetaminophen"), ("387517004", "Acetaminophen")],
    )
    assert res.overall_status == "ambiguous"
    assert res.is_dual_release is True
    assert res.has_repeated_ingredient is True
    assert all(i.strength_text is None for i in res.ingredients)
    assert all(i.status == "ambiguous" for i in res.ingredients)


def test_diverse_units_and_denominators() -> None:
    units = [
        ("Peppermint oil 200 microliter gastro-resistant oral capsule", "Peppermint oil", "200 microliter"),
        ("Levonorgestrel 833 nanogram/hour prolonged-release intrauterine delivery system", "Levonorgestrel", "833 nanogram/hour"),
        ("Colistimethate sodium 4.5 mIU powder for solution for injection vial", "Colistimethate sodium", "4.5 mIU"),
        ("Sodium iodide (123-I) 7.4 MBq oral capsule", "Sodium iodide (123-I)", "7.4 MBq"),
        ("Cefixime 100 mg and lactobacillus 90 million unit oral tablet", "Lactobacillus", "90 million unit"),
    ]
    for gname, sname, expected_strength in units:
        if " and " in gname:
            res = parse_generic_strengths(gname, [("1", "Cefixime"), ("2", sname)])
            assert res.ingredients[1].strength_text == expected_strength
        else:
            res = parse_generic_strengths(gname, [("1", sname)])
            assert res.ingredients[0].strength_text == expected_strength


def test_malformed_missing_and_ambiguous_cases_return_null() -> None:
    missing = parse_generic_strengths("Acetaminophen oral tablet", [("387517004", "Acetaminophen")])
    assert missing.overall_status == "missing"
    assert missing.ingredients[0].strength_text is None

    empty = parse_generic_strengths("", [("387517004", "Acetaminophen")])
    assert empty.overall_status == "missing"
    assert empty.ingredients[0].strength_text is None

    # Collision: two substances matching same clause (exact + parenthetical_as)
    collision = parse_generic_strengths(
        "Amlodipine (as amlodipine besylate) 5 mg oral tablet",
        [("1", "Amlodipine"), ("2", "Amlodipine besylate")],
    )
    assert collision.overall_status == "ambiguous"
    assert all(i.strength_text is None for i in collision.ingredients)
    assert all(i.reason == "clause_collision" for i in collision.ingredients)


def test_transdermal_hours_ampule_syringe_and_unsupported_denominator_guard() -> None:
    patches_and_injections = [
        ("Rivastigmine 18 mg/48 h prolonged-release transdermal patch", "Rivastigmine", "18 mg/48 h"),
        ("Lidocaine 700 mg/12 h prolonged-release transdermal patch", "Lidocaine", "700 mg/12 h"),
        ("Ketoprofen 30 mg/24 h prolonged-release transdermal patch", "Ketoprofen", "30 mg/24 h"),
        ("Erythropoietin 40000 IU/1 syringe solution for injection", "Erythropoietin", "40000 IU/1 syringe"),
        (
            "Colony-stimulating factor, granulocytic 300 mcg/1 ampule solution for injection",
            "Colony-stimulating factor, granulocytic",
            "300 mcg/1 ampule",
        ),
    ]
    for gname, sname, expected in patches_and_injections:
        res = parse_generic_strengths(gname, [("1", sname)])
        assert res.overall_status == "source_matched", f"Failed on {gname}: {res}"
        assert res.ingredients[0].strength_text == expected

    # Incomplete / unknown denominator must fail closed rather than truncating to "10 mg"
    bad_denom = parse_generic_strengths(
        "Testdrug 10 mg/1 unknown_container oral solution",
        [("1", "Testdrug")],
    )
    assert bad_denom.overall_status == "unsupported"
    assert bad_denom.ingredients[0].strength_text is None
    assert bad_denom.ingredients[0].reason == "unsupported_denominator_unit"
