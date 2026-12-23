/// All user-visible English strings.
///
/// NEVER hard-code UI text inside widget or screen files.
/// When Hindi is added in Phase 6, a parallel source is created
/// and screen code is NOT changed — it always reads from this layer.
library;

class Strings {
  Strings._();

  // ── App-wide ─────────────────────────────────────────────────────────
  static const appName = 'PillSafe';
  static const disclaimer =
      'This is a helping tool. Please confirm with your doctor or pharmacist.';

  // ── Home ─────────────────────────────────────────────────────────────
  static const homeTitle = 'PillSafe';
  static const homeTagline = 'Medicine Safety Assistant';
  static const homeSubtitle =
      'Scan your medicine strips to check for problems.';
  static const homeStepScan = 'Scan strip';
  static const homeStepConfirm = 'Confirm';
  static const homeStepCheck = 'Safety check';
  static const homeScan = 'Scan medicine';
  static const homeMyMeds = 'My medicines';

  // ── Scan ─────────────────────────────────────────────────────────────
  static const scanTitle = 'Scan medicine';
  static const scanInstruction =
      'Hold the medicine strip steady inside the frame.';
  static const scanCaptureButton = 'Capture photo';
  static const scanTorchOnLabel = 'Light On';
  static const scanTorchOffLabel = 'Light Off';
  static const scanTorchOn = 'Turn flash on';
  static const scanTorchOff = 'Turn flash off';
  static const scanNoCamera = 'Camera not available on this device.';
  static const scanCameraError =
      'Could not open the camera. Please type the medicine name instead.';
  static const scanPermissionDenied =
      'Camera permission is required to scan medicine strips.';
  static const scanCaptureSuccess =
      'Photo captured. Medicine recognition will be added soon.';
  static const scanCaptureFailed =
      'Could not take the photo. Please try again.';
  static const scanReadingStrip = 'Reading medicine strip…';
  static const scanNoMatch =
      'We could not match this medicine strip. '
      'Try again closer to the light, or type the name.';
  static const scanTryAgain = 'Try again';
  static const scanTypeInstead = 'Type the name instead';

  // ── Scan candidates ───────────────────────────────────────────────────
  static const scanCandidatesTitle = 'Choose medicine';
  static const scanCandidatesHeading =
      'We found more than one medicine. Tap the right one:';
  static const scanCandidatesNone = 'None of these — type the name';

  // ── OCR ───────────────────────────────────────────────────────────────
  static const ocrNoText =
      'No text was found on this strip. Please try again or type the name.';
  static const ocrFailed =
      'Could not read text from this photo. Please try again or type the name.';

  // ── Find / Add medicine ───────────────────────────────────────────────
  static const findTitle = 'Find medicine';
  static const findHint = 'Type medicine name…';
  static const findSearchButton = 'Search';
  static const findResultsHelp = 'Tap a result to review it before adding.';
  static const findNoResults =
      'No medicines found.\nPlease check the spelling and try again.';

  // ── Confirm ───────────────────────────────────────────────────────────
  static const confirmTitle = 'Is this correct?';
  static const confirmQuestion = 'Did you find:';
  static const confirmIngredientLabel = 'Active ingredient:';
  static const confirmNoIngredient =
      'No active ingredient is known for this medicine.\n'
      'It will show as "Could not check" in results.';
  static const confirmYes = 'Yes, add it';
  static const confirmNo = 'No, search again';
  static const stripBatchLabel = 'Batch no: ';
  static const stripExpiryLabel = 'Expiry: ';
  static const stripExpiredWarning =
      'This medicine strip appears expired. Do not take expired medicine — check the physical strip and ask your doctor or pharmacist.';
  static const myMedsExpiredBadge = 'Expired — check strip';

  // ── My Medicines ──────────────────────────────────────────────────────
  static const myMedsTitle = 'My medicines';
  static const myMedsEmpty =
      'You have not added any medicines yet.\n'
      'Tap "Add a medicine" to begin.';
  static const myMedsAdd = 'Add a medicine';
  static const myMedsScan = 'Scan another';
  static const myMedsCheck = 'Check my medicines';
  static const myMedsRemove = 'Remove';
  static const myMedsRemoveDialogTitle = 'Remove medicine?';
  static const myMedsRemoveDialogBody =
      'Remove this medicine from your list?';
  static const myMedsRemoveYes = 'Yes, remove it';
  static const myMedsRemoveNo = 'Cancel';
  static const myMedsIngredientPrefix = 'Ingredient: ';
  static const myMedsNoIngredient = 'Ingredient unknown';

  // ── Result ────────────────────────────────────────────────────────────
  static const resultTitle = 'Check result';
  static const resultCallButton = 'Call my doctor / family';
  static const resultCallDialogTitle = 'Calling not set up yet';
  static const resultCallDialogBody =
      'Calling is not set up in this version.\n'
      'Please call your doctor or family member directly.';
  static const resultCallDialogOk = 'OK';
  static const resultTellMore = 'Tell me more';
  static const resultHideDetails = 'Hide details';
  static const resultDataLabel = 'Data last updated: ';
  static const resultSourceLabel = 'Source: ';
  static const resultAffectedLabel = 'Affected medicines: ';
  static const resultDone = 'Done';
  static const resultInteractionHeading = 'Interaction';
  static const resultDuplicateHeading = 'Duplicate ingredient';
  static const resultUncheckedHeading = 'Could not check';
  static const resultMedicinesHeading = 'Medicines checked';
  static const resultAllergiesHeading = 'Allergy check';
  static const resultAdverseEffectsHeading = 'Possible side effects';
  static const resultTimingHeading = 'Timing & food guidance';
  static const resultPrecautionsHeading = 'Important precautions';
  static const resultAttributionsHeading = 'Data sources & licenses';

  // ── Allergies & administration details ───────────────────────────────
  static const allergiesTitle = 'My allergies';
  static const allergiesButton = 'My allergies';
  static const allergiesAdd = 'Add an allergy';
  static const allergiesEmpty =
      'No allergies added yet.\nTap "Add an allergy" if you have any drug allergies.';
  static const allergiesNote =
      'We check your declared allergies against active ingredients. '
      'Always tell your doctor or pharmacist about all allergies.';
  static const myMedsEditDetails = 'Schedule & dose';
  static const myMedsDoseLabel = 'Prescribed dose (optional)';
  static const myMedsFrequencyLabel = 'Frequency (optional)';
  static const myMedsTimeLabel = 'Usual time (optional)';
  static const myMedsFoodLabel = 'Food instruction (optional)';
  static const myMedsSaveDetails = 'Save details';

  // ── Post-confirmation flow ─────────────────────────────────────────────
  static const postConfirmTitle = 'Medicine added';
  static const postConfirmHeading = 'Added to My Medicines';
  static const postConfirmAddAnother = 'Add Another Medicine';
  static const postConfirmScanAnother = 'Scan Another Strip';
  static const postConfirmSearchManual = 'Search Medicine Manually';
  static const postConfirmCheckSafety = 'Check Safety Now';
  static const demoModeBanner =
      'Demo mode only — mock data is not a real medicine safety check.';

  // ── Status words (colour + icon + word — always all three) ───────────
  static const statusGreen = 'No known problem found';
  static const statusYellow = 'Ask your doctor';
  static const statusRed =
      'Do not take together without asking your doctor';
  static const statusGrey = 'Could not check';

  // ── Generic ───────────────────────────────────────────────────────────
  static const back = 'Back';
  static const ok = 'OK';
  static const cancel = 'Cancel';
  static const loading = 'Checking your medicines…';
  static const errorGeneric =
      'Something went wrong. Please try again.';
}
